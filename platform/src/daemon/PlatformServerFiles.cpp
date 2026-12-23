#include "PlatformServer.h"
#include "FileSearch.h"
#include "FileSearchSettings.h"
#include "PlatformDbus.h"
#include "PlatformPaths.h"
#include "PlatformProcess.h"

#include <KService>
#include <QByteArray>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusObjectPath>
#include <QDBusPendingCallWatcher>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QJsonArray>
#include <QList>
#include <QMimeDatabase>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>
#include <QUrl>
#include <QVariant>
#include <QtConcurrent>
#include <filesystem>

namespace KosPlatform {
using namespace Detail;

namespace {

struct CopyResult {
    QString error;
};

// Runs on a m_copyPool thread: QFile/QSaveFile are plain file objects and
// safe off the event loop. The 1MiB chunk loop matches the old inline
// implementation, including the QSaveFile commit() fsync.
CopyResult copyFileChunked(const QString &source, const QString &destination)
{
    QFile input(source);
    QSaveFile output(destination);
    if (!input.open(QIODevice::ReadOnly))
        return {QStringLiteral("open-source")};
    if (!output.open(QIODevice::WriteOnly))
        return {QStringLiteral("open-destination")};
    while (!input.atEnd()) {
        const QByteArray chunk = input.read(1024 * 1024);
        if (chunk.isEmpty() && !input.atEnd())
            return {QStringLiteral("read")};
        if (output.write(chunk) != chunk.size())
            return {QStringLiteral("write")};
    }
    if (!output.commit())
        return {QStringLiteral("commit")};
    return {};
}

// Resolves a storage id to an installed application .desktop file. KService
// owns KDE's search path (including Flatpak exports); the XDG applications
// directories are the fallback for sessions where the service cache has not
// been built yet. Only application entries are accepted.
QString resolveApplicationDesktopFile(const QString &desktopId)
{
    const KService::Ptr service = KService::serviceByStorageId(desktopId);
    if (service && service->isApplication()) {
        const QString entryPath = service->entryPath();
        // A cached service can outlive its entry file; fall through so the
        // XDG directories still get a chance to resolve the id.
        if (!entryPath.isEmpty() && QFileInfo(entryPath).isFile())
            return entryPath;
    }

    const QString candidate = resolveDesktopFile(desktopId);
    if (candidate.isEmpty())
        return {};
    const KService fallback(candidate);
    return fallback.isApplication() ? candidate : QString();
}

QString freedesktopTrashRoot()
{
    QString dataHome = qEnvironmentVariable("XDG_DATA_HOME");
    if (dataHome.isEmpty())
        dataHome = QDir(QStandardPaths::writableLocation(QStandardPaths::HomeLocation))
            .filePath(QStringLiteral(".local/share"));
    const QFileInfo info(dataHome);
    if (!info.isAbsolute())
        return {};
    return QDir(info.absoluteFilePath()).filePath(QStringLiteral("Trash"));
}

bool removeTrashEntry(const QString &path)
{
    const QFileInfo info(path);
    if (info.isSymLink() || !info.isDir())
        return QFile::remove(path);
    return QDir(path).removeRecursively();
}

bool emptyTrashDirectory(const QString &directory)
{
    const QFileInfo rootInfo(directory);
    if (!rootInfo.exists())
        return true;
    if (!rootInfo.isDir() || rootInfo.isSymLink())
        return false;
    QDirIterator iterator(directory, QDir::NoDotAndDotDot | QDir::AllEntries
                          | QDir::Hidden | QDir::System);
    while (iterator.hasNext()) {
        iterator.next();
        if (!removeTrashEntry(iterator.filePath()))
            return false;
    }
    return true;
}

QString uniquePath(const QString &destination, const QString &baseName)
{
    QString candidate = QDir(destination).filePath(baseName);
    if (!QFileInfo::exists(candidate) && !QFileInfo(candidate).isSymLink())
        return candidate;
    const QFileInfo sourceInfo(baseName);
    const QString suffix = sourceInfo.suffix();
    const QString stem = suffix.isEmpty() ? baseName
                                          : baseName.left(baseName.size() - suffix.size() - 1);
    for (int index = 1; index < 10000; ++index) {
        const QString copyName = suffix.isEmpty()
            ? QStringLiteral("%1 (copy %2)").arg(stem).arg(index)
            : QStringLiteral("%1 (copy %2).%3").arg(stem).arg(index).arg(suffix);
        candidate = QDir(destination).filePath(copyName);
        if (!QFileInfo::exists(candidate) && !QFileInfo(candidate).isSymLink())
            return candidate;
    }
    return {};
}

bool copyRecursively(const QString &source, const QString &target)
{
    const QFileInfo info(source);
    // Preserve the link itself, including its relative target. Following a
    // directory link can copy outside the source tree or recurse in a cycle.
    if (info.isSymLink()) {
        std::error_code error;
        const auto link = std::filesystem::read_symlink(
            std::filesystem::path(QFile::encodeName(source).constData()), error);
        if (error)
            return false;
        std::filesystem::create_symlink(link,
            std::filesystem::path(QFile::encodeName(target).constData()), error);
        return !error;
    }
    if (info.isDir()) {
        // The parent already exists. An atomic mkdir rejects a target claimed
        // by another transfer rather than merging two unrelated directories.
        if (!QDir().mkdir(target))
            return false;
        QDirIterator iterator(source, QDir::NoDotAndDotDot | QDir::AllEntries
                                         | QDir::Hidden | QDir::System);
        while (iterator.hasNext()) {
            iterator.next();
            const QString childTarget = QDir(target).filePath(iterator.fileName());
            if (!copyRecursively(iterator.filePath(), childTarget))
                return false;
        }
        return true;
    }
    // Special files such as FIFOs are not ordinary copy inputs and may block
    // indefinitely. Fail before a move can remove the source directory.
    return info.isFile() && QFile::copy(source, target);
}

bool moveOrCopy(const QString &source, const QString &destination, bool move)
{
    const QFileInfo sourceInfo(source);
    if (!sourceInfo.exists())
        return false;
    if (sourceInfo.isDir() && destination.startsWith(sourceInfo.absoluteFilePath() + QDir::separator()))
        return false;
    if (move && QFile::rename(source, destination))
        return true;
    if (!copyRecursively(source, destination))
        return false;
    if (!move)
        return true;
    return sourceInfo.isDir() ? QDir(source).removeRecursively() : QFile::remove(source);
}

} // namespace

// Copy/transfer queue bounds. The pool runs 2 threads; without a queue cap a
// client batch-submitting copies onto a slow disk grows the queue for as long
// as it keeps sending, and each entry holds its path list until it runs.
// Bounds mirror the general in-flight admission in PlatformServer.cpp
// (peer 32 / total 256) scaled to what a 2-thread pool can realistically drain.
namespace {
constexpr int kMaxCopyJobsTotal = 32;
constexpr int kMaxCopyJobsPerPeer = 8;
} // namespace

bool PlatformServer::admitCopyJob(QLocalSocket *socket, const QJsonObject &request)
{
    if (m_copyJobs < kMaxCopyJobsTotal)
        return ++m_copyJobs, true;
    respond(socket, request, false, {}, QStringLiteral("busy"),
            QStringLiteral("文件操作队列已满"), true);
    return false;
}

void PlatformServer::releaseCopyJob()
{
    Q_ASSERT(m_copyJobs > 0);
    --m_copyJobs;
}

bool PlatformServer::handleFileOperation(QLocalSocket *socket, const QJsonObject &request)
{
    const QString op = operation(request);
    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    if (op == QStringLiteral("file.search.settings.get")) {
        auto snapshot = FileSearchSettings::load().snapshot();
        if (!m_fileSearch) {
            snapshot.insert("status", QJsonObject{{"started", false}});
            respond(socket, request, true, snapshot);
        } else if (!m_fileSearch->status(
            [this, peer = QPointer<QLocalSocket>(socket), request, snapshot](const QJsonObject &status) mutable {
                snapshot.insert("status", status);
                if (peer && peer->state() == QLocalSocket::ConnectedState)
                    respond(peer, request, true, snapshot);
            })) {
            respond(socket, request, false, {}, QStringLiteral("busy"),
                    QStringLiteral("File search busy"), true);
        }
        return true;
    }
    if (op == QStringLiteral("file.search.settings.set")) {
        FileSearchSettings settings;
        QString error;
        if (!FileSearchSettings::save(payload, settings, error)) {
            respond(socket, request, false, {}, QStringLiteral("search-settings-failed"), error);
            return true;
        }
        if (m_fileSearch)
            m_fileSearch->setRoots(settings.roots());
        respond(socket, request, true, settings.snapshot());
        return true;
    }
    if (op == QStringLiteral("file.search")) {
        const auto query = payload.value("query");
        const auto count = payload.value("limit");
        const int limit = count.isUndefined() ? 40 : count.toInt(-1);
        if (!query.isString() || query.toString().size() > 512
            || query.toString().contains(QChar::Null) || limit < 1 || limit > 64) {
            respond(socket, request, false, {}, QStringLiteral("invalid-payload"),
                    QStringLiteral("Invalid file search query or limit"));
            return true;
        }
        if (!m_fileSearch) {
            m_fileSearch = new FileSearch(FileSearchSettings::load().roots(), this);
            connect(m_fileSearch, &FileSearch::changed, this, [this] {
                const QJsonObject event{{"event", "file.search-changed"}, {"payload", QJsonObject{}}};
                for (auto *peer : m_buffers.keys()) {
                    if (peer->property("fileSearchClient").toBool())
                        sendEvent(peer, event);
                }
            });
        }
        socket->setProperty("fileSearchClient", true);
        const bool queued = m_fileSearch->query(query.toString(), limit,
            [this, peer = QPointer<QLocalSocket>(socket), request](const QJsonObject &result) {
                if (peer && peer->state() == QLocalSocket::ConnectedState)
                    respond(peer, request, true, result);
            });
        if (!queued)
            respond(socket, request, false, {}, QStringLiteral("busy"),
                    QStringLiteral("File search busy"), true);
        return true;
    }
    if (op == QStringLiteral("file.open")) {
        const QString path = cleanPath(payload.value(QStringLiteral("path")).toString());
        if (path.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"), QStringLiteral("文件路径无效"), false);
            return true;
        }
        // xdg-open hands the request to a GUI helper whose lifetime is not
        // this request's business; no watchdog.
        runCommand(socket, request, QStringLiteral("xdg-open"), {path}, {}, 0);
        return true;
    }
    if (op == QStringLiteral("file.copy")) {
        const QString source = cleanPath(payload.value(QStringLiteral("source")).toString());
        const QString destination = cleanCreatePath(payload.value(QStringLiteral("destination")).toString());
        if (source.isEmpty() || destination.isEmpty() || !QFileInfo(source).isFile()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"),
                    QStringLiteral("文件路径无效"), false);
            return true;
        }
        if (!QDir().mkpath(QFileInfo(destination).path())) {
            respond(socket, request, false, {}, QStringLiteral("copy-failed"),
                    QStringLiteral("无法创建目标目录"), true);
            return true;
        }
        // Reject copying onto the same file rather than replacing it with an
        // unnecessary temporary copy. Canonical
        // paths resolve symlinks; when one side has no canonical form (the
        // destination usually does not exist yet) fall back to absolutes.
        const QFileInfo sourceInfo(source);
        const QFileInfo destinationInfo(destination);
        const QString sourceCanonical = sourceInfo.canonicalFilePath();
        const QString destinationCanonical = destinationInfo.canonicalFilePath();
        const bool sameFile = !sourceCanonical.isEmpty() && !destinationCanonical.isEmpty()
            ? sourceCanonical == destinationCanonical
            : sourceInfo.absoluteFilePath() == destinationInfo.absoluteFilePath();
        if (sameFile) {
            respond(socket, request, false, {}, QStringLiteral("copy-failed"),
                    QStringLiteral("无法复制文件"), true);
            return true;
        }
        // The copy itself runs on m_copyPool: a multi-GB transfer would
        // otherwise block every socket client, KWin broadcast and D-Bus
        // signal on this event loop for its whole duration.
        if (!admitCopyJob(socket, request))
            return true;
        auto *watcher = new QFutureWatcher<CopyResult>(this);
        const QPointer<QLocalSocket> guardedSocket(socket);
        connect(watcher, &QFutureWatcher<CopyResult>::finished, this,
                [this, watcher, guardedSocket, request, destination]() {
            watcher->deleteLater();
            releaseCopyJob();
            if (watcher->result().error.isEmpty()) {
                respond(guardedSocket.data(), request, true,
                        QJsonObject{{QStringLiteral("path"), destination}});
            } else {
                respond(guardedSocket.data(), request, false, {},
                        QStringLiteral("copy-failed"),
                        QStringLiteral("无法复制文件"), true);
            }
        });
        watcher->setFuture(QtConcurrent::run(&m_copyPool, copyFileChunked,
                                             source, destination));
        return true;
    }
    if (op == QStringLiteral("file.launch")) {
        // "打开" on a desktop launcher sends desktopFile (an absolute path),
        // "打开方式" only knows the installed storage id.
        const QString requested = payload.value(QStringLiteral("desktopFile")).toString();
        const QString desktop = resolveDesktopFile(requested.isEmpty()
            ? payload.value(QStringLiteral("desktopId")).toString() : requested);
        const QString target = cleanPath(payload.value(QStringLiteral("path")).toString());
        if (desktop.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-desktop-file"),
                    QStringLiteral("启动器不存在"), false);
            return true;
        }
        if (target.isEmpty() && payload.contains(QStringLiteral("path"))) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"), QStringLiteral("文件路径无效"), false);
            return true;
        }
        const KService::Ptr service(new KService(desktop));
        launchDesktopService(socket, request, service,
                             target.isEmpty() ? QList<QUrl>{} : QList<QUrl>{QUrl::fromLocalFile(target)});
        return true;
    }
    if (op == QStringLiteral("file.trash")) {
        // Trash the directory entry itself. Desktop shortcuts are usually
        // symlinks to installed entries; following them would trash the
        // installed entry (or fail on a root-owned one) and leave the shortcut.
        const QStringList paths = cleanEntryPaths(payload.value(QStringLiteral("paths")));
        if (paths.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"), QStringLiteral("文件路径无效"), false);
            return true;
        }
        runCommand(socket, request, QStringLiteral("gio"), QStringList{QStringLiteral("trash")} + paths, {}, 30000);
        return true;
    }
    if (op == QStringLiteral("file.trash-state")) {
        const QString root = freedesktopTrashRoot();
        if (root.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("trash-unavailable"),
                    QStringLiteral("回收站路径不可用"), false);
            return true;
        }
        const QFileInfo files(root + QStringLiteral("/files"));
        bool hasItems = false;
        if (files.exists() && files.isDir() && !files.isSymLink()) {
            QDirIterator iterator(files.absoluteFilePath(),
                                   QDir::NoDotAndDotDot | QDir::AllEntries
                                       | QDir::Hidden | QDir::System);
            hasItems = iterator.hasNext();
        }
        respond(socket, request, true,
                QJsonObject{{QStringLiteral("hasItems"), hasItems}});
        return true;
    }
    if (op == QStringLiteral("file.empty-trash")) {
        const QString root = freedesktopTrashRoot();
        if (root.isEmpty() || !emptyTrashDirectory(root + QStringLiteral("/files"))
            || !emptyTrashDirectory(root + QStringLiteral("/info"))) {
            respond(socket, request, false, {}, QStringLiteral("trash-empty-failed"),
                    QStringLiteral("无法清空回收站"), true);
            return true;
        }
        respond(socket, request, true,
                QJsonObject{{QStringLiteral("emptied"), true}});
        return true;
    }
    if (op == QStringLiteral("file.open-trash")) {
        const QString dolphin = QStandardPaths::findExecutable(QStringLiteral("dolphin"));
        if (dolphin.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("trash-unavailable"),
                    QStringLiteral("Dolphin 不可用"), false);
            return true;
        }
        // Dolphin is a long-lived GUI process; killing it on a watchdog
        // would close the file manager window the user just opened.
        runCommand(socket, request, dolphin, {QStringLiteral("trash:")}, {}, 0);
        return true;
    }
    if (op == QStringLiteral("file.rename")) {
        // The source is a directory entry: renaming a shortcut symlink must
        // rename the link, not its installed target.
        const QString source = cleanEntryPath(payload.value(QStringLiteral("source")).toString());
        const QString target = cleanPath(payload.value(QStringLiteral("target")).toString());
        if (source.isEmpty() || target.isEmpty() || QFileInfo::exists(target)
            || QFileInfo(target).isSymLink()) {
            respond(socket, request, false, {}, QStringLiteral("target-exists"), QStringLiteral("目标文件已存在或路径无效"), false);
            return true;
        }
        if (QFile::rename(source, target))
            respond(socket, request, true, QJsonObject{{QStringLiteral("path"), target}});
        else
            respond(socket, request, false, {}, QStringLiteral("rename-failed"), QStringLiteral("重命名失败"), true);
        return true;
    }
    if (op == QStringLiteral("file.create-folder") || op == QStringLiteral("file.create-file")) {
        const QString directory = cleanPath(payload.value(QStringLiteral("directory")).toString());
        if (directory.isEmpty() || !QFileInfo(directory).isDir()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"), QStringLiteral("文件路径无效"), false);
            return true;
        }
        const QString baseName = op.endsWith(QStringLiteral("folder"))
            ? QStringLiteral("untitled folder") : QStringLiteral("untitled file.txt");
        QString path = uniquePath(directory, baseName);
        const bool ok = path.isEmpty() ? false
            : (op.endsWith(QStringLiteral("folder")) ? QDir().mkpath(path)
               : [&path] { QFile file(path); return file.open(QIODevice::WriteOnly); }());
        if (ok)
            respond(socket, request, true, QJsonObject{{QStringLiteral("path"), path}});
        else
            respond(socket, request, false, {}, QStringLiteral("create-failed"), QStringLiteral("创建失败"), true);
        return true;
    }
    if (op == QStringLiteral("file.create-desktop-shortcut")) {
        // A desktop shortcut is a link to the installed entry, not caller
        // content. The payload intentionally has no source, destination or
        // file data: the daemon owns both ends of the operation.
        const QString desktopId = payload.value(QStringLiteral("desktopId")).toString().trimmed();
        if (desktopId.isEmpty() || desktopId.contains(QChar('/'))
            || desktopId.contains(QChar('\\')) || desktopId.size() > 255) {
            respond(socket, request, false, {}, QStringLiteral("invalid-desktop-id"),
                    QStringLiteral("应用标识无效"), false);
            return true;
        }
        const QString entryPath = resolveApplicationDesktopFile(desktopId);
        if (entryPath.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("application-not-found"),
                    QStringLiteral("应用启动器不存在"), false);
            return true;
        }
        const QFileInfo source(entryPath);
        if (!source.isFile()
            || !source.fileName().endsWith(QStringLiteral(".desktop"), Qt::CaseInsensitive)
            || source.fileName().startsWith(QLatin1Char('.'))) {
            respond(socket, request, false, {}, QStringLiteral("invalid-desktop-entry"),
                    QStringLiteral("应用启动器文件无效"), false);
            return true;
        }
        const QString directory = QStandardPaths::writableLocation(QStandardPaths::DesktopLocation);
        if (directory.isEmpty() || !QFileInfo(directory).isDir()) {
            respond(socket, request, false, {}, QStringLiteral("desktop-directory-unavailable"),
                    QStringLiteral("桌面目录不可用"), false);
            return true;
        }
        const QString destination = QDir(directory).filePath(source.fileName());
        const QFileInfo existing(destination);
        // Never replace a file the user already has on the desktop, including
        // a dangling link. The client treats created:false as "already there".
        if (existing.exists() || existing.isSymLink()) {
            respond(socket, request, true,
                    QJsonObject{{QStringLiteral("path"), destination},
                                {QStringLiteral("created"), false}});
            return true;
        }
        // Link to the entry path rather than its canonical target: a Flatpak
        // export link must keep following the current deployment, and a
        // package-managed entry must stay in sync with its own updates.
        if (!QFile::link(source.absoluteFilePath(), destination)) {
            respond(socket, request, false, {}, QStringLiteral("shortcut-create-failed"),
                    QStringLiteral("无法创建桌面快捷方式"), true);
            return true;
        }
        respond(socket, request, true,
                QJsonObject{{QStringLiteral("path"), destination},
                            {QStringLiteral("created"), true}});
        return true;
    }
    if (op == QStringLiteral("file.transfer")) {
        const QString destination = cleanPath(payload.value(QStringLiteral("destination")).toString());
        const QString mode = payload.value(QStringLiteral("mode")).toString();
        const bool move = mode == QStringLiteral("move");
        // Transfer the directory entries themselves. Resolving a shortcut
        // symlink would move/copy the installed entry instead of the shortcut.
        const QStringList paths = cleanEntryPaths(payload.value(QStringLiteral("paths")));
        if (destination.isEmpty() || paths.isEmpty()
            || (mode != QStringLiteral("copy") && !move)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-transfer"),
                    QStringLiteral("文件传输请求无效"), false);
            return true;
        }
        if (!QFileInfo(destination).isDir() && !QDir().mkpath(destination)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-destination"),
                    QStringLiteral("目标文件夹无效"), false);
            return true;
        }
        // Directory traversal and cross-filesystem moves can take as long as
        // file.copy; keep both off the socket/event loop.
        if (!admitCopyJob(socket, request))
            return true;
        using TransferResult = QPair<bool, QStringList>;
        auto *watcher = new QFutureWatcher<TransferResult>(this);
        const QPointer<QLocalSocket> guardedSocket(socket);
        connect(watcher, &QFutureWatcherBase::finished, this,
                [this, watcher, guardedSocket, request, mode] {
            const auto result = watcher->result();
            watcher->deleteLater();
            releaseCopyJob();
            if (!result.first) {
                respond(guardedSocket.data(), request, false, {},
                        QStringLiteral("transfer-failed"), QStringLiteral("文件传输未完成"), true);
                return;
            }
            respond(guardedSocket.data(), request, true,
                    QJsonObject{{QStringLiteral("paths"), jsonPaths(result.second)},
                                {QStringLiteral("mode"), mode}});
        });
        watcher->setFuture(QtConcurrent::run(&m_copyPool, [paths, destination, move] {
            QStringList transferred;
            for (const QString &source : paths) {
                const QString target = uniquePath(destination, QFileInfo(source).fileName());
                if (target.isEmpty() || target == source || !moveOrCopy(source, target, move))
                    return TransferResult(false, transferred);
                transferred.append(target);
            }
            return TransferResult(true, transferred);
        }));
        return true;
    }
    if (op == QStringLiteral("file.properties") || op == QStringLiteral("file.reveal")) {
        const bool reveal = op == QStringLiteral("file.reveal");
        const QJsonValue value = reveal ? QJsonValue(QJsonArray{payload.value("path")})
                                        : payload.value(QStringLiteral("paths"));
        const QJsonArray items = value.toArray();
        const QJsonValue tokenValue = payload.value(QStringLiteral("startupId"));
        if (!value.isArray() || items.isEmpty() || items.size() > 256
            || (!tokenValue.isUndefined() && !tokenValue.isString())
            || tokenValue.toString().size() > 1024) {
            respond(socket, request, false, {}, QStringLiteral("invalid-payload"),
                    QStringLiteral("请选择 1 到 256 个项目查看属性"), false);
            return true;
        }
        QStringList uris;
        for (const QJsonValue &item : items) {
            const QString path = item.toString();
            const QFileInfo info(path);
            if (!item.isString() || path.isEmpty() || path.contains(QChar('\0'))
                || !info.isAbsolute() || (!info.exists() && !info.isSymLink())) {
                respond(socket, request, false, {}, QStringLiteral("invalid-path"),
                        QStringLiteral("项目不存在或文件路径无效"), false);
                return true;
            }
            // Properties belong to the selected link, not its canonical target.
            const QString uri = QUrl::fromLocalFile(QDir::cleanPath(path))
                                    .toString(QUrl::FullyEncoded);
            if (!uris.contains(uri))
                uris.append(uri);
        }
        const QString service = QStringLiteral("org.freedesktop.FileManager1");
        const QPointer<QLocalSocket> guardedSocket(socket);
        auto unavailable = [this, guardedSocket, request] {
            respond(guardedSocket.data(), request, false, {},
                    QStringLiteral("properties-unavailable"),
                    QStringLiteral("文件管理器属性窗口不可用，请安装或启动 Dolphin 后重试"), true);
        };
        auto dispatch = [this, guardedSocket, request, service, uris, reveal,
                         startupId = tokenValue.toString()] {
            if (!guardedSocket || guardedSocket->state() != QLocalSocket::ConnectedState)
                return;
            QDBusMessage show = QDBusMessage::createMethodCall(
                service, QStringLiteral("/org/freedesktop/FileManager1"), service,
                reveal ? QStringLiteral("ShowItems") : QStringLiteral("ShowItemProperties"));
            show.setArguments({uris, startupId});
            // Some providers reply only when the dialog closes. A successful
            // send acknowledges dispatch, never completion of the native UI.
            const bool queued = QDBusConnection::sessionBus().send(show);
            respond(guardedSocket.data(), request, queued,
                    queued ? QJsonObject{{QStringLiteral("queued"), true}} : QJsonObject{},
                    QStringLiteral("properties-failed"),
                    QStringLiteral("无法打开属性窗口"), true);
        };
        QDBusMessage owner = QDBusMessage::createMethodCall(
            QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
            QStringLiteral("org.freedesktop.DBus"), QStringLiteral("NameHasOwner"));
        owner.setArguments({service});
        auto *watcher = new QDBusPendingCallWatcher(
            QDBusConnection::sessionBus().asyncCall(owner, 3000), this);
        connect(watcher, &QDBusPendingCallWatcher::finished, this,
                [this, watcher, guardedSocket, service, dispatch, unavailable] {
            const QDBusMessage reply = watcher->reply();
            watcher->deleteLater();
            if (!guardedSocket || guardedSocket->state() != QLocalSocket::ConnectedState)
                return;
            if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().size() != 1) {
                unavailable();
                return;
            }
            if (reply.arguments().constFirst().toBool()) {
                dispatch();
                return;
            }
            QDBusMessage activate = QDBusMessage::createMethodCall(
                QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
                QStringLiteral("org.freedesktop.DBus"), QStringLiteral("StartServiceByName"));
            activate.setArguments({service, QVariant::fromValue(uint(0))});
            auto *started = new QDBusPendingCallWatcher(
                QDBusConnection::sessionBus().asyncCall(activate, 5000), this);
            connect(started, &QDBusPendingCallWatcher::finished, this,
                    [started, dispatch, unavailable] {
                const bool ok = started->reply().type() != QDBusMessage::ErrorMessage;
                started->deleteLater();
                if (ok) dispatch();
                else unavailable();
            });
        });
        return true;
    }
    if (op == QStringLiteral("file.open-with")) {
        const QString path = cleanPath(payload.value(QStringLiteral("path")).toString());
        if (path.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"), QStringLiteral("文件路径无效"), false);
            return true;
        }
        const QString requestedMime = payload.value(QStringLiteral("mime")).toString().trimmed();
        const QPointer<QLocalSocket> guardedSocket(socket);
        auto finish = [this, guardedSocket, request, path](const QString &mime) {
            if (mime.isEmpty()) {
                respond(guardedSocket.data(), request, false, {}, QStringLiteral("mime-unavailable"),
                        QStringLiteral("无法确定文件类型"), false);
                return;
            }
            auto *process = new QProcess(this);
            process->setProgram(QStringLiteral("gio"));
            process->setArguments({QStringLiteral("mime"), mime});
            armProcessWatchdog(process, 10000);
            connect(process, &QProcess::errorOccurred, this,
                    [this, guardedSocket, request, process](QProcess::ProcessError) {
                QObject::disconnect(process, &QProcess::finished, this, nullptr);
                respond(guardedSocket.data(), request, false, {}, QStringLiteral("open-with-failed"),
                        QStringLiteral("无法读取打开方式"), true);
                process->deleteLater();
            });
            connect(process, &QProcess::finished, this,
                    [this, guardedSocket, request, process, mime, path](int exitCode, QProcess::ExitStatus) {
                const QString output = QString::fromUtf8(process->readAllStandardOutput());
                if (exitCode != 0) {
                    respond(guardedSocket.data(), request, false, {}, QStringLiteral("open-with-failed"),
                            QStringLiteral("无法读取打开方式"), true);
                    process->deleteLater();
                    return;
                }
                QString defaultId;
                QStringList handlers;
                const QStringList lines = output.split(QRegularExpression(QStringLiteral("\\r?\\n")));
                for (const QString &line : lines) {
                    const QString trimmed = line.trimmed();
                    const QRegularExpressionMatch defaultMatch =
                        QRegularExpression(QStringLiteral("^Default application.*:\\s*(\\S+)$"))
                            .match(trimmed);
                    if (defaultMatch.hasMatch())
                        defaultId = defaultMatch.captured(1);
                    const QRegularExpressionMatch idMatch =
                        QRegularExpression(QStringLiteral("^(\\S+\\.desktop)$")).match(trimmed);
                    if (idMatch.hasMatch() && !handlers.contains(idMatch.captured(1)))
                        handlers.append(idMatch.captured(1));
                }
                if (!defaultId.isEmpty() && !handlers.contains(defaultId))
                    handlers.prepend(defaultId);
                respond(guardedSocket.data(), request, true,
                        QJsonObject{{QStringLiteral("path"), path},
                                    {QStringLiteral("mime"), mime},
                                    {QStringLiteral("defaultId"), defaultId},
                                    {QStringLiteral("handlers"), QJsonArray::fromStringList(handlers)}});
                process->deleteLater();
            });
            process->start();
        };
        if (!requestedMime.isEmpty()) {
            finish(requestedMime);
            return true;
        }
        auto *info = new QProcess(this);
        info->setProgram(QStringLiteral("gio"));
        info->setArguments({QStringLiteral("info"), QStringLiteral("-a"),
                            QStringLiteral("standard::content-type"), path});
        armProcessWatchdog(info, 10000);
        connect(info, &QProcess::errorOccurred, this,
                [this, info, finish](QProcess::ProcessError) {
            QObject::disconnect(info, &QProcess::finished, this, nullptr);
            finish(QString());
            info->deleteLater();
        });
        connect(info, &QProcess::finished, this,
                [info, finish](int exitCode, QProcess::ExitStatus) {
            const QString output = QString::fromUtf8(info->readAllStandardOutput());
            QString mime;
            if (exitCode == 0) {
                const QRegularExpressionMatch match =
                    QRegularExpression(QStringLiteral("standard::content-type:\\s*(\\S+)"))
                        .match(output);
                if (match.hasMatch())
                    mime = match.captured(1);
            }
            finish(mime);
            info->deleteLater();
        });
        info->start();
        return true;
    }
    if (op == QStringLiteral("file.set-default")) {
        const QString mime = payload.value(QStringLiteral("mime")).toString().trimmed();
        const QString desktopId = payload.value(QStringLiteral("desktopId")).toString().trimmed();
        if (mime.isEmpty() || desktopId.isEmpty() || desktopId.contains(QChar('/'))
            || !desktopId.endsWith(QStringLiteral(".desktop"))) {
            respond(socket, request, false, {}, QStringLiteral("invalid-handler"),
                    QStringLiteral("默认应用无效"), false);
            return true;
        }
        runCommand(socket, request, QStringLiteral("gio"),
                   {QStringLiteral("mime"), mime, desktopId}, {}, 15000);
        return true;
    }
    if (op == QStringLiteral("file.open-kde")) {
        const QString path = cleanPath(payload.value(QStringLiteral("path")).toString());
        if (path.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"),
                    QStringLiteral("文件路径无效"), false);
            return true;
        }
        QDBusInterface portal(QStringLiteral("org.freedesktop.impl.portal.desktop.kde"),
                              QStringLiteral("/org/freedesktop/portal/desktop"),
                              QStringLiteral("org.freedesktop.portal.AppChooser"),
                              QDBusConnection::sessionBus());
        portal.setTimeout(kDbusCallTimeoutMs);
        if (!portal.isValid()) {
            respond(socket, request, false, {}, QStringLiteral("open-with-unavailable"),
                    QStringLiteral("KDE 打开方式面板不可用"), false);
            return true;
        }
        const QString mime = QMimeDatabase().mimeTypeForFile(
            path, QMimeDatabase::MatchExtension).name();
        QVariantMap options;
        options.insert(QStringLiteral("content_type"), mime);
        options.insert(QStringLiteral("uri"), QUrl::fromLocalFile(path).toString());
        options.insert(QStringLiteral("filename"), QFileInfo(path).fileName());
        options.insert(QStringLiteral("modal"), true);
        QString token = requestId(request);
        token.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_]")),
                      QStringLiteral("_"));
        if (token.isEmpty())
            token = QStringLiteral("request");
        const QDBusPendingCall pending = portal.asyncCall(
            QStringLiteral("ChooseApplication"),
            QVariant::fromValue(QDBusObjectPath(
                QStringLiteral("/org/freedesktop/portal/desktop/request/kos_open_with_")
                    + token)),
            QString(), QString(), QStringList(), options);
        auto *watcher = new QDBusPendingCallWatcher(pending, this);
        connect(watcher, &QDBusPendingCallWatcher::finished, this,
                [this, guardedSocket = QPointer<QLocalSocket>(socket),
                 request, path, watcher] {
            const QDBusMessage reply = watcher->reply();
            watcher->deleteLater();
            if (reply.type() == QDBusMessage::ErrorMessage
                || reply.arguments().size() < 2
                || reply.arguments().at(0).toUInt() != 0) {
                respond(guardedSocket.data(), request, false, {}, QStringLiteral("open-with-failed"),
                        QStringLiteral("KDE 打开方式面板调用失败"), true);
                return;
            }
            const QString applicationId = reply.arguments().at(1).toMap()
                                              .value(QStringLiteral("choice")).toString();
            if (applicationId.isEmpty()) {
                respond(guardedSocket.data(), request, true,
                        QJsonObject{{QStringLiteral("cancelled"), true}});
                return;
            }
            const QString desktop = resolveDesktopFile(applicationId);
            if (desktop.isEmpty()) {
                respond(guardedSocket.data(), request, false, {}, QStringLiteral("open-with-failed"),
                        QStringLiteral("无法启动选中的应用"), true);
                return;
            }
            launchDesktopService(guardedSocket.data(), request, KService::Ptr(new KService(desktop)),
                                 {QUrl::fromLocalFile(path)});
        });
        return true;
    }
    return false;
}

} // namespace KosPlatform
