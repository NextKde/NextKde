#include "../app-catalog/KdeThemeCatalog.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QTemporaryDir>
#include <QUrl>
#undef NDEBUG
#include <cassert>
#include <QSettings>

namespace {

// Writes a small package tree under `root` and packs it into an archive.
// `kind` selects a LookAndFeel KPackage (metadata.json) or an icon theme
// (index.theme). `compressed` selects a gzip stream; false yields a plain tar
// so the uncompressed branch is exercised too. Returns the archive path, or
// empty on failure.
QString makeArchive(const QString& root, const QString& dirName, const QString& kind,
                    const QString& archivePath, bool compressed = true)
{
    const QString package = root + QLatin1Char('/') + dirName;
    QDir().mkpath(package + QStringLiteral("/contents/previews"));
    QFile meta(package + QStringLiteral("/metadata.json"));
    QFile index(package + QStringLiteral("/index.theme"));
    if (kind == QLatin1String("lookandfeel")) {
        if (!meta.open(QIODevice::WriteOnly))
            return {};
        meta.write(R"({"KPackageStructure":"Plasma/LookAndFeel",)"
                   R"("KPlugin":{"Id":"org.kde.testtheme.desktop","Name":"Test Theme"}})"
                   );
        meta.close();
        // A real (1x1) PNG: kpackagetool6 validates previews and silently drops
        // ones it cannot decode, which would make the preview assertions below
        // meaningless.
        QFile preview(package + QStringLiteral("/contents/previews/preview.png"));
        if (preview.open(QIODevice::WriteOnly))
            preview.write(QByteArray::fromBase64(
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk"
                "YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="));
    } else if (kind == QLatin1String("icon")) {
        if (!index.open(QIODevice::WriteOnly))
            return {};
        index.write("[Icon Theme]\nName=Test Icons\nDirectories=16x16/apps\n");
        index.close();
    } else if (kind == QLatin1String("cursor")) {
        // An XCursor theme: a cursors/ subdirectory is the distinguishing
        // marker; the index.theme is optional but names the set.
        if (!QDir().mkpath(package + QStringLiteral("/cursors")))
            return {};
        if (!index.open(QIODevice::WriteOnly))
            return {};
        index.write("[Icon Theme]\nName=Test Cursors\nDirectories=cursors\n");
        index.close();
    } else {
        // Non-theme package: metadata.json declares an unsupported structure.
        if (!meta.open(QIODevice::WriteOnly))
            return {};
        meta.write(R"({"KPackageStructure":"Plasma/Applet",)"
                   R"("KPlugin":{"Id":"org.kde.bad","Name":"Bad"}})"
                   );
        meta.close();
    }
    QProcess tar;
    tar.setProgram(QStringLiteral("tar"));
    tar.setArguments({ compressed ? QStringLiteral("czf") : QStringLiteral("cf"),
                       archivePath, QStringLiteral("-C"), root, dirName });
    tar.start();
    if (!tar.waitForFinished(30000) || tar.exitStatus() != QProcess::NormalExit
        || tar.exitCode() != 0)
        return {};
    return archivePath;
}

// Builds an archive that attempts a path-traversal escape (`../` member), to
// exercise the pre-extraction guard. `escape` is an existing file; the archive
// stores it as `../<name>` by packing from a nested subdirectory.
QString makeTraversalArchive(const QString& escape, const QString& archivePath)
{
    const QString parent = QFileInfo(escape).absolutePath();
    const QString nested = parent + QStringLiteral("/.sub");
    if (!QDir().mkpath(nested))
        return {};
    QProcess tar;
    tar.setProgram(QStringLiteral("tar"));
    tar.setArguments({ QStringLiteral("czf"), archivePath, QStringLiteral("-P"),
                       QStringLiteral("../") + QFileInfo(escape).fileName() });
    tar.setWorkingDirectory(nested);
    tar.start();
    if (!tar.waitForFinished(30000) || tar.exitStatus() != QProcess::NormalExit
        || tar.exitCode() != 0)
        return {};
    return archivePath;
}

// Packs the package directory makeArchive laid down into a zip archive, for the
// zip branch of the format sniffing. Returns an empty path when the host has no
// zip tool, in which case the caller skips the zip assertions.
QString makeZipArchive(const QString& root, const QString& dirName, const QString& archivePath)
{
    QProcess zip;
    zip.setProgram(QStringLiteral("zip"));
    zip.setArguments({ QStringLiteral("-q"), QStringLiteral("-r"), archivePath, dirName });
    zip.setWorkingDirectory(root);
    zip.start();
    if (!zip.waitForFinished(30000) || zip.exitStatus() != QProcess::NormalExit
        || zip.exitCode() != 0)
        return {};
    return archivePath;
}

} // namespace

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    // Redirect KDE's user data and config locations into the sandbox so the
    // current-theme detection is hermetic and cannot pick up the host's
    // applied theme.
    QTemporaryDir sandbox;
    assert(sandbox.isValid());
    const QString dataRoot = sandbox.path() + QStringLiteral("/data");
    const QString configRoot = sandbox.path() + QStringLiteral("/config");
    assert(QDir().mkpath(dataRoot));
    assert(QDir().mkpath(configRoot));
    qputenv("XDG_DATA_HOME", dataRoot.toUtf8());
    qputenv("XDG_CONFIG_HOME", configRoot.toUtf8());
    const QString defaultsRoot = configRoot + QStringLiteral("/kdedefaults");
    qputenv("XDG_CONFIG_DIRS", defaultsRoot.toUtf8());
    // Cursor themes install into XCursor's user root ~/.icons, which QDir reads
    // from HOME; redirect it so the test never touches the host's real .icons.
    const QString homeRoot = sandbox.path() + QStringLiteral("/home");
    assert(QDir().mkpath(homeRoot));
    qputenv("HOME", homeRoot.toUtf8());

    // ── Fixtures generated at runtime in a temp dir.
    QTemporaryDir fixtures;
    assert(fixtures.isValid());
    const QString good = makeArchive(fixtures.path(), QStringLiteral("theme"), QStringLiteral("lookandfeel"),
                                     fixtures.path() + QStringLiteral("/good-lookandfeel.tar.gz"));
    const QString icon = makeArchive(fixtures.path(), QStringLiteral("testicontheme"), QStringLiteral("icon"),
                                     fixtures.path() + QStringLiteral("/good-icon.tar.gz"));
    const QString cursor = makeArchive(fixtures.path(), QStringLiteral("testcursors"), QStringLiteral("cursor"),
                                       fixtures.path() + QStringLiteral("/good-cursor.tar.gz"));
    const QString bad = makeArchive(fixtures.path(), QStringLiteral("bad"), QStringLiteral("applet"),
                                    fixtures.path() + QStringLiteral("/bad-applet.tar.gz"));
    // An icon theme whose directory name is not a valid package id: it must be
    // rejected at install (applyTheme would reject it too).
    const QString oddIcon = makeArchive(fixtures.path(), QStringLiteral("odd icon set"),
                                        QStringLiteral("icon"),
                                        fixtures.path() + QStringLiteral("/odd-icon.tar.gz"));
    // A zip-packed icon theme, so the zip branch of the format sniffing is
    // exercised too (the fixtures above only cover gzip and plain tar).
    makeArchive(fixtures.path(), QStringLiteral("zipicontheme"), QStringLiteral("icon"),
                fixtures.path() + QStringLiteral("/zipicon-unused.tar.gz"));
    const QString zipArchive = makeZipArchive(fixtures.path(), QStringLiteral("zipicontheme"),
                                             fixtures.path() + QStringLiteral("/zipicon.zip"));
    assert(QFileInfo::exists(good));
    assert(QFileInfo::exists(icon));
    assert(QFileInfo::exists(cursor));
    assert(QFileInfo::exists(bad));
    assert(QFileInfo::exists(oddIcon));

    // ── trustedUrl: only https GitHub release-download URLs pass.
    assert(KdeThemeCatalog::trustedUrl(QUrl(
        "https://github.com/SomeUser/kde-theme/releases/download/v1.0/theme.tar.gz")));
    assert(!KdeThemeCatalog::trustedUrl(QUrl(
        "http://github.com/SomeUser/kde-theme/releases/download/v1.0/theme.tar.gz")));
    assert(!KdeThemeCatalog::trustedUrl(QUrl(
        "https://evil.com/releases/download/theme.tar.gz")));
    assert(!KdeThemeCatalog::trustedUrl(QUrl(
        "https://github.com/SomeUser/kde-theme/releases/download/v1.0/../../etc/passwd")));
    assert(!KdeThemeCatalog::trustedUrl(QUrl(
        "https://github.com/SomeUser/kde-theme/blob/main/theme.tar.gz")));

    // ── LookAndFeel install succeeds, carries id/name/preview.
    QString error;
    const auto lookAndFeel = KdeThemeCatalog::installFromFile(good, &error);
    assert(error.isEmpty());
    assert(lookAndFeel.id == "org.kde.testtheme.desktop");
    assert(lookAndFeel.name == "Test Theme");
    assert(lookAndFeel.preview.endsWith("preview.png"));
    // The preview must reference the installed package, not the throwaway
    // extraction directory (which no longer exists on return).
    assert(QFileInfo(QUrl(lookAndFeel.preview).toLocalFile()).exists());

    // The package landed under the sandboxed look-and-feel dir.
    const QString installedRoot = dataRoot + "/plasma/look-and-feel/org.kde.testtheme.desktop";
    assert(QDir(installedRoot).exists());

    // ── IconTheme install succeeds and lands under icons/.
    error.clear();
    const auto iconTheme = KdeThemeCatalog::installFromFile(icon, &error);
    assert(error.isEmpty());
    assert(iconTheme.id == "testicontheme");
    assert(iconTheme.name == "Test Icons");
    assert(QDir(dataRoot + "/icons/testicontheme").exists());

    // ── CursorTheme install succeeds and lands under the sandboxed ~/.icons.
    error.clear();
    const auto cursorTheme = KdeThemeCatalog::installFromFile(cursor, &error);
    assert(error.isEmpty());
    assert(cursorTheme.id == "testcursors");
    assert(cursorTheme.name == "Test Cursors");
    assert(QDir(homeRoot + "/.icons/testcursors").exists());
    // The host's real cursor root is never touched by the install.
    assert(QDir(homeRoot + "/.icons").exists());

    // ── A non-theme package (wrong KPackageStructure) is rejected.
    error.clear();
    const auto rejected = KdeThemeCatalog::installFromFile(bad, &error);
    assert(rejected.id.isEmpty());
    assert(!error.isEmpty());

    // ── An icon theme with an invalid package-id directory name is rejected.
    error.clear();
    const auto oddIconResult = KdeThemeCatalog::installFromFile(oddIcon, &error);
    assert(oddIconResult.id.isEmpty());
    assert(!error.isEmpty());

    // ── Missing file is rejected.
    error.clear();
    const auto missing = KdeThemeCatalog::installFromFile(
        fixtures.path() + "/does-not-exist.tar.gz", &error);
    assert(missing.id.isEmpty());
    assert(!error.isEmpty());

    // ── A traversal archive (../ member) is rejected before extraction.
    QFile escape(fixtures.path() + "/escape.txt");
    assert(escape.open(QIODevice::WriteOnly));
    escape.write("escape");
    escape.close();
    const QString trav = makeTraversalArchive(escape.fileName(),
                                              fixtures.path() + "/traversal.tar.gz");
    assert(QFileInfo::exists(trav));
    error.clear();
    const auto escaped = KdeThemeCatalog::installFromFile(trav, &error);
    assert(escaped.id.isEmpty());
    assert(!error.isEmpty());

    // ── A download saved under an extension-less name still installs: the
    // importer sniffs the stream when the file name carries no usable suffix,
    // so a release asset named after anything but its own format cannot break
    // the import.
    error.clear();
    const QString suffixless = fixtures.path() + QStringLiteral("/downloaded-package");
    assert(QFile::copy(good, suffixless));
    const auto suffixlessResult = KdeThemeCatalog::installFromFile(suffixless, &error);
    assert(error.isEmpty());
    assert(suffixlessResult.id == "org.kde.testtheme.desktop");

    // ── A zip stream is sniffed the same way, so an extension-less release
    // asset whose content is a zip still installs. The zip magic used to be
    // spelled as the literal C++ string "\x50\x4b\x03\x04" (the backslashes
    // kept), which never matched PK\3\4 and refused such archives.
    if (!zipArchive.isEmpty()) {
        error.clear();
        const QString zipSuffixless = fixtures.path() + QStringLiteral("/extensionless-zip");
        assert(QFile::copy(zipArchive, zipSuffixless));
        const auto zipSuffixlessResult = KdeThemeCatalog::installFromFile(zipSuffixless, &error);
        assert(error.isEmpty());
        assert(zipSuffixlessResult.id == "zipicontheme");
    }

    // ── An uncompressed .tar archive installs too.
    error.clear();
    const QString plain = makeArchive(fixtures.path(), QStringLiteral("plaintar"),
                                     QStringLiteral("lookandfeel"),
                                     fixtures.path() + QStringLiteral("/plain.tar"), false);
    assert(QFileInfo::exists(plain));
    const auto plainResult = KdeThemeCatalog::installFromFile(plain, &error);
    assert(error.isEmpty());
    assert(plainResult.id == "org.kde.testtheme.desktop");

    // ── A file that is neither tar nor zip is refused with the format error.
    error.clear();
    const QString notArchive = fixtures.path() + QStringLiteral("/not-an-archive.gz");
    {
        QFile file(notArchive);
        assert(file.open(QIODevice::WriteOnly));
        file.write("definitely not an archive");
    }
    const auto notArchiveResult = KdeThemeCatalog::installFromFile(notArchive, &error);
    assert(notArchiveResult.id.isEmpty());
    assert(error.contains(QStringLiteral("不支持的归档格式")));

    // ── A theme directory that is both an icon and a cursor theme (the
    // Adwaita case) must be listed under both kinds independently.
    {
        const QString dual = dataRoot + QStringLiteral("/icons/dual");
        assert(QDir().mkpath(dual + QStringLiteral("/cursors")));
        QFile idx(dual + QStringLiteral("/index.theme"));
        assert(idx.open(QIODevice::WriteOnly));
        idx.write("[Icon Theme]\nName=Dual Set\nDirectories=16x16,cursors\n");
        idx.close();
    }

    // ── installedThemes lists both kinds we installed.
    const auto themes = KdeThemeCatalog::installedThemes();
    bool sawLookAndFeel = false;
    bool sawIcon = false;
    bool sawCursor = false;
    bool sawDualIcon = false;
    bool sawDualCursor = false;
    // System themes (stock Breeze/Fedora) must be listed even though the
    // sandboxed XDG_DATA_HOME has no user packages: the catalog enumerates the
    // system data roots too.
    bool sawSystemLookAndFeel = false;
    bool sawSystemIcon = false;
    for (const auto& value : themes) {
        const auto map = value.toMap();
        const QString id = map.value("id").toString();
        if (id == "org.kde.testtheme.desktop")
            sawLookAndFeel = map.value("kind").toString() == "lookandfeel";
        if (id == "testicontheme")
            sawIcon = map.value("kind").toString() == "icon";
        if (id == "testcursors")
            sawCursor = map.value("kind").toString() == "cursor";
        if (id == "dual" && map.value("kind").toString() == "icon")
            sawDualIcon = true;
        if (id == "dual" && map.value("kind").toString() == "cursor")
            sawDualCursor = true;
        if (map.value("kind").toString() == "lookandfeel"
            && id.startsWith(QStringLiteral("org.kde.breeze")))
            sawSystemLookAndFeel = true;
        if (map.value("kind").toString() == "icon" && id == QStringLiteral("breeze"))
            sawSystemIcon = true;
        // Nothing was applied yet, so no fixture may be marked current.
        if (id == "org.kde.testtheme.desktop" || id == "testicontheme"
            || id == "testcursors")
            assert(!map.value("current").toBool());
    }
    assert(sawLookAndFeel);
    assert(sawIcon);
    assert(sawCursor);
    assert(sawDualIcon);
    assert(sawDualCursor);
    assert(sawSystemLookAndFeel);
    assert(sawSystemIcon);

    // ── Marking a theme current (writing kdeglobals) is reflected in the
    // next listing; the grid can then highlight the active theme.
    {
        QSettings kdeglobals(configRoot + QStringLiteral("/kdeglobals"),
                             QSettings::IniFormat);
        kdeglobals.setValue(QStringLiteral("Icons/Theme"), QStringLiteral("testicontheme"));
        kdeglobals.setValue(QStringLiteral("Icons/cursorTheme"), QStringLiteral("testcursors"));
        kdeglobals.sync();
    }
    const auto afterApply = KdeThemeCatalog::installedThemes();
    bool iconMarkedCurrent = false;
    bool lookAndFeelMarkedCurrent = false;
    bool cursorMarkedCurrent = false;
    for (const auto& value : afterApply) {
        const auto map = value.toMap();
        if (map.value("id").toString() == "testicontheme")
            iconMarkedCurrent = map.value("current").toBool();
        if (map.value("id").toString() == "org.kde.testtheme.desktop")
            lookAndFeelMarkedCurrent = map.value("current").toBool();
        if (map.value("id").toString() == "testcursors")
            cursorMarkedCurrent = map.value("current").toBool();
    }
    assert(iconMarkedCurrent);
    assert(!lookAndFeelMarkedCurrent);
    assert(cursorMarkedCurrent);

    // ── The same after a global theme brought the icons and cursors along: KDE
    // keeps them in kdedefaults and deletes the user's own keys.
    const auto write = [](const QString& file, const QString& key, const QString& value) {
        QSettings settings(file, QSettings::IniFormat);
        settings.setValue(key, value);
    };
    const auto inUse = [](const QString& kind) {
        QStringList ids;
        const auto listed = KdeThemeCatalog::installedThemes();
        for (const auto& value : listed) {
            const auto map = value.toMap();
            if (map.value("kind").toString() != kind || !map.value("current").toBool())
                continue;
            assert(!map.value("removable").toBool());
            ids.append(map.value("id").toString());
        }
        return ids;
    };
    assert(QFile::remove(configRoot + "/kdeglobals"));
    assert(QDir().mkpath(defaultsRoot));
    write(defaultsRoot + "/kdeglobals", "Icons/Theme", "testicontheme");
    write(defaultsRoot + "/kcminputrc", "Mouse/cursorTheme", "testcursors");
    assert(inUse("icon") == QStringList{"testicontheme"});
    assert(inUse("cursor") == QStringList{"testcursors"});

    // ── A cursor chosen in KDE's own settings counts, not the one KOS applied
    // before that.
    write(configRoot + "/kdeglobals", "Icons/cursorTheme", "testcursors");
    write(configRoot + "/kcminputrc", "Mouse/cursorTheme", "dual");
    assert(inUse("cursor") == QStringList{"dual"});

    // ── Remove works and the package disappears.
    error.clear();
    assert(KdeThemeCatalog::removeTheme(KdeThemeCatalog::ThemeKind::LookAndFeel,
                                        "org.kde.testtheme.desktop", &error));
    assert(!QDir(installedRoot).exists());

    // ── A cursor theme removes too (only the user's ~/.icons copy).
    error.clear();
    assert(KdeThemeCatalog::removeTheme(KdeThemeCatalog::ThemeKind::CursorTheme,
                                        "testcursors", &error));
    assert(!QDir(homeRoot + "/.icons/testcursors").exists());

    return 0;
}
