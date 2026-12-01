#include "KdeThemeCatalog.h"

#include <QDir>
#include <QDirIterator>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QProcess>
#include <QRegularExpression>
#include <QSet>
#include <QSettings>
#include <QSslConfiguration>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QUrl>

#include <mutex>

namespace {

constexpr qint64 kMaxArchiveBytes = 64 * 1024 * 1024;

bool matches(const QString& pattern, const QString& text)
{
    return QRegularExpression(pattern).match(text).hasMatch();
}

// A KPackage identifier is normally a reverse-DNS name such as
// org.kde.breezedark.desktop; accept that shape plus bare names.
bool validPackageId(const QString& id)
{
    return matches("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", id);
}

// kpackagetool6 package type for a kind it models. Cursor themes are plain
// directories and never reach kpackagetool (see installFromFile/removeTheme),
// so this is only meaningful for LookAndFeel and IconTheme.
QString kindPackageType(KdeThemeCatalog::ThemeKind kind)
{
    return kind == KdeThemeCatalog::ThemeKind::IconTheme
        ? QStringLiteral("Plasma/IconTheme")
        : QStringLiteral("Plasma/LookAndFeel");
}

// Directory holding installed packages of a kind, per KDE's data layout.
// Cursor themes use XCursor's own user root (~/.icons) rather than the shared
// icons root, so a directory that is both an icon and a cursor theme (e.g.
// Adwaita) can be installed, applied and removed as either kind independently.
QString installRoot(KdeThemeCatalog::ThemeKind kind)
{
    if (kind == KdeThemeCatalog::ThemeKind::CursorTheme)
        return QDir::homePath() + QStringLiteral("/.icons");
    const QString base = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    if (kind == KdeThemeCatalog::ThemeKind::IconTheme)
        return base + QStringLiteral("/icons");
    return base + QStringLiteral("/plasma/look-and-feel");
}

// Rejects archive entry names that could escape the extraction directory:
// absolute paths, `..` components, or backslashes (which tar on Linux treats
// as a literal character but which can confuse Windows-targeting tooling).
bool safeArchiveName(const QString& name)
{
    if (name.isEmpty() || name.startsWith(QLatin1Char('/')) || name.contains(QLatin1Char('\\')))
        return false;
    const QStringList parts = name.split(QLatin1Char('/'), Qt::SkipEmptyParts);
    for (const QString& part : parts) {
        if (part == QStringLiteral(".."))
            return false;
    }
    return true;
}

// Classifies an archive by file name suffix. `None` means this importer does
// not handle it, which callers report distinctly from a hostile archive -- the
// other reason an entry listing can fail.
enum class ArchiveFormat { None, TarGz, Tar, Zip };

ArchiveFormat archiveFormat(const QString& lower)
{
    if (lower.endsWith(QStringLiteral(".zip")))
        return ArchiveFormat::Zip;
    if (lower.endsWith(QStringLiteral(".tar.gz")) || lower.endsWith(QStringLiteral(".tgz")))
        return ArchiveFormat::TarGz;
    if (lower.endsWith(QStringLiteral(".tar")))
        return ArchiveFormat::Tar;
    return ArchiveFormat::None;
}

// Sniffs the leading bytes of an archive so a download saved under an arbitrary
// file name still unpacks: a GitHub release asset is not always named after its
// own format. Returns `None` for a stream this importer cannot identify.
ArchiveFormat sniffArchiveFormat(const QString& archivePath)
{
    QFile file(archivePath);
    if (!file.open(QIODevice::ReadOnly))
        return ArchiveFormat::None;
    const QByteArray head = file.read(4);
    if (head.startsWith(QByteArray::fromHex("1f8b")))
        return ArchiveFormat::TarGz;
    if (head.startsWith(QByteArray::fromHex("504b0304"))) // "PK\3\4"
        return ArchiveFormat::Zip;
    return ArchiveFormat::None;
}

// Lists the entries of an archive without extracting it, for a pre-extraction
// traversal guard. Returns false when the listing itself fails.
bool listArchiveEntries(const QString& archivePath, ArchiveFormat format, QStringList* names)
{
    QProcess process;
    if (format == ArchiveFormat::TarGz) {
        process.setProgram(QStringLiteral("tar"));
        process.setArguments({ QStringLiteral("tzf"), archivePath });
    } else if (format == ArchiveFormat::Tar) {
        process.setProgram(QStringLiteral("tar"));
        process.setArguments({ QStringLiteral("tf"), archivePath });
    } else if (format == ArchiveFormat::Zip) {
        process.setProgram(QStringLiteral("unzip"));
        process.setArguments({ QStringLiteral("-Z1"), archivePath });
    } else {
        return false;
    }
    process.start();
    if (!process.waitForFinished(30000) || process.exitStatus() != QProcess::NormalExit
        || process.exitCode() != 0)
        return false;
    const QStringList lines = QString::fromUtf8(process.readAllStandardOutput())
        .split(QLatin1Char('\n'), Qt::SkipEmptyParts);
    for (const QString& line : lines) {
        const QString name = line.trimmed();
        if (name.endsWith(QLatin1Char('/')))
            continue; // directory entry
        if (!safeArchiveName(name))
            return false;
        names->append(name);
    }
    return true;
}

// Extracts a package archive into `destination`. Supports .tar.gz (via tar)
// and .zip (via unzip). Before extracting, every entry is scanned and any
// absolute or `..`-carrying name is rejected, so a hostile archive cannot
// write outside `destination`.
bool extractArchive(const QString& archivePath, const QString& destination, QString* error)
{
    QDir dest(destination);
    if (!dest.exists() && !dest.mkpath(QStringLiteral("."))) {
        if (error) *error = QStringLiteral("无法创建解压目录");
        return false;
    }
    const QString lower = QFileInfo(archivePath).fileName().toLower();
    ArchiveFormat format = archiveFormat(lower);
    if (format == ArchiveFormat::None)
        format = sniffArchiveFormat(archivePath);
    if (format == ArchiveFormat::None) {
        if (error) *error = QStringLiteral("不支持的归档格式（需要 .tar.gz、.tar 或 .zip）");
        return false;
    }
    QStringList entries;
    if (!listArchiveEntries(archivePath, format, &entries)) {
        if (error) *error = QStringLiteral("归档包含非法路径或无法读取");
        return false;
    }
    QProcess process;
    if (format == ArchiveFormat::TarGz) {
        process.setProgram(QStringLiteral("tar"));
        process.setArguments({ QStringLiteral("xzf"), archivePath,
                              QStringLiteral("-C"), destination });
    } else if (format == ArchiveFormat::Tar) {
        process.setProgram(QStringLiteral("tar"));
        process.setArguments({ QStringLiteral("xf"), archivePath,
                              QStringLiteral("-C"), destination });
    } else {
        process.setProgram(QStringLiteral("unzip"));
        process.setArguments({ QStringLiteral("-o"), archivePath,
                              QStringLiteral("-d"), destination });
    }
    process.start();
    if (!process.waitForFinished(120000)) {
        process.kill();
        if (error) *error = QStringLiteral("解压超时");
        return false;
    }
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0) {
        if (error) *error = QStringLiteral("解压失败: %1")
            .arg(QString::fromUtf8(process.readAllStandardError()).trimmed());
        return false;
    }
    return true;
}

// Locates the package root: the directory (searching up to a few levels) that
// holds a supported package marker. LookAndFeel packages carry a metadata.json
// declaring KPackageStructure Plasma/LookAndFeel; icon themes are plain
// directories carrying an index.theme (kpackagetool6 does not model
// Plasma/IconTheme as a package type, so they are detected and installed by
// directory copy instead). Cursor themes are XCursor directories carrying a
// cursors/ subdirectory; a theme that is both (Adwaita) is treated as a cursor
// theme on import, the more specific kind.
QString findPackageRoot(const QString& searchRoot, QString* structure)
{
    // Breadth-first so a package at the top of the archive wins over anything
    // deeper, and level-by-level so maxDepth means directory levels below the
    // extraction root. Symbolic links are never followed: extraction rejects
    // them anyway, and this keeps a stray link from widening the search.
    const int maxDepth = 4;
    QStringList level{ searchRoot };
    for (int depth = 0; !level.isEmpty() && depth <= maxDepth; ++depth) {
        QStringList next;
        for (const QString& current : level) {
            const QFileInfo metadata(current + QStringLiteral("/metadata.json"));
            if (metadata.isFile()) {
                QFile file(metadata.absoluteFilePath());
                if (file.open(QIODevice::ReadOnly)) {
                    const QJsonObject root = QJsonDocument::fromJson(file.readAll()).object();
                    const QString structureName = root.value(QStringLiteral("KPackageStructure")).toString();
                    if (structureName == QStringLiteral("Plasma/LookAndFeel")) {
                        if (structure) *structure = structureName;
                        return current;
                    }
                }
            }
            // Cursor themes are XCursor directories: a cursors/ subdirectory is
            // the distinguishing marker (breeze_cursors has no index.theme).
            if (QFileInfo(current + QStringLiteral("/cursors")).isDir()) {
                if (structure) *structure = QStringLiteral("Plasma/CursorTheme");
                return current;
            }
            // Icon themes carry an index.theme whose [Icon Theme] section names them.
            if (QFileInfo::exists(current + QStringLiteral("/index.theme"))) {
                if (structure) *structure = QStringLiteral("Plasma/IconTheme");
                return current;
            }
            const QDir dir(current);
            const QFileInfoList children = dir.entryInfoList(
                QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
            for (const QFileInfo& child : children)
                next.append(child.absoluteFilePath());
        }
        level = next;
    }
    return {};
}

// Rejects any symbolic link in the extracted tree. The name pre-check in
// listArchiveEntries cannot see a link's target, and the installers walk the
// tree (findPackageRoot, copyDirectory): a link to `/` would let an archive
// pull arbitrary files into the icon root, or loop the copy forever. Archives
// that need links are not theme packages.
bool containsSymlink(const QString& root, QString* offending)
{
    QDirIterator it(root, QDir::AllEntries | QDir::Hidden | QDir::System,
                    QDirIterator::Subdirectories);
    while (it.hasNext()) {
        it.next();
        if (it.fileInfo().isSymLink()) {
            if (offending) *offending = it.filePath();
            return true;
        }
    }
    return false;
}

// Reads a KPlugin metadata field (name and id) from a package's metadata.json.
QString metadataField(const QString& packageRoot, const QString& field)
{
    QFile file(packageRoot + QStringLiteral("/metadata.json"));
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const QJsonObject root = QJsonDocument::fromJson(file.readAll()).object();
    const QJsonObject plugin = root.value(QStringLiteral("KPlugin")).toObject();
    return plugin.value(field).toString();
}

// Reads the [Icon Theme] Name key from an icon-theme index.theme.
QString iconThemeName(const QString& packageRoot)
{
    QFile file(packageRoot + QStringLiteral("/index.theme"));
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const QString contents = QString::fromUtf8(file.readAll());
    const QRegularExpression re(QStringLiteral("(?m)^Name=(.+)$"));
    const auto match = re.match(contents);
    return match.hasMatch() ? match.captured(1).trimmed() : QString{};
}

// Recursively copies `source` into `target`, returning false on any failure.
// Used for icon themes, which are installed as plain directories rather than
// through kpackagetool6.
bool copyDirectory(const QString& source, const QString& target, QString* error)
{
    QDir src(source);
    QDir dst(target);
    if (!dst.mkpath(QStringLiteral("."))) {
        if (error) *error = QStringLiteral("无法创建安装目录");
        return false;
    }
    const QFileInfoList entries = src.entryInfoList(QDir::AllEntries | QDir::NoDotAndDotDot
                                                    | QDir::Hidden);
    for (const QFileInfo& entry : entries) {
        const QString from = entry.absoluteFilePath();
        const QString to = target + QLatin1Char('/') + entry.fileName();
        if (entry.isDir()) {
            if (!copyDirectory(from, to, error))
                return false;
        } else {
            if (!QFile::copy(from, to)) {
                if (error) *error = QStringLiteral("复制文件失败: %1").arg(entry.fileName());
                return false;
            }
        }
    }
    return true;
}

QString packagePreview(const QString& packageRoot)
{
    const QStringList candidates{
        packageRoot + QStringLiteral("/contents/previews/preview.png"),
        packageRoot + QStringLiteral("/contents/previews/preview.jpg"),
        packageRoot + QStringLiteral("/contents/previews/fullscreenpreview.jpg"),
    };
    for (const QString& candidate : candidates) {
        if (QFileInfo::exists(candidate))
            return QUrl::fromLocalFile(candidate).toString();
    }
    return {};
}

// Downloads a remote asset into `destinationPath`. Mirrors AppCatalog's
// bounded fetch with manual redirect handling and a size cap.
bool downloadFile(const QUrl& url, const QString& destinationPath, QString* error)
{
    if (!KdeThemeCatalog::trustedUrl(url)) {
        if (error) *error = QStringLiteral("不受信任的下载地址");
        return false;
    }
#ifndef QT_NO_SSL
    static std::once_flag sslInitialized;
    std::call_once(sslInitialized, [] { (void)QSslConfiguration::defaultConfiguration(); });
#endif
    QNetworkAccessManager manager;
    QUrl current = url;
    for (int redirect = 0; redirect <= 5; ++redirect) {
        QNetworkRequest request(current);
        request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                             QNetworkRequest::ManualRedirectPolicy);
        request.setRawHeader("User-Agent", "NextKde-CustomTheme/1");
        request.setTransferTimeout(60000);
        QNetworkReply* reply = manager.get(request);
        QEventLoop loop;
        QTimer timeout;
        timeout.setSingleShot(true);
        timeout.start(60000);
        QByteArray bytes;
        QObject::connect(&timeout, &QTimer::timeout, reply, &QNetworkReply::abort);
        QObject::connect(reply, &QNetworkReply::readyRead, reply, [&] {
            bytes += reply->readAll();
            if (bytes.size() > kMaxArchiveBytes)
                reply->abort();
        });
        QObject::connect(reply, &QNetworkReply::finished, &loop, &QEventLoop::quit);
        loop.exec();
        bytes += reply->readAll();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QUrl target = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
        const auto failure = reply->error();
        delete reply;
        if (bytes.size() > kMaxArchiveBytes) {
            if (error) *error = QStringLiteral("下载内容过大");
            return false;
        }
        if (status >= 300 && status < 400 && !target.isEmpty()) {
            current = current.resolved(target);
            continue;
        }
        if (failure != QNetworkReply::NoError || status != 200) {
            if (error) *error = status == 403 || status == 429
                ? QStringLiteral("GitHub 访问受限或触发限流")
                : QStringLiteral("下载失败");
            return false;
        }
        QFile file(destinationPath);
        if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size()) {
            if (error) *error = QStringLiteral("无法写入下载文件");
            return false;
        }
        return true;
    }
    if (error) *error = QStringLiteral("重定向次数过多");
    return false;
}

// Runs a package-manager command, returning its exit code. `-1` means the
// program could not be started.
int runTool(const QString& program, const QStringList& arguments)
{
    QProcess process;
    process.setProgram(program);
    process.setArguments(arguments);
    process.start();
    if (!process.waitForFinished(120000))
        return -1;
    return process.exitStatus() == QProcess::NormalExit ? process.exitCode() : -1;
}

QString runToolOutput(const QString& program, const QStringList& arguments)
{
    QProcess process;
    process.setProgram(program);
    process.setArguments(arguments);
    process.start();
    if (!process.waitForFinished(120000))
        return {};
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0)
        return {};
    return QString::fromUtf8(process.readAllStandardOutput()).trimmed();
}

// The window decoration KOS was using before a global-theme apply. A
// look-and-feel package's defaults rewrite kwinrc's [org.kde.kdecoration2]
// (e.g. Breeze sets library=org.kde.breeze), which would strip KOS's own
// window controls. applyTheme remembers the state and restores it.
struct DecorationState {
    QString library = QStringLiteral("org.kde.breeze"); // KWin default
    QString theme;
};

DecorationState readDecorationState()
{
    DecorationState state;
    const QString kread = QStandardPaths::findExecutable(QStringLiteral("kreadconfig6"));
    if (kread.isEmpty())
        return state;
    const QString library = runToolOutput(kread, {
        QStringLiteral("--file"), QStringLiteral("kwinrc"),
        QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
        QStringLiteral("--key"), QStringLiteral("library") });
    if (!library.isEmpty())
        state.library = library;
    const QString theme = runToolOutput(kread, {
        QStringLiteral("--file"), QStringLiteral("kwinrc"),
        QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
        QStringLiteral("--key"), QStringLiteral("theme") });
    if (!theme.isEmpty())
        state.theme = theme;
    return state;
}

bool restoreDecorationState(const DecorationState& state)
{
    const QString kwrite = QStandardPaths::findExecutable(QStringLiteral("kwriteconfig6"));
    if (kwrite.isEmpty())
        return false;
    if (runTool(kwrite, { QStringLiteral("--file"), QStringLiteral("kwinrc"),
                          QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
                          QStringLiteral("--key"), QStringLiteral("library"),
                          state.library }) != 0)
        return false;
    // A theme key the user never set must not reappear after the restore.
    if (state.theme.isEmpty())
        runTool(kwrite, { QStringLiteral("--file"), QStringLiteral("kwinrc"),
                          QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
                          QStringLiteral("--key"), QStringLiteral("theme"),
                          QStringLiteral("--delete") });
    else
        runTool(kwrite, { QStringLiteral("--file"), QStringLiteral("kwinrc"),
                          QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
                          QStringLiteral("--key"), QStringLiteral("theme"),
                          state.theme });
    return true;
}

// Reads the window-decoration defaults a look-and-feel package declares in its
// contents/defaults file (KDE's "[file][group]" section format). Returns empty
// strings when the theme does not specify a decoration.
void readThemeDecorationDefaults(const QString& packageRoot, QString* library,
                                 QString* theme)
{
    library->clear();
    theme->clear();
    QFile file(packageRoot + QStringLiteral("/contents/defaults"));
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return;
    bool inSection = false;
    while (!file.atEnd()) {
        const QString line = QString::fromUtf8(file.readLine()).trimmed();
        if (line.startsWith(QLatin1Char('['))) {
            inSection = (line == QLatin1String("[kwinrc][org.kde.kdecoration2]"));
            continue;
        }
        if (!inSection || line.isEmpty() || line.startsWith(QLatin1Char('#')))
            continue;
        const int eq = line.indexOf(QLatin1Char('='));
        if (eq <= 0)
            continue;
        const QString key = line.left(eq).trimmed();
        const QString value = line.mid(eq + 1).trimmed();
        if (key == QLatin1String("library"))
            *library = value;
        else if (key == QLatin1String("theme"))
            *theme = value;
    }
}

// Locates an installed look-and-feel package root across the user and system
// data roots, or returns an empty path when the id is not installed.
QString findLookAndFeelRoot(const QString& id)
{
    const QStringList roots = QStandardPaths::standardLocations(
        QStandardPaths::GenericDataLocation);
    for (const QString& root : roots) {
        const QString candidate =
            root + QStringLiteral("/plasma/look-and-feel/") + id;
        if (QFileInfo::exists(candidate + QStringLiteral("/metadata.json")))
            return candidate;
    }
    return {};
}

} // namespace

namespace KdeThemeCatalog {

bool trustedUrl(const QUrl& url)
{
    if (!url.isValid() || url.scheme() != QStringLiteral("https")
        || !url.userInfo().isEmpty() || url.port(443) != 443
        || url.hasFragment() || url.path().contains(QStringLiteral(".."))
        || url.path().contains(QLatin1Char('\\')))
        return false;
    if (url.host() == QStringLiteral("github.com"))
        return !url.hasQuery()
            && url.path().contains(QStringLiteral("/releases/download/"));
    // Redirect targets from the GitHub asset CDN.
    return url.host() == QStringLiteral("release-assets.githubusercontent.com")
        || url.host() == QStringLiteral("objects.githubusercontent.com");
}

Theme installFromFile(const QString& archivePath, QString* error)
{
    if (!QFileInfo::exists(archivePath)) {
        if (error) *error = QStringLiteral("文件不存在");
        return {};
    }
    QTemporaryDir temp;
    if (!temp.isValid()) {
        if (error) *error = QStringLiteral("无法创建临时目录");
        return {};
    }
    if (!extractArchive(archivePath, temp.path(), error))
        return {};
    // Checked after extraction as well: member names passed the traversal
    // guard, but only the extracted tree can reveal a link target.
    QString linkPath;
    if (containsSymlink(temp.path(), &linkPath)) {
        if (error) *error = QStringLiteral("归档包含符号链接，已拒绝安装: %1")
            .arg(QDir(temp.path()).relativeFilePath(linkPath));
        return {};
    }
    QString structure;
    const QString packageRoot = findPackageRoot(temp.path(), &structure);
    if (packageRoot.isEmpty()) {
        if (error) *error = QStringLiteral("归档不是有效的 KDE 主题包");
        return {};
    }
    // Icon and cursor themes are plain directories: install by copying into
    // ~/.local/share/icons/<id>/ or ~/.icons/<id>/ respectively. LookAndFeel
    // packages go through kpackagetool6 into
    // ~/.local/share/plasma/look-and-feel/.
    const bool plainDir = structure == QStringLiteral("Plasma/IconTheme")
        || structure == QStringLiteral("Plasma/CursorTheme");
    const ThemeKind kind = structure == QStringLiteral("Plasma/IconTheme")
        ? ThemeKind::IconTheme
        : structure == QStringLiteral("Plasma/CursorTheme")
            ? ThemeKind::CursorTheme : ThemeKind::LookAndFeel;
    QString id;
    QString name;
    if (plainDir) {
        // The id is the directory name; prefer an explicit index.theme name.
        // The id must also satisfy applyTheme's package-id rule, so an
        // un-applicable set (odd directory name) is rejected up front
        // instead of installing but never becoming usable.
        id = QFileInfo(packageRoot).fileName();
        if (!validPackageId(id)) {
            if (error) *error = QStringLiteral("主题目录名无效");
            return {};
        }
        name = iconThemeName(packageRoot);
        const QString target = installRoot(kind) + QLatin1Char('/') + id;
        QString copyError;
        if (!copyDirectory(packageRoot, target, &copyError)) {
            if (error) *error = copyError;
            return {};
        }
    } else {
        id = metadataField(packageRoot, QStringLiteral("Id"));
        if (id.isEmpty() || !validPackageId(id)) {
            if (error) *error = QStringLiteral("主题缺少有效的插件 ID");
            return {};
        }
        name = metadataField(packageRoot, QStringLiteral("Name"));
        const QString kpackage = QStandardPaths::findExecutable(QStringLiteral("kpackagetool6"));
        if (kpackage.isEmpty()) {
            if (error) *error = QStringLiteral("kpackagetool6 不可用");
            return {};
        }
        // Install into the user's KDE data dir (no root). `-u` upgrades an
        // existing package of the same id instead of failing.
        int code = runTool(kpackage, { QStringLiteral("-t"), kindPackageType(kind),
                                       QStringLiteral("-i"), packageRoot });
        if (code != 0) {
            code = runTool(kpackage, { QStringLiteral("-t"), kindPackageType(kind),
                                       QStringLiteral("-u"), packageRoot });
            if (code != 0) {
                if (error) *error = QStringLiteral("主题安装失败");
                return {};
            }
        }
    }
    Theme theme;
    theme.kind = kind;
    theme.id = id;
    theme.name = name.isEmpty() ? id : name;
    // The archive's own preview lives in a temporary directory that disappears
    // when this returns, so the result points at the installed package.
    const QString installedRoot = plainDir
        ? installRoot(kind) + QLatin1Char('/') + id
        : findLookAndFeelRoot(id);
    theme.preview = packagePreview(installedRoot);
    theme.installed = true;
    return theme;
}

Theme installFromUrl(const QUrl& assetUrl, QString* error)
{
    QTemporaryDir temp;
    if (!temp.isValid()) {
        if (error) *error = QStringLiteral("无法创建临时目录");
        return {};
    }
    // The importer decides how to unpack from the file name suffix, so keep the
    // release asset's own name (and therefore its .tar.gz / .zip suffix) instead
    // of storing the download under an extension-less path.
    const QString assetName = QFileInfo(assetUrl.fileName()).fileName();
    const QString archivePath = temp.path() + QStringLiteral("/")
        + (assetName.isEmpty() ? QStringLiteral("theme.tar.gz") : assetName);
    if (!downloadFile(assetUrl, archivePath, error))
        return {};
    return installFromFile(archivePath, error);
}

QVariantList installedThemes()
{
    // The grid marks the currently applied theme. All kinds are persisted in
    // kdeglobals: look-and-feel under [KDE], icons under [Icons].
    QSettings kdeglobals(QStandardPaths::writableLocation(
        QStandardPaths::GenericConfigLocation) + QStringLiteral("/kdeglobals"),
        QSettings::IniFormat);
    const QString currentLookAndFeel = kdeglobals.value(
        QStringLiteral("KDE/LookAndFeelPackage")).toString();
    const QString currentIcon = kdeglobals.value(
        QStringLiteral("Icons/Theme")).toString();
    const QString currentCursor = kdeglobals.value(
        QStringLiteral("Icons/cursorTheme")).toString();

    // Enumerate every KDE data root (user first, then the system paths) so a
    // fresh install still shows the stock Breeze/Fedora themes and icon sets.
    // A user copy of a system theme id shadows the system one.
    const QStringList dataRoots = QStandardPaths::standardLocations(
        QStandardPaths::GenericDataLocation);
    // Only the writable root holds themes this user may remove; /usr/share
    // copies are system packages and must not be offered for deletion.
    const QString userDataRoot = QStandardPaths::writableLocation(
        QStandardPaths::GenericDataLocation);
    QSet<QString> seen;
    QVariantList themes;
    const auto append = [&](ThemeKind kind, const QString& id, const QString& name,
                            const QString& preview, bool removable) {
        // Keyed by kind+id: a global theme, an icon theme and a cursor theme
        // may share an id, and they are separate entries in the grid.
        QString keyPrefix;
        if (kind == ThemeKind::IconTheme)
            keyPrefix = QStringLiteral("icon:");
        else if (kind == ThemeKind::CursorTheme)
            keyPrefix = QStringLiteral("cursor:");
        else
            keyPrefix = QStringLiteral("lookandfeel:");
        const QString key = keyPrefix + id;
        if (seen.contains(key))
            return; // user copy already listed; keep the user's preview
        seen.insert(key);
        Theme theme;
        theme.kind = kind;
        theme.id = id;
        theme.name = name.isEmpty() ? id : name;
        theme.preview = preview;
        theme.installed = true;
        QVariantMap map;
        QString kindName;
        if (kind == ThemeKind::IconTheme)
            kindName = QStringLiteral("icon");
        else if (kind == ThemeKind::CursorTheme)
            kindName = QStringLiteral("cursor");
        else
            kindName = QStringLiteral("lookandfeel");
        map.insert(QStringLiteral("kind"), kindName);
        map.insert(QStringLiteral("id"), theme.id);
        map.insert(QStringLiteral("name"), theme.name);
        map.insert(QStringLiteral("preview"), theme.preview);
        // True only for the currently applied theme of that kind.
        bool current;
        if (kind == ThemeKind::IconTheme)
            current = id == currentIcon;
        else if (kind == ThemeKind::CursorTheme)
            current = id == currentCursor;
        else
            current = id == currentLookAndFeel;
        // False for system packages and for the theme currently in use: the
        // grid only offers removal for a deletable, non-active package.
        map.insert(QStringLiteral("removable"), removable && !current);
        map.insert(QStringLiteral("current"), current);
        themes.append(map);
    };

    // XCursor's user root (~/.icons) sits outside GenericDataLocation and must
    // be scanned before the data roots, so a user-installed cursor theme of the
    // same id as a system one (e.g. Adwaita) shadows it and stays removable.
    // Themes here are user-installed (the daemon installs cursors here).
    const QString userCursorRoot = QDir::homePath() + QStringLiteral("/.icons");
    if (userCursorRoot != userDataRoot + QStringLiteral("/icons")) {
        const QDir cursorDir(userCursorRoot);
        const QFileInfoList cursorDirs = cursorDir.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
        for (const QFileInfo& dir : cursorDirs) {
            const QString id = dir.fileName();
            if (!QFileInfo(dir.filePath() + QStringLiteral("/cursors")).isDir())
                continue;
            append(ThemeKind::CursorTheme, id, iconThemeName(dir.absoluteFilePath()), {}, true);
        }
    }

    for (const QString& dataRoot : dataRoots) {
        const bool userRoot = dataRoot == userDataRoot;
        const QString lookAndFeelRoot = dataRoot + QStringLiteral("/plasma/look-and-feel");
        const QString iconsRoot = dataRoot + QStringLiteral("/icons");

        // LookAndFeel packages: enumerate the package directories directly.
        // kpackagetool6 -l lists only the user's data dir by default; system
        // themes live under /usr/share/plasma/look-and-feel.
        const QDir lookAndFeelDir(lookAndFeelRoot);
        const QFileInfoList lookAndFeelDirs = lookAndFeelDir.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
        for (const QFileInfo& dir : lookAndFeelDirs) {
            const QString id = dir.fileName();
            const QString root = dir.absoluteFilePath();
            // A real LookAndFeel package carries metadata.json declaring the
            // structure; skip stray dirs that merely live in the path.
            if (!QFileInfo::exists(root + QStringLiteral("/metadata.json")))
                continue;
            if (!validPackageId(id))
                continue;
            // The package's own Name beats the bare id; id remains the key.
            const QString ownName = metadataField(root, QStringLiteral("Name"));
            append(ThemeKind::LookAndFeel, id,
                   ownName.isEmpty() ? id : ownName, packagePreview(root), userRoot);
        }

        // Icon themes are plain directories carrying an index.theme; hicolor is
        // the fallback set, not a selectable theme. A cursor theme is an XCursor
        // directory carrying a cursors/ subdirectory; some themes (Adwaita) are
        // both, so the same directory is listed under each kind.
        const QDir iconsDir(iconsRoot);
        const QFileInfoList iconDirs = iconsDir.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
        for (const QFileInfo& dir : iconDirs) {
            const QString id = dir.fileName();
            const QString root = dir.absoluteFilePath();
            if (QFileInfo(root + QStringLiteral("/cursors")).isDir())
                append(ThemeKind::CursorTheme, id, iconThemeName(root), {}, userRoot);
            if (id == QStringLiteral("hicolor")
                || !QFileInfo::exists(root + QStringLiteral("/index.theme")))
                continue;
            append(ThemeKind::IconTheme, id, iconThemeName(root), {}, userRoot);
        }
    }
    return themes;
}

bool applyTheme(ThemeKind kind, const QString& id, QString* error,
                bool preserveBuiltinEffects)
{
    if (id.isEmpty() || !validPackageId(id)) {
        if (error) *error = QStringLiteral("无效的主题 ID");
        return false;
    }
    if (kind == ThemeKind::IconTheme || kind == ThemeKind::CursorTheme) {
        // plasma-apply-icontheme is not always installed and there is no
        // cursor-theme apply tool; rewrite kdeglobals directly and let KDE
        // pick it up. The Icons group carries both keys: Theme for icons,
        // cursorTheme for cursors.
        const QString kwriteconfig = QStandardPaths::findExecutable(
            QStringLiteral("kwriteconfig6"));
        if (kwriteconfig.isEmpty()) {
            if (error) *error = QStringLiteral("kwriteconfig6 不可用");
            return false;
        }
        const QString key = kind == ThemeKind::CursorTheme
            ? QStringLiteral("cursorTheme") : QStringLiteral("Theme");
        const int code = runTool(kwriteconfig, {
            QStringLiteral("--file"), QStringLiteral("kdeglobals"),
            QStringLiteral("--group"), QStringLiteral("Icons"),
            QStringLiteral("--key"), key, id });
        if (code != 0) {
            if (error) *error = kind == ThemeKind::CursorTheme
                ? QStringLiteral("无法应用光标主题")
                : QStringLiteral("无法应用图标主题");
            return false;
        }
        return true;
    }
    const QString lookandfeel = QStandardPaths::findExecutable(
        QStringLiteral("lookandfeeltool"));
    if (lookandfeel.isEmpty()) {
        if (error) *error = QStringLiteral("lookandfeeltool 不可用");
        return false;
    }
    // Applying a global theme rewrites kwinrc from the package's defaults.
    // Verified: lookandfeeltool applies only [org.kde.kdecoration2] from a
    // theme's defaults (never [Plugins] or [Effect-*]), so the window
    // decoration is the sole KOS-identity setting at risk. When the user keeps
    // KOS's built-in effects (the default) restore it so the KOS window
    // controls survive the switch; when they opt out, the theme's own window
    // buttons apply. KOS's glass/blur/animation configs and the Quickshell
    // wallpaper/appearance live outside the set a theme's defaults can write,
    // so they need no restore either way.
    const DecorationState decoration = readDecorationState();
    const int code = runTool(lookandfeel, { QStringLiteral("--apply"), id });
    if (preserveBuiltinEffects)
        restoreDecorationState(decoration);
    if (code != 0) {
        if (error) *error = QStringLiteral("无法应用全局主题");
        return false;
    }
    return true;
}

bool reapplyDecorationForCurrentTheme(bool preserveBuiltinEffects, QString* error)
{
    // The toggle only affects the window decoration; re-state it for whatever
    // global theme is currently applied, without re-running lookandfeeltool
    // (which would also reset any separately chosen icon/color overrides).
    QSettings kdeglobals(QStandardPaths::writableLocation(
        QStandardPaths::GenericConfigLocation) + QStringLiteral("/kdeglobals"),
        QSettings::IniFormat);
    const QString id = kdeglobals.value(
        QStringLiteral("KDE/LookAndFeelPackage")).toString();
    if (id.isEmpty() || !validPackageId(id))
        return true; // no global theme applied; nothing to re-state

    const QString kwrite = QStandardPaths::findExecutable(QStringLiteral("kwriteconfig6"));
    if (kwrite.isEmpty()) {
        if (error) *error = QStringLiteral("kwriteconfig6 不可用");
        return false;
    }
    const auto decorationWrite = [&kwrite](const QString& key, const QString& value) {
        return runTool(kwrite, { QStringLiteral("--file"), QStringLiteral("kwinrc"),
                                 QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
                                 QStringLiteral("--key"), key, value }) == 0;
    };
    const auto decorationDelete = [&kwrite](const QString& key) {
        return runTool(kwrite, { QStringLiteral("--file"), QStringLiteral("kwinrc"),
                                 QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
                                 QStringLiteral("--key"), key,
                                 QStringLiteral("--delete") }) == 0;
    };

    if (preserveBuiltinEffects) {
        // Re-assert KOS's own window controls.
        if (!decorationWrite(QStringLiteral("library"), QStringLiteral("kos_decoration"))) {
            if (error) *error = QStringLiteral("无法保留内置效果");
            return false;
        }
        decorationDelete(QStringLiteral("theme"));
        return true;
    }

    // Let the applied theme's own decoration win: read it from the package's
    // defaults and write it back (fall back to KWin's default if unset).
    const QString root = findLookAndFeelRoot(id);
    QString library;
    QString theme;
    readThemeDecorationDefaults(root, &library, &theme);
    if (library.isEmpty())
        library = QStringLiteral("org.kde.breeze");
    if (!decorationWrite(QStringLiteral("library"), library)) {
        if (error) *error = QStringLiteral("无法应用主题装饰");
        return false;
    }
    if (theme.isEmpty())
        decorationDelete(QStringLiteral("theme"));
    else if (!decorationWrite(QStringLiteral("theme"), theme)) {
        if (error) *error = QStringLiteral("无法应用主题装饰");
        return false;
    }
    return true;
}

bool removeTheme(ThemeKind kind, const QString& id, QString* error)
{
    if (id.isEmpty() || !validPackageId(id)) {
        if (error) *error = QStringLiteral("无效的主题 ID");
        return false;
    }
    if (kind == ThemeKind::IconTheme || kind == ThemeKind::CursorTheme) {
        // Both are plain directories; installRoot already picks the right root
        // (~/.local/share/icons for icons, ~/.icons for cursors).
        QDir dir(installRoot(kind) + QLatin1Char('/') + id);
        if (!dir.exists()) {
            if (error) *error = QStringLiteral("主题不存在");
            return false;
        }
        if (!dir.removeRecursively()) {
            if (error) *error = QStringLiteral("无法移除主题");
            return false;
        }
        return true;
    }
    const QString kpackage = QStandardPaths::findExecutable(QStringLiteral("kpackagetool6"));
    if (kpackage.isEmpty()) {
        if (error) *error = QStringLiteral("kpackagetool6 不可用");
        return false;
    }
    const int code = runTool(kpackage, { QStringLiteral("-t"), kindPackageType(kind),
                                         QStringLiteral("-r"), id });
    if (code != 0) {
        if (error) *error = QStringLiteral("无法移除主题");
        return false;
    }
    return true;
}

} // namespace KdeThemeCatalog
