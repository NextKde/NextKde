#include "ClipboardKeeper.h"
#include "PlatformPaths.h"
#include "clipboard-client.h"

#include <QGuiApplication>
#include <QSocketNotifier>
#include <QtGui/qguiapplication_platform.h>
#include <wayland-client.h>

#include <cerrno>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <unistd.h>
#include <utility>

namespace KosPlatform {
namespace {

// Bound the whole selection, including simultaneous reads of alternate formats.
constexpr qsizetype kMaxBytes = 64 * 1024 * 1024;
constexpr int kMaxFormats = 16;
const QString kRestoredMime = QStringLiteral("application/x-kde-onlyReplaceEmpty");
const QString kSecretMime = QStringLiteral("x-kde-passwordManagerHint");

QStringList formatsToKeep(const QStringList &offered)
{
    QStringList formats;
    QString picture;
    for (const QString &format : offered) {
        if (format.startsWith(QLatin1String("image/"))) {
            if (picture.isEmpty() || format == QLatin1String("image/png"))
                picture = format;
        } else if (format.startsWith(QLatin1String("text/"))
                   || format == QLatin1String(Detail::kClipboardCutMime)
                   || format == QLatin1String(Detail::kGnomeFilesMime)
                   || format == QLatin1String("application/json")
                   || format == QLatin1String("application/xml")
                   || format == QLatin1String("application/x-kde-suggestedfilename")) {
            formats.append(format);
        }
    }
    if (!picture.isEmpty())
        formats.append(picture);
    formats.removeDuplicates();
    return formats;
}

// A paste target can stop reading or close early. Keep writes nonblocking,
// and suppress SIGPIPE only around the write, never for the whole daemon.
class PipeWriter final : public QSocketNotifier
{
public:
    PipeWriter(int fd, QByteArray bytes, QObject *parent)
        : QSocketNotifier(fd, Write, parent), m_bytes(std::move(bytes))
    {
        const int flags = fcntl(fd, F_GETFL);
        if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
            setEnabled(false);
            deleteLater();
            return;
        }
        connect(this, &QSocketNotifier::activated, this, &PipeWriter::sendChunk);
        QTimer::singleShot(10000, this, &QObject::deleteLater);
    }

    ~PipeWriter() override
    {
        setEnabled(false);
        close(socket());
    }

private:
    void sendChunk()
    {
        sigset_t mask, previous;
        sigemptyset(&mask);
        sigaddset(&mask, SIGPIPE);
        if (pthread_sigmask(SIG_BLOCK, &mask, &previous) != 0) {
            setEnabled(false);
            deleteLater();
            return;
        }
        const auto n = write(socket(), m_bytes.constData() + m_offset, m_bytes.size() - m_offset);
        const int error = errno;
        if (n < 0 && error == EPIPE && !sigismember(&previous, SIGPIPE)) {
            const timespec now{};
            while (sigtimedwait(&mask, nullptr, &now) < 0 && errno == EINTR) {}
        }
        pthread_sigmask(SIG_SETMASK, &previous, nullptr);
        if (n < 0 && (error == EINTR || error == EAGAIN))
            return;
        if (n > 0) {
            m_offset += n;
            if (m_offset < m_bytes.size())
                return;
        }
        setEnabled(false);
        deleteLater();
    }

    QByteArray m_bytes;
    qsizetype m_offset = 0;
};

void closeReader(QSocketNotifier *reader)
{
    reader->setEnabled(false);
    close(reader->socket());
    reader->deleteLater();
}

} // namespace

ClipboardKeeper::ClipboardKeeper(QObject *parent)
    : QObject(parent)
{
    // An exiting application may clear first and disconnect shortly afterwards.
    // KWin 6.8 refuses Klipper's replacement while the owner is still connected.
    m_restoreTimer.setSingleShot(true);
    m_restoreTimer.setInterval(200);
    connect(&m_restoreTimer, &QTimer::timeout, this, &ClipboardKeeper::restore);
    m_readTimeout.setSingleShot(true);
    m_readTimeout.setInterval(10000);
    connect(&m_readTimeout, &QTimer::timeout, this, &ClipboardKeeper::forget);

    auto *native = qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>();
    if (!native)
        return;
    m_registry = wl_display_get_registry(native->display());
    static const wl_registry_listener listener{
        [](void *data, wl_registry *registry, uint32_t name, const char *interface, uint32_t) {
            if (!qstrcmp(interface, ext_data_control_manager_v1_interface.name))
                static_cast<ClipboardKeeper *>(data)->bindDevice(registry, name);
        },
        [](void *, wl_registry *, uint32_t) {}
    };
    wl_registry_add_listener(m_registry, &listener, this);
}

ClipboardKeeper::~ClipboardKeeper()
{
    m_readingFiles = false;
    forget();
    releaseSource();
    if (m_device)
        ext_data_control_device_v1_destroy(m_device);
    if (m_manager)
        ext_data_control_manager_v1_destroy(m_manager);
    if (m_registry)
        wl_registry_destroy(m_registry);
}

void ClipboardKeeper::bindDevice(wl_registry *registry, uint32_t name)
{
    auto *seat = qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>()->seat();
    if (!seat || m_device)
        return;
    m_manager = static_cast<ext_data_control_manager_v1 *>(
        wl_registry_bind(registry, name, &ext_data_control_manager_v1_interface, 1));
    m_device = ext_data_control_manager_v1_get_data_device(m_manager, seat);

    // The protocol sends data_offer, its MIME types and the selection event
    // consecutively. Never request the primary (mouse selection) clipboard.
    static const ext_data_control_device_v1_listener listener{
        [](void *data, auto *, ext_data_control_offer_v1 *offer) {
            static_cast<ClipboardKeeper *>(data)->m_formats.clear();
            static const ext_data_control_offer_v1_listener types{
                [](void *data, auto *, const char *type) {
                    static_cast<ClipboardKeeper *>(data)->m_formats.append(QString::fromUtf8(type));
                }
            };
            ext_data_control_offer_v1_add_listener(offer, &types, data);
        },
        [](void *data, auto *, ext_data_control_offer_v1 *offer) {
            static_cast<ClipboardKeeper *>(data)->selectionChanged(offer);
            if (offer)
                ext_data_control_offer_v1_destroy(offer);
        },
        [](void *data, ext_data_control_device_v1 *device) {
            auto *self = static_cast<ClipboardKeeper *>(data);
            self->forget();
            self->releaseSource();
            ext_data_control_device_v1_destroy(device);
            ext_data_control_manager_v1_destroy(self->m_manager);
            self->m_manager = nullptr;
            self->m_device = nullptr;
        },
        [](void *, auto *, ext_data_control_offer_v1 *offer) {
            if (offer)
                ext_data_control_offer_v1_destroy(offer);
        }
    };
    ext_data_control_device_v1_add_listener(m_device, &listener, this);
}

void ClipboardKeeper::clear()
{
    forget();
    if (m_device)
        ext_data_control_device_v1_set_selection(m_device, nullptr);
    releaseSource();
}

void ClipboardKeeper::releaseSource()
{
    if (m_source)
        ext_data_control_source_v1_destroy(m_source);
    m_source = nullptr;
    m_restored.reset();
}

const QMimeData *ClipboardKeeper::fileData() const
{
    return m_restored ? m_restored.get() : m_files.get();
}

void ClipboardKeeper::forget()
{
    m_restoreTimer.stop();
    m_readTimeout.stop();
    m_empty = false;
    for (auto *reader : std::as_const(m_readers))
        closeReader(reader);
    m_readers.clear();
    m_data.clear();
    m_bytes = 0;
    m_files.reset();
    if (std::exchange(m_readingFiles, false))
        emit fileReadFinished();
}

void ClipboardKeeper::selectionChanged(ext_data_control_offer_v1 *offer)
{
    if (!offer) {
        releaseSource();
        m_empty = true;
        m_files.reset();
        if (std::exchange(m_readingFiles, false))
            emit fileReadFinished();
        m_restoreTimer.start();
        return;
    }
    forget();
    if (m_formats.contains(kRestoredMime))
        return;
    releaseSource();
    if (m_formats.contains(kSecretMime))
        return;

    // Request every pipe from this exact offer before the owner can disappear.
    // A new wl-paste process per type could instead read a later selection.
    const auto formats = formatsToKeep(m_formats);
    if (formats.isEmpty() || formats.size() > kMaxFormats)
        return;
    m_readingFiles = formats.contains(QStringLiteral("text/uri-list"))
        || formats.contains(QLatin1String(Detail::kGnomeFilesMime));
    m_readTimeout.start();
    for (const auto &format : formats) {
        readFormat(offer, format);
        if (!m_readTimeout.isActive())
            return;
    }
    wl_display_flush(qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>()->display());
}

void ClipboardKeeper::readFormat(ext_data_control_offer_v1 *offer, const QString &format)
{
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) < 0) {
        forget();
        return;
    }
    if (fcntl(fds[0], F_SETFL, O_NONBLOCK) < 0) {
        close(fds[0]);
        close(fds[1]);
        forget();
        return;
    }
    ext_data_control_offer_v1_receive(offer, format.toUtf8().constData(), fds[1]);
    close(fds[1]);
    auto *reader = new QSocketNotifier(fds[0], QSocketNotifier::Read, this);
    m_readers.append(reader);
    connect(reader, &QSocketNotifier::activated, this, [this, reader, format] {
        char buffer[65536];
        const auto count = read(reader->socket(), buffer, sizeof(buffer));
        if (count < 0 && (errno == EAGAIN || errno == EINTR))
            return;
        if (count < 0 || m_bytes + count > kMaxBytes) {
            forget();
            return;
        }
        if (count > 0) {
            m_data[format].append(buffer, count);
            m_bytes += count;
            return;
        }

        m_readers.removeOne(reader);
        closeReader(reader);
        if (m_readers.isEmpty()) {
            m_readTimeout.stop();
            // Publish only complete data from this offer. A replacement or a
            // failed read wakes pending requests without exposing partial URLs.
            if (std::exchange(m_readingFiles, false)) {
                m_files = std::make_unique<QMimeData>();
                for (const auto &type : {QStringLiteral("text/uri-list"),
                                         QString::fromLatin1(Detail::kClipboardCutMime),
                                         QString::fromLatin1(Detail::kGnomeFilesMime)}) {
                    if (m_data.contains(type))
                        m_files->setData(type, m_data.value(type));
                }
                emit fileReadFinished();
            }
            restore();
        }
    });
}

void ClipboardKeeper::restore()
{
    // Either the grace period or the last pipe can finish first.
    if (!m_empty || m_restoreTimer.isActive() || !m_readers.isEmpty() || m_data.isEmpty())
        return;
    // Publish the original bytes directly. Older KGuiAddons tries to encode
    // every image from a QImage and sends nothing for an encoded PNG.
    m_restored = std::make_unique<QMimeData>();
    m_source = ext_data_control_manager_v1_create_data_source(m_manager);
    static const ext_data_control_source_v1_listener listener{
        [](void *data, auto *, const char *type, int32_t fd) {
            auto *self = static_cast<ClipboardKeeper *>(data);
            auto *copy = self->m_restored.get();
            if (copy->children().size() >= kMaxFormats) {
                close(fd);
                return;
            }
            new PipeWriter(fd, copy->data(QString::fromUtf8(type)), copy);
        },
        [](void *data, auto *) { static_cast<ClipboardKeeper *>(data)->releaseSource(); }
    };
    ext_data_control_source_v1_add_listener(m_source, &listener, this);
    // All supported KWin versions reject this offer if a newer copy exists.
    m_data.insert(kRestoredMime, QByteArrayLiteral("1"));
    for (auto it = m_data.cbegin(); it != m_data.cend(); ++it) {
        m_restored->setData(it.key(), it.value());
        ext_data_control_source_v1_offer(m_source, it.key().toUtf8().constData());
    }
    forget();
    ext_data_control_device_v1_set_selection(m_device, m_source);
}

} // namespace KosPlatform
