#include "ClipboardKeeper.h"
#include "PlatformProcess.h"

#include <KSystemClipboard>
#include <QGuiApplication>
#include <QMimeData>

namespace KosPlatform {
using namespace Detail;

namespace {

// Applications often drop their selection shortly before they disconnect, and
// KWin 6.8 refuses a restored copy while the last owner is still connected.
constexpr int kRestoreDelayMs = 200;
constexpr int kReadTimeoutMs = 10000;
constexpr qint64 kMaxFormatBytes = 64 * 1024 * 1024;

// Klipper's mark for a restored copy. KWin accepts a selection with this type
// only while the clipboard is empty, so it cannot replace a newer copy.
const QString kRestoredMime = QStringLiteral("application/x-kde-onlyReplaceEmpty");
// wl-paste reports a selection with this type as sensitive and cliphist then
// stores nothing. It is not kept here either.
const QString kSecretMime = QStringLiteral("x-kde-passwordManagerHint");

// The types Klipper keeps: text, file lists and one picture. Other types are
// private to the application and often refer to data that closes with it.
QStringList formatsToKeep(const QStringList &offered)
{
    QStringList formats;
    QString picture;
    for (const QString &format : offered) {
        if (format.startsWith(QLatin1String("image/"))) {
            if (picture.isEmpty() || format == QLatin1String("image/png"))
                picture = format;
        } else if (format.startsWith(QLatin1String("text/"))
                   || format == QLatin1String("application/json")
                   || format == QLatin1String("application/xml")
                   || format == QLatin1String("application/x-kde-suggestedfilename")) {
            formats.append(format);
        }
    }
    if (!picture.isEmpty())
        formats.append(picture);
    return formats;
}

} // namespace

ClipboardKeeper::ClipboardKeeper(const QString &wlPaste, QObject *parent)
    : QObject(parent), m_clipboard(KSystemClipboard::instance()), m_wlPaste(wlPaste)
{
    m_restoreTimer.setSingleShot(true);
    m_restoreTimer.setInterval(kRestoreDelayMs);
    connect(&m_restoreTimer, &QTimer::timeout, this, &ClipboardKeeper::restore);
    connect(m_clipboard, &KSystemClipboard::changed, this, [this](QClipboard::Mode mode) {
        if (mode == QClipboard::Clipboard)
            selectionChanged();
    });
    // KSystemClipboard answers with the daemon's own file copy until Qt has
    // seen that another application replaced it.
    connect(QGuiApplication::clipboard(), &QClipboard::dataChanged,
            this, &ClipboardKeeper::selectionChanged);
}

void ClipboardKeeper::clear()
{
    forget();
    m_clipboard->clear(QClipboard::Clipboard);
}

void ClipboardKeeper::forget()
{
    m_restoreTimer.stop();
    m_unread.clear();
    m_kept.clear();
    if (m_reader) {
        m_reader->disconnect(this);
        m_reader->kill();
        m_reader = nullptr;
    }
}

void ClipboardKeeper::selectionChanged()
{
    const QMimeData *data = m_clipboard->mimeData(QClipboard::Clipboard);
    const QStringList formats = data ? data->formats() : QStringList();
    if (formats.isEmpty()) {
        m_restoreTimer.start();
        return;
    }
    if (formats.contains(kRestoredMime))
        return;
    forget();
    if (formats.contains(kSecretMime))
        return;
    m_unread = formatsToKeep(formats);
    readNextFormat();
}

// QMimeData::data() would block the daemon until the other application has
// written everything, so wl-paste reads the selection instead.
void ClipboardKeeper::readNextFormat()
{
    if (m_unread.isEmpty())
        return;
    const QString format = m_unread.takeFirst();
    auto *process = new QProcess(this);
    m_reader = process;
    connect(process, &QProcess::finished, process, &QObject::deleteLater);
    connect(process, &QProcess::readyReadStandardOutput, this, [process] {
        if (process->bytesAvailable() > kMaxFormatBytes)
            process->kill();
    });
    connect(process, &QProcess::finished, this,
            [this, process, format](int exitCode, QProcess::ExitStatus status) {
        if (status == QProcess::NormalExit && exitCode == 0)
            m_kept.append({format, process->readAllStandardOutput()});
        readNextFormat();
    });
    armProcessWatchdog(process, kReadTimeoutMs);
    process->start(m_wlPaste, {QStringLiteral("--no-newline"),
                               QStringLiteral("--type"), format});
}

void ClipboardKeeper::restore()
{
    const QMimeData *data = m_clipboard->mimeData(QClipboard::Clipboard);
    if (m_kept.isEmpty() || (data && !data->formats().isEmpty()))
        return;
    auto *copy = new QMimeData;
    for (const auto &[format, content] : std::as_const(m_kept))
        copy->setData(format, content);
    copy->setData(kRestoredMime, QByteArrayLiteral("1"));
    m_clipboard->setMimeData(copy, QClipboard::Clipboard);
}

} // namespace KosPlatform
