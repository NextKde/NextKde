#include "NativeInstall.h"
#include <QDir>
#include <QLockFile>
#include <QFileInfo>
#include <QJsonObject>
#include <QProcess>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QTemporaryDir>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace NativeBundle {
namespace {
void owned(bool ok)
{
    require(ok, "NATIVE_CONFLICT", "Unmanaged, damaged or conflicting installation. No external package will be replaced.");
}
void io(bool ok)
{
    if (!ok) throw Failure{errno == ENOSPC ? "NATIVE_SPACE" : "NATIVE_IO", "Cannot write the user application directory."};
}
bool exists(const QString &path)
{
    struct stat st{};
    if (!::lstat(QFile::encodeName(path), &st)) return true;
    owned(errno == ENOENT);
    return false;
}
bool regular(const struct stat &s)
{
    return S_ISREG(s.st_mode) && s.st_nlink == 1 && s.st_uid == ::getuid()
        && !(s.st_mode & (S_ISUID | S_ISGID | S_IWGRP | S_IWOTH));
}
QByteArray readFile(const QString &path, qsizetype maximum, bool executable = false)
{
    const int fd = ::open(QFile::encodeName(path), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
    owned(fd >= 0);
    auto close = qScopeGuard([fd] { ::close(fd); });
    struct stat st{};
    owned(!::fstat(fd, &st) && regular(st) && st.st_size > 0 && st.st_size <= maximum
        && (st.st_mode & 07777) == (executable ? 0500 : 0400));
    QFile f;
    owned(f.open(fd, QIODevice::ReadOnly));
    const auto data = f.read(maximum + 1);
    owned(data.size() == st.st_size);
    return data;
}
void writeFile(const QString &path, const QByteArray &bytes, bool executable = false)
{
    const int fd = ::open(QFile::encodeName(path), O_WRONLY | O_CLOEXEC | O_NOFOLLOW | O_CREAT | O_EXCL, 0600);
    io(fd >= 0);
    auto close = qScopeGuard([fd] { ::close(fd); });
    qint64 done = 0;
    while (done < bytes.size()) {
        const auto n = ::write(fd, bytes.constData() + done, bytes.size() - done);
        if (n < 0 && errno == EINTR) continue;
        io(n > 0);
        done += n;
    }
    io(!::fchmod(fd, executable ? 0500 : 0400) && !::fsync(fd));
}
void directory(const QString &path, bool create = false)
{
    const auto name = QFile::encodeName(path);
    if (create && ::mkdir(name, 0700) != 0) io(errno == EEXIST);
    struct stat s{};
    owned(!::lstat(name, &s) && S_ISDIR(s.st_mode) && s.st_uid == ::getuid() && !(s.st_mode & 0022));
}
void underHome(const QString &path, bool create = false)
{
    QString dir = QDir::homePath();
    owned(QDir::cleanPath(path) == path && path.startsWith(dir + '/') && QFileInfo(dir).canonicalFilePath() == dir);
    for (const auto &name : path.mid(dir.size()+1).split('/')) {
        dir += '/' + name;
        if (!create && !exists(dir)) return;
        directory(dir, create);
    }
}
QString target(const QString &path)
{
    struct stat st{};
    const auto name = QFile::encodeName(path);
    owned(!::lstat(name, &st) && S_ISLNK(st.st_mode) && st.st_uid == ::getuid() && st.st_nlink == 1);
    char buf[4096];
    const auto length = ::readlink(name, buf, sizeof buf);
    owned(length > 0 && size_t(length) < sizeof buf);
    return QFile::decodeName(QByteArray(buf, length));
}
void newLink(const QString &to, const QString &name)
{
    io(!::symlink(QFile::encodeName(to), QFile::encodeName(name)));
}
void move(const QString &from, const QString &to, bool replace = false)
{
    io(!::renameat2(AT_FDCWD, QFile::encodeName(from), AT_FDCWD, QFile::encodeName(to),
                    replace ? RENAME_EXCHANGE : RENAME_NOREPLACE));
}
void syncDir(const QString &path)
{
    const int fd = ::open(QFile::encodeName(path), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    io(fd >= 0);
    auto close = qScopeGuard([fd] { ::close(fd); });
    io(!::fsync(fd));
}
QStringList list(const QString &dir)
{
    directory(dir);
    return QDir(dir).entryList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot, QDir::Name);
}
QByteArray marker(const QString &id, const QString &link, const QString &expected)
{
    owned(target(link) == expected);
    struct stat st{};
    owned(!::lstat(QFile::encodeName(link), &st));
    return ("NextKde native-bundle v1\n" + id + '\n' + QString::number(st.st_dev) + ':'
        + QString::number(st.st_ino) + '\n').toUtf8();
}

bool interruptedLink(const QString &parent, const QByteArray &proof)
{
    // Before exposing an inert desktop link we record its actual device and
    // inode inside a private transaction directory. A matching target alone
    // is never sufficient evidence of ownership.
    const QDir base(parent);
    const auto folders = base.entryList({".staging-*", ".removal-*"},
        QDir::Dirs | QDir::Hidden | QDir::NoSymLinks | QDir::NoDotAndDotDot);
    for (const auto &folder : folders) {
        const auto dir = base.filePath(folder);
        try {
            directory(dir);
            directory(dir + "/app");
            if (readFile(dir + "/app/.native-v1", 512) == proof) return true;
        } catch (const Failure &) { /* Unrelated or incomplete transaction. */ }
    }
    return false;
}
}

Installation::Installation(const QString &appId)
    : id(appId), parent(QDir::homePath() + "/.local/share/nextkde-apps"), root(parent + '/' + id),
      current(root + "/current"), desktop(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
          + "/applications/" + id + ".NextKdeNative.desktop"), desktopTarget(current + "/launch.desktop")
{
    owned(idValid(id) && ::getuid() != 0 && ::getuid() == ::geteuid() && ::getgid() == ::getegid());
    // Desktop Entry Exec field codes and shell metacharacters are never taken
    // from a catalog. Unsupported home paths fail closed before any write.
    owned(!QDir::homePath().contains(QRegularExpression(R"([%$"\\\x00-\x1f\x60])")));
}
QString Installation::lockPath() const
{
    underHome(parent, true);
    return parent + "/." + id + ".lock";
}
bool Installation::otherDesktop() const
{
    QStringList roots = QStandardPaths::standardLocations(QStandardPaths::GenericDataLocation);
    roots << "/usr/share" << "/var/lib/flatpak/exports/share" << QDir::homePath() + "/.local/share/flatpak/exports/share";
    for (const auto &base : roots)
        if (QFileInfo::exists(base + "/applications/" + id + ".desktop")) return true;
    return false;
}
QString Installation::versionPath(const QString &hash) const
{
    owned(digestValid(hash));
    return root + "/versions/" + hash;
}
QByteArray Installation::launcher(const QString &label) const
{
    owned(!label.isEmpty() && label.size() <= 240 && !label.contains(QRegularExpression(R"([\\\x00-\x1f])")));
    const QString text = "[Desktop Entry]\nType=Application\nName=" + label
        + " (NextKde Native)\nExec=kos-apps open --backend native-bundle --app " + id + "\nIcon=" + current
        + "/share/icon.png\nTerminal=false\nCategories=Utility;\n";
    return text.toUtf8();
}
QVariantMap Installation::version(const QString &dir, const QString &hash, bool integrity) const
{
    directory(dir);
    const auto receipt = readFile(dir + "/receipt.json", 16384);
    auto r = QJsonDocument::fromJson(receipt).object().toVariantMap();
    owned(r.size() == 15 && canonical(r) == receipt && r.value("format") == "native-bundle"
        && r.value("layoutVersion").toInt() == 1 && r.value("appId") == id && r.value("sha256") == hash
        && digestValid(hash) && digestValid(r.value("manifestSha256").toString())
        && matches("[0-9a-f]{40}", r.value("revision").toString())
        && matches("[a-z][a-z0-9-]{0,63}", r.value("sourceId").toString())
        && matches("[a-z][a-z0-9-]{0,63}", r.value("key").toString())
        && versionValid(r.value("version").toString()) && AppCatalog::githubRepository(r.value("repository").toString())
        && (r.value("signer").toString().isEmpty() || matches("[0-9A-F]{40}([0-9A-F]{24})?",r.value("signer").toString()))
        && (r.value("arch") == "aarch64" || r.value("arch") == "x86_64")
        && r.value("abi") == "glibc-2.34-qt-6.8");
    const auto files = r.value("files").toMap();
    owned(files.contains("bin/app") && files.contains("share/icon.png") && files.size() >= 3 && files.size() <= 18);
    owned(readFile(dir + "/launch.desktop", 16384) == launcher(r.value("label").toString()));
    for (const auto &part : {"bin", "licenses", "share"}) directory(dir + '/' + part);
    if (integrity) {
        owned(list(dir) == QStringList({"bin","launch.desktop","licenses","receipt.json","share"}));
        QStringList names;
        for (const auto &part : {"bin", "licenses", "share"})
            for (const auto &file : list(dir + '/' + part)) names << QString::fromLatin1(part) + '/' + file;
        owned(names == files.keys());
    }
    qint64 cumulative = 0;
    for (auto it = files.cbegin(); it != files.cend(); ++it) {
        const auto name = it.key();
        const QString path = dir + '/' + name;
        owned(allowedFile(name) && digestValid(it.value().toString()));
        struct stat st{};
        owned(!::lstat(QFile::encodeName(path), &st) && regular(st) && st.st_size > 0
            && st.st_size <= MaxBytes && (st.st_mode & 07777) == (name == "bin/app" ? 0500 : 0400));
        cumulative += st.st_size;
        owned(cumulative <= MaxBytes);
        if (integrity) owned(sha256(readFile(path, MaxBytes, name == "bin/app")) == it.value());
    }
    return r;
}
QVariantMap Installation::inspect(bool integrity) const
{
    underHome(parent);
    underHome(QFileInfo(desktop).absolutePath());
    if (!exists(root)) {
        if (exists(desktop)) owned(interruptedLink(parent, marker(id, desktop, desktopTarget)));
        return {};
    }
    directory(root);
    owned(readFile(root + "/.native-v1", 512) == marker(id, desktop, desktopTarget));
    directory(root + "/versions");
    const auto link = target(current);
    owned(matches("versions/[0-9a-f]{64}", link));
    return version(root + '/' + link, link.mid(9), integrity);
}
void Installation::ensureSpace(qint64 bytes) const
{
    auto path = parent;
    while (!QFileInfo::exists(path) && path != "/") path = QFileInfo(path).absolutePath();
    const QStorageInfo fs(path);
    require(fs.isValid() && fs.isReady() && !fs.isReadOnly() && fs.bytesAvailable() >= bytes + 8 * 1024 * 1024,
            "NATIVE_SPACE", "Insufficient space in the user application directory.");
}

void Installation::activate(const QVariantMap &entry, const Selection &pkg, const Files &files,
                             const QVariantMap &prior, const AppCatalog::Cancelled &cancelled,
                             const std::function<void()> &recheck) const
{
    ensureSpace(pkg.installed);
    underHome(parent, true);
    const auto applications = QFileInfo(desktop).absolutePath();
    underHome(applications, true);
    QTemporaryDir stage(parent + "/.staging-XXXXXX");
    io(stage.isValid());
    const auto staged = stage.path() + "/app";
    const auto link = "versions/" + pkg.digest;
    const auto candidate = staged + '/' + link;
    directory(staged, true);
    directory(staged + "/versions", true);
    directory(candidate, true);
    for (const auto &part : {"bin", "licenses", "share"}) directory(candidate + '/' + part, true);
    QVariantMap hashes;
    for (auto it = files.cbegin(); it != files.cend(); ++it) {
        checkpoint(cancelled);
        owned(allowedFile(it.key()));
        writeFile(candidate + '/' + it.key(), it.value(), it.key() == "bin/app");
        hashes[it.key()] = sha256(it.value());
    }
    const auto label = entry.value("name").toMap().value("en").toString();
    const QVariantMap receipt{{"format", "native-bundle"}, {"layoutVersion", 1}, {"appId", id},
        {"sha256", pkg.digest}, {"manifestSha256", sha256(pkg.manifest)}, {"revision", pkg.revision},
        {"sourceId", pkg.source}, {"key", entry.value("key")}, {"version", pkg.version},
        {"repository", pkg.repository}, {"signer", pkg.signer}, {"arch", pkg.arch},
        {"abi", "glibc-2.34-qt-6.8"}, {"label", label}, {"files", hashes}};
    writeFile(candidate + "/launch.desktop", launcher(label));
    writeFile(candidate + "/receipt.json", canonical(receipt));
    newLink(link, staged + "/current");
    for (const auto &part : {"bin", "licenses", "share"}) syncDir(candidate + '/' + part);
    for (const auto &path : {candidate, staged + "/versions", staged}) syncDir(path);
    owned(version(candidate, pkg.digest, true) == receipt);
    checkRuntime(candidate + "/bin/app", cancelled);

    // No network or package execution inside this lock. A revoked, expired or
    // changed catalog selection invalidates the confirmation before activation.
    QLockFile lock(AppCatalog::stateDirectory() + "/sources.lock");
    require(lock.tryLock(0), "BUSY", "The application catalog is being updated.");
    recheck();
    owned(inspect(true) == prior);
    checkpoint(cancelled);
    if (prior.isEmpty()) {
        // This distinct launcher stays inert until the single directory rename.
        // Never replace another desktop file, even a dangling symlink.
        const bool pending = exists(desktop);
        QTemporaryDir linkStage(applications + "/.native-XXXXXX");
        io(linkStage.isValid());
        const auto next = linkStage.path() + "/launcher";
        if (!pending) newLink(desktopTarget, next);
        const auto proof = marker(id, pending ? desktop : next, desktopTarget);
        writeFile(staged + "/.native-v1", proof);
        syncDir(staged);
        syncDir(stage.path());
        syncDir(parent);
        if (!pending) move(next, desktop);
        auto rollback = qScopeGuard([&] {
            if (pending) return;
            try {
                if (marker(id, desktop, desktopTarget) == proof) ::unlink(QFile::encodeName(desktop));
            } catch (const Failure &) { /* Never remove a conflicting link. */ }
        });
        syncDir(applications);
        checkpoint(cancelled);
        owned(marker(id, desktop, desktopTarget) == proof);
        move(staged, root);
        try { syncDir(parent); }
        catch (...) { move(root, staged); throw; }
        rollback.dismiss();
    } else {
        const auto destination = versionPath(pkg.digest);
        if (exists(destination)) {
            // An interruption after staging may have left an inactive version.
            // Never replace one, or reuse it without a complete content check.
            owned(version(destination, pkg.digest, true) == receipt);
        } else {
            move(candidate, destination);
            syncDir(root + "/versions");
        }
        checkpoint(cancelled);
        move(staged + "/current", current, true);
        try { syncDir(root); }
        catch (...) { move(staged + "/current", current, true); throw; }
    }
}

void Installation::remove(const QVariantMap &prior, const AppCatalog::Cancelled &cancelled) const
{
    owned(!prior.isEmpty() && inspect(true) == prior);
    owned(list(root) == QStringList({".native-v1","current","versions"}));
    const auto versions = root + "/versions";
    const auto digests = list(versions);
    owned(digests.contains(prior.value("sha256").toString()));
    // Verify *all* owned versions before touching even the launcher. An extra
    // file or another origin in any version is a conflict, not an rm -rf.
    QMap<QString, QStringList> files;
    for (const auto &hash : digests) {
        checkpoint(cancelled);
        const auto receipt = version(versionPath(hash), hash, true);
        for (const auto &key : {"sourceId","repository","signer","key"})
            owned(prior.value(key) == receipt.value(key));
        files[hash] = receipt.value("files").toMap().keys();
    }
    QTemporaryDir tmp(parent + "/.removal-XXXXXX");
    io(tmp.isValid());
    tmp.setAutoRemove(false);
    const auto tomb = tmp.path() + "/app";
    auto cleanup = qScopeGuard([&] { ::rmdir(QFile::encodeName(tmp.path())); });
    checkpoint(cancelled);
    move(root, tomb);
    try {
        owned(readFile(tomb + "/.native-v1", 512) == marker(id, desktop, desktopTarget));
        io(!::unlink(QFile::encodeName(desktop)));
    } catch (...) { move(tomb, root); throw; }
    syncDir(parent);
    syncDir(QFileInfo(desktop).absolutePath());
    auto unlinkFile = [](const QString &p) { io(!::unlink(QFile::encodeName(p))); };
    auto removeDir = [](const QString &p) { io(!::rmdir(QFile::encodeName(p))); };
    unlinkFile(tomb + "/current");
    for (auto it = files.cbegin(); it != files.cend(); ++it) {
        const auto dir = tomb + "/versions/" + it.key();
        for (const auto &name : it.value()) unlinkFile(dir + '/' + name);
        for (const auto &name : {"launch.desktop", "receipt.json"}) unlinkFile(dir + '/' + name);
        for (const auto &name : {"bin", "licenses", "share"}) removeDir(dir + '/' + name);
        removeDir(dir);
    }
    unlinkFile(tomb + "/.native-v1");
    removeDir(tomb + "/versions");
    removeDir(tomb);
}

void Installation::launch(const AppCatalog::Cancelled &cancelled) const
{
    const auto installed = inspect(true);
    owned(!installed.isEmpty());
    require(installed.value("arch") == architecture(), "NATIVE_ARCH", "Installed app is for another processor.");
    const auto program = versionPath(installed.value("sha256").toString()) + "/bin/app";
    validateElf(readFile(program, MaxBytes, true), architecture());
    checkRuntime(program, cancelled);
    checkpoint(cancelled);
    QProcess process;
    process.setProgram(program);
    process.setWorkingDirectory(QDir::homePath());
    process.setStandardOutputFile(QProcess::nullDevice());
    process.setStandardErrorFile(QProcess::nullDevice());
    require(process.startDetached(), "OPEN_FAILED", "Unable to open the native application.");
}
}
