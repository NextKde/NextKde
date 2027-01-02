#include "KdeThemeCatalog.h"

#include <KConfig>
#include <KConfigGroup>
#include <QDir>
#include <QDirIterator>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPainter>
#include <QProcess>
#include <QRegularExpression>
#include <QSet>
#include <QSslConfiguration>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <cstring>
#include <fcntl.h>
#include <list>
#include <mutex>
#include <stdio.h>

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

// Whether a Plasma session is running: its runtime directory is created when
// the session starts. Session-notifying tools (plasma-apply-cursortheme) fail
// or block without one, so callers gate on this; headless test runs install
// themes too and must not depend on a session.
bool hasPlasmaSession()
{
    const QString runtime = QStandardPaths::writableLocation(
        QStandardPaths::RuntimeLocation);
    return !runtime.isEmpty()
        && QFileInfo(runtime + QStringLiteral("/plasma-workspace")).isDir();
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

// Reads the [Icon Theme] Directories= list from an icon-theme index.theme,
// dropping cursor-only entries. KDE keeps cursor themes in the same icons/
// root: they ship an index.theme and a cursors/ directory, but no icon
// directories.
QStringList iconThemeDirectories(const QString& packageRoot)
{
    QFile file(packageRoot + QStringLiteral("/index.theme"));
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const QString contents = QString::fromUtf8(file.readAll());
    const QRegularExpression re(QStringLiteral("(?m)^Directories=(.*)$"));
    const auto match = re.match(contents);
    if (!match.hasMatch())
        return {};
    QStringList directories;
    const QStringList parts =
        match.captured(1).split(QLatin1Char(','), Qt::SkipEmptyParts);
    for (const QString& part : parts) {
        const QString dir = part.trimmed();
        if (dir.isEmpty() || dir == QStringLiteral("cursors")
            || dir == QStringLiteral("cursors_scalable")
            || dir.startsWith(QStringLiteral("cursors/")))
            continue;
        directories.append(dir);
    }
    return directories;
}

// A cursor theme (Breeze_Light, KDE_Classic, ...) declares no icon
// directories; offering it as an icon theme would mix the two KDE settings,
// and applying it would leave KDE without an icon set.
bool isIconTheme(const QString& packageRoot)
{
    return !iconThemeDirectories(packageRoot).isEmpty();
}

// Picks up to four icons the theme actually ships, for the grid tile. Icon
// themes carry no contents/previews/preview.png (that is a KPackage
// LookAndFeel convention), so an actual icon row doubles as the preview.
QStringList iconPreviewFiles(const QString& packageRoot,
                             const QStringList& directories)
{
    // Icon themes name their directories in several conventions:
    // scalable/apps, 16x16/apps, apps/22, 16/apps, base/16x16/apps. Rank the
    // leaf category first (app icons preview a theme best), then prefer the
    // scalable variant and the largest raster size.
    const auto sizeOf = [](const QString& dir) {
        static const QRegularExpression re(
            QStringLiteral("(?:^|/)(\\d+)(?:x\\d+)?(?:/|$)"));
        const auto match = re.match(dir);
        return match.hasMatch() ? match.captured(1).toInt() : 0;
    };
    const auto rank = [](const QString& dir) {
        const QString leaf = dir.section(QLatin1Char('/'), -1);
        if (leaf == QStringLiteral("apps"))
            return 0;
        if (leaf == QStringLiteral("applications"))
            return 1;
        if (leaf == QStringLiteral("places"))
            return 2;
        return 3;
    };
    QStringList sorted = directories;
    std::stable_sort(sorted.begin(), sorted.end(),
        [&](const QString& a, const QString& b) {
            const int ra = rank(a);
            const int rb = rank(b);
            if (ra != rb)
                return ra < rb;
            const bool scalableA = a.contains(QStringLiteral("scalable"));
            const bool scalableB = b.contains(QStringLiteral("scalable"));
            if (scalableA != scalableB)
                return scalableA;
            if (sizeOf(a) != sizeOf(b))
                return sizeOf(a) > sizeOf(b);
            return a < b;
        });
    QStringList files;
    QSet<QString> picked;
    const auto appendIfFile = [&](const QDir& dir, const QString& base) {
        for (const QString& extension :
             { QStringLiteral("png"), QStringLiteral("svg") }) {
            const QFileInfo candidate(dir.filePath(base + QLatin1Char('.')
                                                  + extension));
            // Symlinks are followed on purpose: icon themes alias names that
            // way, and this list is only displayed, never copied.
            if (!candidate.isFile() || !candidate.isReadable())
                continue;
            files.append(QUrl::fromLocalFile(candidate.absoluteFilePath()).toString());
            picked.insert(base);
            return true;
        }
        return false;
    };
    // The first four files alphabetically are an arbitrary mix of game and
    // action icons, which reads as noise rather than as the theme's style.
    // Prefer a small representative set across categories instead.
    const QStringList representative = {
        QStringLiteral("folder"),
        QStringLiteral("system-settings"),
        QStringLiteral("internet-web-browser"),
        QStringLiteral("utilities-terminal"),
        QStringLiteral("text-editor"),
        QStringLiteral("user-home"),
    };
    for (const QString& base : representative) {
        if (files.size() >= 4)
            break;
        for (const QString& dir : sorted) {
            if (files.size() >= 4)
                break;
            if (appendIfFile(QDir(packageRoot + QLatin1Char('/') + dir), base))
                break;
        }
    }
    // Themes that lack those names get whatever they ship, skipping symbolic
    // variants (monochrome silhouettes) and the same stem repeated at several
    // sizes.
    for (const QString& dir : sorted) {
        if (files.size() >= 4)
            break;
        const QDir iconDir(packageRoot + QLatin1Char('/') + dir);
        if (!iconDir.exists())
            continue;
        const QFileInfoList entries = iconDir.entryInfoList(
            { QStringLiteral("*.png"), QStringLiteral("*.svg") },
            QDir::Files | QDir::NoSymLinks, QDir::Name);
        for (const QFileInfo& entry : entries) {
            if (files.size() >= 4)
                break;
            const QString base = entry.completeBaseName();
            if (picked.contains(base)
                || base.contains(QStringLiteral("symbolic")))
                continue;
            files.append(QUrl::fromLocalFile(entry.absoluteFilePath()).toString());
            picked.insert(base);
        }
    }
    return files;
}

// Xcursor files hold one or more raster images in native byte order; QML
// cannot load them. Decode the largest nominal size into a premultiplied ARGB
// image, which is how Xcursor stores its pixels (colour never exceeds alpha).
QImage decodeXcursorImage(const QByteArray& data)
{
    if (data.size() < 16 || !data.startsWith(QByteArrayLiteral("Xcur")))
        return {};
    const auto read32 = [&data](int offset) {
        return qFromLittleEndian<quint32>(
            reinterpret_cast<const uchar*>(data.constData()) + offset);
    };
    const quint32 tocCount = read32(12);
    if (tocCount == 0 || tocCount > 1024)
        return {};
    quint32 bestPosition = 0;
    quint32 bestSize = 0;
    for (quint32 i = 0; i < tocCount; ++i) {
        const int toc = 16 + int(i) * 12;
        if (toc + 12 > data.size())
            return {};
        const quint32 type = read32(toc);
        const quint32 subtype = read32(toc + 4); // nominal size in pixels
        const quint32 position = read32(toc + 8);
        // 0xfffd0002 is XCURSOR_IMAGE_TYPE; comment chunks are ignored.
        if (type != 0xfffd0002u || subtype > 96)
            continue;
        if (position + 36 > quint32(data.size()))
            continue;
        if (bestPosition == 0 || subtype > bestSize) {
            bestPosition = position;
            bestSize = subtype;
        }
    }
    if (bestPosition == 0)
        return {};
    // Chunk layout: 16-byte chunk header, then width/height/xhot/yhot/delay,
    // then width*height little-endian ARGB pixels.
    const quint32 width = read32(int(bestPosition) + 16);
    const quint32 height = read32(int(bestPosition) + 20);
    if (width == 0 || height == 0 || width > 512 || height > 512)
        return {};
    const qint64 pixelBytes = qint64(width) * qint64(height) * 4;
    if (qint64(bestPosition) + 36 + pixelBytes > data.size())
        return {};
    QImage image(int(width), int(height), QImage::Format_ARGB32_Premultiplied);
    if (image.isNull())
        return {};
    std::memcpy(image.bits(), data.constData() + bestPosition + 36,
                size_t(pixelBytes));
    return image;
}

// Pointer glyphs are black in some themes and white in others, and the tile
// plate is dark in dark mode but light in light mode. Bake two outlines around
// the alpha silhouette -- a light inner ring and a dark outer ring -- so the
// glyph keeps contrast on either plate without any backdrop. The recoloured
// rings are drawn under the original pixels.
QImage withPointerOutline(QImage image)
{
    if (image.isNull())
        return image;
    const int width = image.width();
    const int height = image.height();
    const auto dilated = [&](int radius, QRgb ring) {
        QImage layer(width, height, QImage::Format_ARGB32_Premultiplied);
        layer.fill(Qt::transparent);
        for (int y = 0; y < height; ++y) {
            const QRgb* source =
                reinterpret_cast<const QRgb*>(image.constScanLine(y));
            for (int x = 0; x < width; ++x) {
                if (qAlpha(source[x]) < 24)
                    continue;
                for (int dy = -radius; dy <= radius; ++dy) {
                    const int ny = y + dy;
                    if (ny < 0 || ny >= height)
                        continue;
                    QRgb* row = reinterpret_cast<QRgb*>(layer.scanLine(ny));
                    for (int dx = -radius; dx <= radius; ++dx) {
                        const int nx = x + dx;
                        if (nx < 0 || nx >= width)
                            continue;
                        row[nx] = ring;
                    }
                }
            }
        }
        return layer;
    };
    // Premultiplied white at ~59% alpha inside, dark at ~47% outside.
    QImage outline = dilated(4, qRgba(0, 0, 0, 150));
    QPainter painter(&outline);
    painter.drawImage(0, 0, dilated(2, qRgba(150, 150, 150, 150)));
    painter.drawImage(0, 0, image);
    painter.end();
    return outline;
}

// Converts one pointer of a cursor theme to a PNG under the user cache, so the
// grid tile can show what the theme looks like. Done once per theme version:
// the catalog is re-listed on every snapshot and decoding each time would be
// wasteful.
QString cachedCursorPreview(const QString& themeRoot, const QString& cursorName,
                            const QString& cacheDir)
{
    const QFileInfo source(themeRoot + QStringLiteral("/cursors/") + cursorName);
    // Symlinks are followed on purpose: cursor themes alias most names to a
    // few real files.
    if (!source.isFile() || !source.isReadable())
        return {};
    QDir().mkpath(cacheDir);
    const QString cachedPath =
        cacheDir + QLatin1Char('/') + cursorName + QStringLiteral(".png");
    const QFileInfo cached(cachedPath);
    if (cached.exists() && cached.lastModified() >= source.lastModified())
        return cachedPath;
    QFile file(source.absoluteFilePath());
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const QImage image = decodeXcursorImage(file.readAll());
    if (image.isNull() || !withPointerOutline(image).save(cachedPath, "PNG"))
        return {};
    return cachedPath;
}

// A few representative pointers of a cursor theme, as cached PNG URLs. They
// reuse the `icons` payload slot icon themes fill with their icon row.
QStringList cursorPreviewFiles(const QString& themeRoot)
{
    // Versioned subdirectory: the outline baked into the PNG is part of the
    // preview format, so bump it when that changes rather than relying on
    // source mtimes (which do not move for a new decoder).
    const QString cacheRoot = QStandardPaths::writableLocation(
        QStandardPaths::CacheLocation) + QStringLiteral("/theme-previews/v4/")
        + QString::number(qHash(themeRoot), 16) + QLatin1Char('-')
        + QFileInfo(themeRoot).fileName();
    const QStringList names = {
        QStringLiteral("left_ptr"),
        QStringLiteral("hand2"),
        QStringLiteral("watch"),
        QStringLiteral("move"),
    };
    QStringList files;
    for (const QString& name : names) {
        const QString preview = cachedCursorPreview(themeRoot, name, cacheRoot);
        if (!preview.isEmpty())
            files.append(QUrl::fromLocalFile(preview).toString());
    }
    return files;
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

// Stage every destination before publishing either half of a combined theme.
// An exchange leaves the old directory in staging until both moves succeed.
bool installThemeDirectories(const QString& source, const QStringList& roots,
                             const QString& id, QString* error)
{
    struct Update {
        QTemporaryDir staging;
        QString target;
        bool replacing;

        bool move(bool undo) const
        {
            const QByteArray staged = QFile::encodeName(staging.filePath(QStringLiteral("theme")));
            const QByteArray live = QFile::encodeName(target);
            return ::renameat2(AT_FDCWD, undo ? live : staged, AT_FDCWD, undo ? staged : live,
                               replacing ? RENAME_EXCHANGE : RENAME_NOREPLACE) == 0;
        }
    };
    std::list<Update> updates;
    QSet<QString> destinations;
    for (const QString& root : roots) {
        const QString parent = QDir().mkpath(root) ? QDir(root).canonicalPath() : QString();
        if (parent.isEmpty()) {
            if (error) *error = QStringLiteral("无法创建安装目录");
            return false;
        }
        // ~/.icons may point at the XDG icons directory.
        if (destinations.contains(parent))
            continue;
        destinations.insert(parent);
        const QString target = parent + QLatin1Char('/') + id;
        const QFileInfo existing(target);
        // Never replace a shared fallback, a link or an unrelated directory.
        if (id == QStringLiteral("hicolor") || id == QStringLiteral("default")
            || existing.isSymLink() || (existing.exists() && !existing.isDir())) {
            if (error) *error = QStringLiteral("不能替换此主题目录: %1").arg(target);
            return false;
        }
        if (existing.exists()) {
            const bool icons = isIconTheme(target);
            const bool cursors = QFileInfo(target + QStringLiteral("/cursors")).isDir();
            if ((!icons && !cursors) || (icons && !isIconTheme(source))
                || (cursors && !QFileInfo(source + QStringLiteral("/cursors")).isDir())) {
                if (error) *error = QStringLiteral("已有目录与导入的主题类型不匹配: %1").arg(target);
                return false;
            }
        }
        auto& update = updates.emplace_back(QTemporaryDir(parent + QStringLiteral("/.kos-theme-XXXXXX")),
                                            target, existing.exists());
        if (!update.staging.isValid()) {
            if (error) *error = QStringLiteral("无法创建安装目录");
            return false;
        }
        if (!copyDirectory(source, update.staging.filePath(QStringLiteral("theme")), error))
            return false;
    }
    for (auto it = updates.begin(); it != updates.end(); ++it) {
        if (it->move(false))
            continue;
        if (error) *error = QStringLiteral("无法安装主题: %1").arg(it->target);
        while (it != updates.begin()) {
            --it;
            if (!it->move(true)) {
                it->staging.setAutoRemove(false);
                if (error) *error += QStringLiteral("，回退失败，请检查 %1 和 %2")
                    .arg(it->target, it->staging.path());
            }
        }
        return false;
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
        if (error) *error = KdeThemeCatalog::untrustedUrlMessage(url);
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

struct CurrentThemes {
    QString lookAndFeel;
    QString icon;
    QString cursor;
};

// The themes in use, found the way KDE finds them. A global theme's icons and
// cursors are in the kdedefaults directory instead of the user's own files.
CurrentThemes currentThemes()
{
    const KConfig globals(QStringLiteral("kdeglobals"), KConfig::CascadeConfig);
    const KConfig input(QStringLiteral("kcminputrc"), KConfig::CascadeConfig);
    const KConfigGroup icons(&globals, QStringLiteral("Icons"));
    CurrentThemes themes;
    themes.lookAndFeel = KConfigGroup(&globals, QStringLiteral("KDE"))
        .readEntry("LookAndFeelPackage", QString());
    themes.icon = icons.readEntry("Theme", QString());
    // KDE's cursor setting. The copy in kdeglobals is written by applyTheme()
    // only, so it is out of date once the cursor is changed anywhere else.
    themes.cursor = KConfigGroup(&input, QStringLiteral("Mouse"))
        .readEntry("cursorTheme", icons.readEntry("cursorTheme", QString()));
    return themes;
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

QString untrustedUrlMessage(const QUrl& url)
{
    if (url.isValid() && url.host() == QStringLiteral("github.com"))
        return QStringLiteral(
            "请使用 GitHub Release 附件的 HTTPS 下载直链"
            "（.../releases/download/...），不要附带查询参数或片段。");
    return QStringLiteral("仅支持 GitHub Release 资源链接");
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
    if (kind == ThemeKind::IconTheme) {
        // Cursor themes also carry an index.theme but no icon directories;
        // copying one into icons/ would install a theme the grid never lists.
        if (!isIconTheme(packageRoot)) {
            if (error) *error = QStringLiteral("归档不是可用的图标主题");
            return {};
        }
    }
    // A theme that is both an icon and a cursor set (Adwaita) installs under
    // both roots: the two KDE settings are independent, and classifying it as
    // only one kind would hide it from the other section.
    const bool dualIconCursor = kind == ThemeKind::CursorTheme
        && isIconTheme(packageRoot);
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
        QStringList roots{installRoot(kind)};
        if (dualIconCursor)
            roots.append(installRoot(ThemeKind::IconTheme));
        if (!installThemeDirectories(packageRoot, roots, id, error))
            return {};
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
    // The grid marks the currently applied theme and does not offer to remove it.
    const CurrentThemes inUse = currentThemes();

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
                            const QString& preview, bool removable,
                            const QStringList& icons) {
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
        // Icon themes ship no preview.png; the tile draws these theme icons
        // instead of the empty placeholder. Empty for LookAndFeel packages.
        map.insert(QStringLiteral("icons"), icons);
        // True only for the currently applied theme of that kind.
        bool current;
        if (kind == ThemeKind::IconTheme)
            current = id == inUse.icon;
        else if (kind == ThemeKind::CursorTheme)
            current = id == inUse.cursor;
        else
            current = id == inUse.lookAndFeel;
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
            append(ThemeKind::CursorTheme, id, iconThemeName(dir.absoluteFilePath()), {},
                   true, cursorPreviewFiles(dir.absoluteFilePath()));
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
                   ownName.isEmpty() ? id : ownName, packagePreview(root), userRoot,
                   {});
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
                append(ThemeKind::CursorTheme, id, iconThemeName(root), {}, userRoot,
                       cursorPreviewFiles(root));
            if (id == QStringLiteral("hicolor")
                || !QFileInfo::exists(root + QStringLiteral("/index.theme")))
                continue;
            // Cursor themes share the icons/ root and an index.theme, but
            // declare no icon directories: listing them here would mix the two
            // KDE settings and offer a theme that cannot become Icons/Theme.
            if (!isIconTheme(root))
                continue;
            append(ThemeKind::IconTheme, id, iconThemeName(root), {}, userRoot,
                   iconPreviewFiles(root, iconThemeDirectories(root)));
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
        // Rewrite kdeglobals directly; this is the source of truth and the
        // contract the IPC tests check. The Icons group carries both keys:
        // Theme for icons, cursorTheme for cursors.
        const QString kwriteconfig = QStandardPaths::findExecutable(
            QStringLiteral("kwriteconfig6"));
        if (kwriteconfig.isEmpty()) {
            if (error) *error = QStringLiteral("kwriteconfig6 不可用");
            return false;
        }
        const QString key = kind == ThemeKind::CursorTheme
            ? QStringLiteral("cursorTheme") : QStringLiteral("Theme");
        // KDE hands the icon theme on to GTK apps, and learns of it only by this
        // notification.
        const int code = runTool(kwriteconfig, {
            QStringLiteral("--notify"),
            QStringLiteral("--file"), QStringLiteral("kdeglobals"),
            QStringLiteral("--group"), QStringLiteral("Icons"),
            QStringLiteral("--key"), key, id });
        if (code != 0) {
            if (error) *error = kind == ThemeKind::CursorTheme
                ? QStringLiteral("无法应用光标主题")
                : QStringLiteral("无法应用图标主题");
            return false;
        }
        // Tell a running session so the pointer changes without a relogin.
        // plasma-apply-cursortheme would block or fail without the session's
        // runtime directory (headless test runs), so only call it inside a
        // Plasma session; the config write above stands either way.
        if (kind == ThemeKind::CursorTheme && hasPlasmaSession()) {
            const QString cursorTool = QStandardPaths::findExecutable(
                QStringLiteral("plasma-apply-cursortheme"));
            if (!cursorTool.isEmpty())
                runTool(cursorTool, { id });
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
    const QString id = currentThemes().lookAndFeel;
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
        // Both are plain directories. Cursor themes are listed from XCursor's
        // ~/.icons as well as the shared icons/ root, so removal must search
        // the same roots the listing does; otherwise a theme discovered under
        // <data>/icons is offered for deletion but never found. Every user copy
        // of the id is removed: a dual icon+cursor theme has one directory in
        // each root, and leaving one behind keeps the tile listed.
        QStringList roots{ installRoot(kind) };
        if (kind == ThemeKind::CursorTheme) {
            const QString sharedIconsRoot = QStandardPaths::writableLocation(
                QStandardPaths::GenericDataLocation) + QStringLiteral("/icons");
            if (!roots.contains(sharedIconsRoot))
                roots.append(sharedIconsRoot);
        }
        QStringList targets;
        for (const QString& root : roots) {
            const QString candidate = root + QLatin1Char('/') + id;
            if (QDir(candidate).exists())
                targets.append(candidate);
        }
        if (targets.isEmpty()) {
            if (error) *error = QStringLiteral("主题不存在");
            return false;
        }
        for (const QString& target : targets) {
            if (!QDir(target).removeRecursively()) {
                if (error) *error = QStringLiteral("无法移除主题");
                return false;
            }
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
