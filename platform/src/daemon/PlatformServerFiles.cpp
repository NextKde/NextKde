#include "PlatformServer.h"
#include "PlatformDbus.h"
#include "PlatformPaths.h"
#include "PlatformProcess.h"
#include "TrashWatcher.h"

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
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QSaveFile>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QStringList>
#include <QUrl>
#include <QVariant>
#include <QtConcurrent>
#include <filesystem>
#include <cerrno>
#include <dirent.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <sys/syscall.h>
#include <sys/stat.h>
#include <sys/vfs.h>
#include <linux/magic.h>
#include <unistd.h>

namespace KosPlatform {
using namespace Detail;

namespace {

struct CopyResult {
    QString error;
};

CopyResult copyContents(QFile &input, QFileDevice &output)
{
    while (!input.atEnd()) {
        const QByteArray chunk = input.read(1024 * 1024);
        if (chunk.isEmpty() && !input.atEnd())
            return {QStringLiteral("read")};
        if (output.write(chunk) != chunk.size())
            return {QStringLiteral("write")};
    }
    if (input.error() != QFileDevice::NoError)
        return {QStringLiteral("read")};
    return {};
}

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
    const auto copied = copyContents(input, output);
    if (!copied.error.isEmpty())
        return copied;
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

// Resolve one component at a time relative to the opened parent. Never
// descend through a link or a mount (including a same-device bind mount).
int openTrashDir(int parent, const char *name)
{
    open_how how{};
    how.flags = O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC;
    how.resolve = RESOLVE_NO_XDEV;
    return ::syscall(SYS_openat2, parent, name, &how, sizeof(how));
}

bool trashNames(int fd, QList<QByteArray> &names)
{
    const int copy = ::fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (copy < 0)
        return false;
    DIR *dir = ::fdopendir(copy);
    if (!dir) {
        ::close(copy);
        return false;
    }
    const auto closeDir = qScopeGuard([dir] { ::closedir(dir); });
    for (;;) {
        errno = 0;
        const auto *entry = ::readdir(dir);
        if (!entry)
            return errno == 0;
        const QByteArray name(entry->d_name);
        if (name != "." && name != "..")
            names.append(name);
    }
}

bool sameEntry(int parent, const char *name, const struct stat &original)
{
    struct stat current{};
    return ::fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW) == 0
        && current.st_dev == original.st_dev && current.st_ino == original.st_ino;
}

bool removeTrashItem(int parent, const char *name)
{
    // unlinkat removes symlinks themselves, including dangling links.
    if (::unlinkat(parent, name, 0) == 0)
        return true;
    if (errno != EISDIR)
        return false;
    const int fd = openTrashDir(parent, name);
    if (fd < 0)
        return false;
    const auto closeDir = qScopeGuard([fd] { ::close(fd); });
    struct stat st{};
    QList<QByteArray> children;
    if (::fstat(fd, &st) != 0 || !trashNames(fd, children))
        return false;
    const mode_t mode = st.st_mode & 07777;
    const bool adjust = !children.isEmpty() && st.st_uid == ::geteuid()
        && (mode & S_IRWXU) != S_IRWXU;
    if (adjust && ::fchmod(fd, mode | S_IRWXU) != 0)
        return false;
    bool ok = true;
    for (const auto &child : std::as_const(children)) {
        if (!removeTrashItem(fd, child.constData()))
            ok = false;
    }
    // Restore through the same descriptor, even when a child failed or the
    // directory was renamed. Removing an empty folder needs only parent access.
    if (adjust && ::fchmod(fd, mode) != 0)
        return false;
    return ok && sameEntry(parent, name, st) && ::unlinkat(parent, name, AT_REMOVEDIR) == 0;
}

bool emptyTrash(const QString &root)
{
    if (root.isEmpty())
        return false;
    const int trash = ::open(QFile::encodeName(root), O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (trash < 0)
        return errno == ENOENT;
    const auto closeRoot = qScopeGuard([trash] { ::close(trash); });
    const int files = openTrashDir(trash, "files");
    if (files < 0)
        return errno == ENOENT;
    const auto closeFiles = qScopeGuard([files] { ::close(files); });
    const int info = openTrashDir(trash, "info");
    if (info < 0 && errno != ENOENT)
        return false;
    const auto closeInfo = qScopeGuard([info] { if (info >= 0) ::close(info); });
    QList<QByteArray> items;
    if (!trashNames(files, items))
        return false;
    bool ok = true;
    for (const auto &item : std::as_const(items)) {
        // A trash writer creates the record before moving the file. Never
        // sweep unpaired records, and pin this one until deletion finishes.
        const QByteArray record = item + ".trashinfo";
        const int fd = info < 0 ? -1 : ::openat(info, record, O_PATH | O_NOFOLLOW | O_CLOEXEC);
        if (info >= 0 && fd < 0 && errno != ENOENT) {
            ok = false;
            continue;
        }
        const auto closeRecord = qScopeGuard([fd] { if (fd >= 0) ::close(fd); });
        struct stat st{};
        if ((fd >= 0 && (::fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)))
            || !removeTrashItem(files, item.constData())) {
            ok = false;
            continue;
        }
        struct stat remaining{};
        if (fd >= 0 && (::fstatat(files, item, &remaining, AT_SYMLINK_NOFOLLOW) == 0
                        || errno != ENOENT || !sameEntry(info, record, st)
                        || ::unlinkat(info, record, 0) != 0))
            ok = false;
    }
    return ok;
}

// A free path for `baseName` in `destination`. A copy next to its original is
// numbered "a (copy 1).txt", a new file or folder "a 2.txt".
enum class NewEntry { Copy, Created };
QString uniquePath(const QString &destination, const QString &baseName, bool isDir, NewEntry kind)
{
    QString candidate = QDir(destination).filePath(baseName);
    if (!QFileInfo::exists(candidate) && !QFileInfo(candidate).isSymLink())
        return candidate;
    // The number goes before the extension. A folder has none, and what follows
    // the dot of a hidden file is its name. "tar.gz" counts as one.
    qsizetype stemSize = baseName.size();
    if (!isDir) {
        QString suffix = QMimeDatabase().suffixForFileName(baseName);
        if (suffix.isEmpty())
            suffix = QFileInfo(baseName).suffix();
        if (!suffix.isEmpty() && suffix.size() + 1 < baseName.size())
            stemSize -= suffix.size() + 1;
    }
    for (int index = 1; index < 10000; ++index) {
        const QString number = kind == NewEntry::Copy
            ? QStringLiteral(" (copy %1)").arg(index) : QStringLiteral(" %1").arg(index + 1);
        candidate = QDir(destination).filePath(
            baseName.left(stemSize) + number + baseName.mid(stemSize));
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
    struct stat original {};
    if (::lstat(QFile::encodeName(source), &original) != 0)
        return false;
    const auto path = QFile::encodeName(target);
    // Let the destination umask/default ACL narrow the source mode at creation.
    // Never restore extra access bits after copying, even when running as root.
    const mode_t mode = original.st_mode & 0777;
    const timespec times[] = {{0, UTIME_OMIT}, original.st_mtim};
    if (S_ISDIR(original.st_mode)) {
        if (::mkdir(path, mode | S_IRWXU) != 0)
            return false;
        const int fd = ::open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
        if (fd < 0)
            return false;
        const auto closeDir = qScopeGuard([fd] { ::close(fd); });
        struct stat created {};
        if (::fstat(fd, &created) != 0)
            return false;
        // FAT and exFAT expose mount-wide permissions, not per-directory modes.
        struct statfs fs {};
        const bool fixedMode = ::fstatfs(fd, &fs) == 0
            && (fs.f_type == MSDOS_SUPER_MAGIC || fs.f_type == EXFAT_SUPER_MAGIC);
        const mode_t finalMode = created.st_mode & (mode | S_ISGID);
        if (!fixedMode && (created.st_mode & 0077)
            && ::fchmod(fd, created.st_mode & (S_IRWXU | S_ISGID)) != 0)
            return false;
        QDirIterator iterator(source, QDir::NoDotAndDotDot | QDir::AllEntries
                                         | QDir::Hidden | QDir::System);
        while (iterator.hasNext()) {
            iterator.next();
            const QString childTarget = QDir(target).filePath(iterator.fileName());
            if (!copyRecursively(iterator.filePath(), childTarget))
                return false;
        }
        // Set directory times last: inserting children changes the mtime.
        return ::futimens(fd, times) == 0 && (fixedMode || ::fchmod(fd, finalMode) == 0);
    }
    if (!S_ISREG(original.st_mode))
        return false;
    QFile input(source), output(target);
    if (!input.open(QIODevice::ReadOnly))
        return false;
    const int fd = ::open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode);
    if (fd < 0)
        return false;
    const bool copied = output.open(fd, QIODevice::WriteOnly, QFileDevice::DontCloseHandle)
        && copyContents(input, output).error.isEmpty() && output.flush()
        && ::futimens(fd, times) == 0;
    output.close();
    if (::close(fd) == 0 && copied && output.error() == QFileDevice::NoError)
        return true;
    QFile::remove(target);
    return false;
}

bool moveOrCopy(const QString &source, const QString &destination, bool move)
{
    const QFileInfo sourceInfo(source);
    // Transfer a link as a link, wherever it points. On another file system
    // QFile::rename() copies the target instead, and removing a link to a
    // folder like a folder would delete everything inside that folder.
    if (sourceInfo.isSymLink())
        return copyRecursively(source, destination) && (!move || QFile::remove(source));
    if (!sourceInfo.exists())
        return false;
    if (sourceInfo.isDir() && destination.startsWith(sourceInfo.absoluteFilePath() + QDir::separator()))
        return false;
    if (move) {
        // QFile::rename can silently copy and unlink across devices before we
        // have preserved timestamps. Never overwrite a competing destination.
        if (::renameat2(AT_FDCWD, QFile::encodeName(source), AT_FDCWD,
                        QFile::encodeName(destination), RENAME_NOREPLACE) == 0)
            return true;
        if (errno != EXDEV)
            return false;
    }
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
        respond(socket, request, true,
                QJsonObject{{QStringLiteral("hasItems"), m_trashWatcher->refresh()}});
        return true;
    }
    if (op == QStringLiteral("file.empty-trash")) {
        if (m_emptyingTrash) {
            respond(socket, request, false, {}, QStringLiteral("busy"),
                    QStringLiteral("正在清空回收站"), true);
            return true;
        }
        // Thousands of small files take as long as a big copy; keep them off
        // the socket/event loop as well.
        if (!admitCopyJob(socket, request))
            return true;
        m_emptyingTrash = true;
        auto *watcher = new QFutureWatcher<bool>(this);
        const QPointer<QLocalSocket> guardedSocket(socket);
        connect(watcher, &QFutureWatcherBase::finished, this,
                [this, watcher, guardedSocket, request] {
            watcher->deleteLater();
            releaseCopyJob();
            m_emptyingTrash = false;
            if (watcher->result()) {
                respond(guardedSocket.data(), request, true,
                        QJsonObject{{QStringLiteral("emptied"), true}});
            } else {
                respond(guardedSocket.data(), request, false, {},
                        QStringLiteral("trash-empty-failed"),
                        QStringLiteral("无法清空回收站"), true);
            }
        });
        watcher->setFuture(QtConcurrent::run(&m_copyPool, emptyTrash,
                                             freedesktopTrashRoot()));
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
        const bool folder = op.endsWith(QStringLiteral("folder"));
        // The caller may name it in the language of its UI.
        QString baseName = payload.value(QStringLiteral("name")).toString().trimmed();
        if (baseName.isEmpty())
            baseName = folder ? QStringLiteral("untitled folder") : QStringLiteral("untitled file.txt");
        if (baseName.contains(QLatin1Char('/')) || baseName.contains(QChar(u'\0'))
            || baseName == QLatin1String(".") || baseName == QLatin1String("..")) {
            respond(socket, request, false, {}, QStringLiteral("invalid-path"), QStringLiteral("文件路径无效"), false);
            return true;
        }
        QString path = uniquePath(directory, baseName, folder, NewEntry::Created);
        const bool ok = path.isEmpty() ? false
            : (folder ? QDir().mkdir(path)
               : [&path] { QFile file(path); return file.open(QIODevice::WriteOnly | QIODevice::NewOnly); }());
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
                const QFileInfo info(source);
                // Cut and pasted where it already is. There is nothing to do.
                if (move && (info.exists() || info.isSymLink())
                        && QFileInfo(info.absolutePath()) == QFileInfo(destination)) {
                    transferred.append(source);
                    continue;
                }
                const QString target = uniquePath(destination, info.fileName(), info.isDir(), NewEntry::Copy);
                if (target.isEmpty() || target == source || !moveOrCopy(source, target, move))
                    return TransferResult(false, transferred);
                transferred.append(target);
            }
            return TransferResult(true, transferred);
        }));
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
            // The parser below reads the English text. Keep UTF-8, because a
            // desktop id can contain any character, and drop LANGUAGE, which
            // some C libraries still apply to C.UTF-8.
            QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
            environment.insert(QStringLiteral("LC_ALL"), QStringLiteral("C.UTF-8"));
            environment.remove(QStringLiteral("LANGUAGE"));
            process->setProcessEnvironment(environment);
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
