#include "../src/CustomThemeIpcClient.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QProcessEnvironment>
#include <QTemporaryDir>
#include <QThread>

#include <functional>
#include <stdexcept>

// What KConfig announces on the session bus, by configuration file.
class ConfigChanges : public QObject
{
    Q_OBJECT
public:
    ConfigChanges()
    {
        QDBusConnection::sessionBus().connect({}, {}, QStringLiteral("org.kde.kconfig.notify"),
            QStringLiteral("ConfigChanged"), this, SLOT(changed(QDBusMessage)));
    }
    QStringList files;
public slots:
    void changed(const QDBusMessage &message) { files.append(message.path()); }
};

static void require(bool ok, const char *message)
{
    if (!ok)
        throw std::runtime_error(message);
}

static bool until(const std::function<bool()> &condition)
{
    QElapsedTimer timer;
    timer.start();
    while (!condition() && timer.elapsed() < 8000) {
        QCoreApplication::processEvents();
        QThread::msleep(2);
    }
    return condition();
}

// Builds a small LookAndFeel KPackage archive so the daemon can install a
// real theme without network or a checked-in fixture. Returns the archive path.
static QString makeThemeArchive(const QString& root)
{
    const QString package = root + QStringLiteral("/theme");
    require(QDir().mkpath(package + QStringLiteral("/contents/previews")), "mkpath package");
    QFile meta(package + QStringLiteral("/metadata.json"));
    require(meta.open(QIODevice::WriteOnly), "open metadata.json");
    meta.write(R"({"KPackageStructure":"Plasma/LookAndFeel",)"
               R"("KPlugin":{"Id":"org.kde.testipc.desktop","Name":"IPC Test Theme"}})"
               );
    meta.close();
    QFile preview(package + QStringLiteral("/contents/previews/preview.png"));
    require(preview.open(QIODevice::WriteOnly), "open preview");
    preview.write("fake-preview");
    preview.close();
    // A real global theme carries a defaults file that rewrites the window
    // decoration. Give the fixture one so the apply step actually strips
    // kwinrc's decoration, which the catalog must restore.
    QFile defaults(package + QStringLiteral("/contents/defaults"));
    require(defaults.open(QIODevice::WriteOnly), "open defaults");
    defaults.write("[kwinrc][org.kde.kdecoration2]\n"
                   "library=org.kde.breeze\n"
                   "theme=Breeze\n");
    defaults.close();
    const QString archive = root + QStringLiteral("/theme.tar.gz");
    QProcess tar;
    tar.setProgram(QStringLiteral("tar"));
    tar.setArguments({ QStringLiteral("czf"), archive, QStringLiteral("-C"), root,
                       QStringLiteral("theme") });
    tar.start();
    require(tar.waitForFinished(30000) && tar.exitStatus() == QProcess::NormalExit
            && tar.exitCode() == 0, "tar create");
    return archive;
}

// Builds a small XCursor theme archive (cursors/ subdirectory + index.theme)
// so the daemon can install a real cursor theme without a checked-in fixture.
// Returns the archive path.
static QString makeCursorArchive(const QString& root)
{
    const QString package = root + QStringLiteral("/testcursors");
    require(QDir().mkpath(package + QStringLiteral("/cursors")), "mkpath cursors");
    QFile index(package + QStringLiteral("/index.theme"));
    require(index.open(QIODevice::WriteOnly), "open cursor index.theme");
    index.write("[Icon Theme]\nName=IPC Test Cursors\nDirectories=cursors\n");
    index.close();
    const QString archive = root + QStringLiteral("/testcursors.tar.gz");
    QProcess tar;
    tar.setProgram(QStringLiteral("tar"));
    tar.setArguments({ QStringLiteral("czf"), archive, QStringLiteral("-C"), root,
                       QStringLiteral("testcursors") });
    tar.start();
    require(tar.waitForFinished(30000) && tar.exitStatus() == QProcess::NormalExit
            && tar.exitCode() == 0, "tar create cursors");
    return archive;
}

// Drives one async request to completion, returning the daemon's reply.
static CustomThemeIpcClient::Result request(CustomThemeIpcClient& client,
                                            const QString& operation,
                                            const QJsonObject& payload)
{
    CustomThemeIpcClient::Result result;
    bool done = false;
    client.request(operation, payload, [&](const CustomThemeIpcClient::Result& reply) {
        result = reply;
        done = true;
    });
    require(until([&] { return done; }), "request timed out");
    return result;
}

// Runs a config tool and returns its trimmed stdout. The child inherits the
// test process's XDG_CONFIG_HOME, so it reads/writes the sandboxed kwinrc.
static QString runConfig(const QString& program, const QStringList& args)
{
    QProcess proc;
    proc.setProgram(program);
    proc.setArguments(args);
    proc.start();
    require(proc.waitForFinished(15000) && proc.exitStatus() == QProcess::NormalExit
            && proc.exitCode() == 0, "config tool failed");
    return QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    QProcess daemon;
    try {
        require(argc == 2, "expected daemon path");
        QTemporaryDir runtime(QStringLiteral("/tmp/kos-theme-ipc-XXXXXX"));
        require(runtime.isValid(), "temporary runtime directory");
        QTemporaryDir dataDir(QStringLiteral("/tmp/kos-theme-ipc-data-XXXXXX"));
        require(dataDir.isValid(), "temporary data directory");
        QTemporaryDir configDir(QStringLiteral("/tmp/kos-theme-ipc-config-XXXXXX"));
        require(configDir.isValid(), "temporary config directory");

        const QString socketPath = runtime.path() + QStringLiteral("/platform.sock");
        // The client resolves the socket from the test process's environment,
        // so redirect it to the temp daemon (the daemon's own env is set from
        // the same KOS_PLATFORM_SOCKET below).
        qputenv("KOS_PLATFORM_SOCKET", socketPath.toUtf8());
        qputenv("XDG_CONFIG_HOME", configDir.path().toUtf8());
        auto environment = QProcessEnvironment::systemEnvironment();
        environment.insert(QStringLiteral("KOS_PLATFORM_SOCKET"), socketPath);
        environment.insert(QStringLiteral("XDG_DATA_HOME"), dataDir.path());
        // Cursor themes install into XCursor's user root ~/.icons, which the
        // daemon resolves from HOME; redirect it so the test never touches the
        // host user's real cursor root.
        const QString homeDir = dataDir.path() + QStringLiteral("/home");
        require(QDir().mkpath(homeDir), "mkpath home dir");
        environment.insert(QStringLiteral("HOME"), homeDir);
        // The apply step runs lookandfeeltool/kwriteconfig6, which persist the
        // applied theme in kdeglobals. Redirect the config home so the test
        // never writes the host user's active theme.
        environment.insert(QStringLiteral("XDG_CONFIG_HOME"), configDir.path());
        environment.insert(QStringLiteral("QT_QPA_PLATFORM"), QStringLiteral("offscreen"));
        daemon.setProcessEnvironment(environment);
        daemon.setProcessChannelMode(QProcess::MergedChannels);
        daemon.start(QString::fromLocal8Bit(argv[1]), { QStringLiteral("daemon") });
        require(until([&] { return QFileInfo::exists(socketPath); }), "daemon did not start");

        CustomThemeIpcClient client;

        // ── theme.custom-installed: the daemon answers with a themes array
        // (system themes may not be listed under an empty data home, so only
        // the shape is asserted here; the installed fixture is what matters).
        auto listed = request(client, QStringLiteral("theme.custom-installed"), {});
        require(listed.ok, "theme.custom-installed failed");
        require(listed.result.contains(QStringLiteral("themes")),
                "theme.custom-installed missing themes");

        // ── theme.custom-install from a local archive installs the fixture.
        const QString archive = makeThemeArchive(dataDir.path());
        auto installed = request(client, QStringLiteral("theme.custom-install"),
            { { QStringLiteral("source"), QStringLiteral("file") },
              { QStringLiteral("path"), archive } });
        require(installed.ok, "theme.custom-install failed");
        require(installed.result.value(QStringLiteral("id")).toString()
                == QStringLiteral("org.kde.testipc.desktop"), "wrong installed id");

        // ── The new theme now appears in the listing.
        listed = request(client, QStringLiteral("theme.custom-installed"), {});
        require(listed.ok, "theme.custom-installed (after) failed");
        bool sawInstalled = false;
        for (const auto& value : listed.result.value(QStringLiteral("themes")).toArray()) {
            if (value.toObject().value(QStringLiteral("id")).toString()
                == QStringLiteral("org.kde.testipc.desktop"))
                sawInstalled = true;
        }
        require(sawInstalled, "installed theme not listed");

        // ── theme.custom-install of a cursor theme installs it into the
        // sandboxed ~/.icons and reports kind=cursor.
        const QString cursorArchive = makeCursorArchive(dataDir.path());
        auto cursorInstalled = request(client, QStringLiteral("theme.custom-install"),
            { { QStringLiteral("source"), QStringLiteral("file") },
              { QStringLiteral("path"), cursorArchive } });
        require(cursorInstalled.ok, "theme.custom-install (cursor) failed");
        require(cursorInstalled.result.value(QStringLiteral("kind")).toString()
                == QStringLiteral("cursor"), "wrong cursor kind");
        require(cursorInstalled.result.value(QStringLiteral("id")).toString()
                == QStringLiteral("testcursors"), "wrong cursor id");

        // The new cursor theme appears in the listing under kind=cursor.
        listed = request(client, QStringLiteral("theme.custom-installed"), {});
        require(listed.ok, "theme.custom-installed (cursor after) failed");
        bool sawCursor = false;
        for (const auto& value : listed.result.value(QStringLiteral("themes")).toArray()) {
            const auto obj = value.toObject();
            if (obj.value(QStringLiteral("id")).toString() == QStringLiteral("testcursors")
                && obj.value(QStringLiteral("kind")).toString() == QStringLiteral("cursor"))
                sawCursor = true;
        }
        require(sawCursor, "installed cursor theme not listed as cursor");

        // ── theme.custom-apply of the cursor theme writes Icons/cursorTheme.
        auto cursorApplied = request(client, QStringLiteral("theme.custom-apply"),
            { { QStringLiteral("kind"), QStringLiteral("cursor") },
              { QStringLiteral("id"), QStringLiteral("testcursors") } });
        require(cursorApplied.ok, "theme.custom-apply (cursor) failed");
        require(cursorApplied.result.value(QStringLiteral("applied")).toBool(),
                "cursor apply not acknowledged");
        const QString appliedCursor = runConfig(QStringLiteral("kreadconfig6"),
            { QStringLiteral("--file"), QStringLiteral("kdeglobals"),
              QStringLiteral("--group"), QStringLiteral("Icons"),
              QStringLiteral("--key"), QStringLiteral("cursorTheme") });
        require(appliedCursor == QStringLiteral("testcursors"),
                "cursor apply did not write Icons/cursorTheme");

        // ── An icon theme is announced, or KDE does not pass it on to GTK apps.
        ConfigChanges changes;
        auto iconsApplied = request(client, QStringLiteral("theme.custom-apply"),
            { { QStringLiteral("kind"), QStringLiteral("icon") },
              { QStringLiteral("id"), QStringLiteral("testicons") } });
        require(iconsApplied.ok, "theme.custom-apply (icon) failed");
        require(runConfig(QStringLiteral("kreadconfig6"),
                { QStringLiteral("--file"), QStringLiteral("kdeglobals"),
                  QStringLiteral("--group"), QStringLiteral("Icons"),
                  QStringLiteral("--key"), QStringLiteral("Theme") })
                == QStringLiteral("testicons"), "icon apply did not write Icons/Theme");
        require(until([&] { return changes.files.contains(QStringLiteral("/kdeglobals")); }),
                "icon theme change not announced");

        // ── An unknown kind is rejected (not silently treated as global).
        auto badKind = request(client, QStringLiteral("theme.custom-apply"),
            { { QStringLiteral("kind"), QStringLiteral("wallpaper") },
              { QStringLiteral("id"), QStringLiteral("whatever") } });
        require(!badKind.ok, "unknown theme kind must fail");

        // ── Pre-seed the sandboxed kwinrc with KOS's own window decoration.
        // A global-theme apply rewrites [org.kde.kdecoration2] from the
        // package defaults; without the catalog's restore this would strip
        // the KOS window controls. Verify they survive the apply.
        runConfig(QStringLiteral("kwriteconfig6"),
            { QStringLiteral("--file"), QStringLiteral("kwinrc"),
              QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
              QStringLiteral("--key"), QStringLiteral("library"),
              QStringLiteral("kos_decoration") });

        // ── theme.custom-apply on the installed theme.
        auto applied = request(client, QStringLiteral("theme.custom-apply"),
            { { QStringLiteral("kind"), QStringLiteral("lookandfeel") },
              { QStringLiteral("id"), QStringLiteral("org.kde.testipc.desktop") } });
        require(applied.ok, "theme.custom-apply failed");
        require(applied.result.value(QStringLiteral("applied")).toBool(), "apply not acknowledged");

        // ── The apply must not have dropped KOS's window decoration.
        const QString decoration = runConfig(QStringLiteral("kreadconfig6"),
            { QStringLiteral("--file"), QStringLiteral("kwinrc"),
              QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
              QStringLiteral("--key"), QStringLiteral("library") });
        require(decoration == QStringLiteral("kos_decoration"),
                "global theme apply stripped KOS window decoration");

        // lookandfeeltool records the selected package but only rewrites kwinrc while
        // a Plasma session is running. In a headless runner the expectations
        // that need that side effect are skipped, and still run on a real
        // desktop where the switch is actually exercised.
        const bool plasmaSession = QFileInfo::exists(QString::fromLocal8Bit(
            qgetenv("XDG_RUNTIME_DIR")) + QStringLiteral("/plasma-workspace"));

        // ── preserveEffects=false opts out: the theme's own decoration wins
        // (no restore), which is what the Settings toggle offers.
        if (plasmaSession) {
            auto appliedRaw = request(client, QStringLiteral("theme.custom-apply"),
                { { QStringLiteral("kind"), QStringLiteral("lookandfeel") },
                  { QStringLiteral("id"), QStringLiteral("org.kde.testipc.desktop") },
                  { QStringLiteral("preserveEffects"), false } });
            require(appliedRaw.ok, "theme.custom-apply (raw) failed");
            const QString rawDecoration = runConfig(QStringLiteral("kreadconfig6"),
                { QStringLiteral("--file"), QStringLiteral("kwinrc"),
                  QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
                  QStringLiteral("--key"), QStringLiteral("library") });
            require(rawDecoration == QStringLiteral("org.kde.breeze"),
                    "preserveEffects=false must let the theme's decoration win");
        }

        // ── Record the fixture as the applied package explicitly. The toggle paths
        // read it back from kdeglobals, and a headless lookandfeeltool may stop
        // short of writing it, which would make those assertions
        // environment-bound instead of testing the code.
        runConfig(QStringLiteral("kwriteconfig6"), {
            QStringLiteral("--file"), QStringLiteral("kdeglobals"),
            QStringLiteral("--group"), QStringLiteral("KDE"),
            QStringLiteral("--key"), QStringLiteral("LookAndFeelPackage"),
            QStringLiteral("org.kde.testipc.desktop") });

        // ── theme.custom-preserve-effects re-states only the decoration for
        // the active theme: back ON restores KOS's controls, back OFF returns
        // the theme's (from its defaults), without a full theme re-apply.
        auto preserveOn = request(client, QStringLiteral("theme.custom-preserve-effects"),
            { { QStringLiteral("preserveEffects"), true } });
        require(preserveOn.ok, "theme.custom-preserve-effects (on) failed");
        const QString onDecoration = runConfig(QStringLiteral("kreadconfig6"),
            { QStringLiteral("--file"), QStringLiteral("kwinrc"),
              QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
              QStringLiteral("--key"), QStringLiteral("library") });
        require(onDecoration == QStringLiteral("kos_decoration"),
                "preserve-effects toggle on must restore KOS decoration");

        auto preserveOff = request(client, QStringLiteral("theme.custom-preserve-effects"),
            { { QStringLiteral("preserveEffects"), false } });
        require(preserveOff.ok, "theme.custom-preserve-effects (off) failed");
        const QString offDecoration = runConfig(QStringLiteral("kreadconfig6"),
            { QStringLiteral("--file"), QStringLiteral("kwinrc"),
              QStringLiteral("--group"), QStringLiteral("org.kde.kdecoration2"),
              QStringLiteral("--key"), QStringLiteral("library") });
        require(offDecoration == QStringLiteral("org.kde.breeze"),
                "preserve-effects toggle off must apply the theme's decoration");

        daemon.kill();
        daemon.waitForFinished();
    } catch (const std::exception &error) {
        qCritical("%s", error.what());
        daemon.kill();
        daemon.waitForFinished();
        qCritical().noquote() << daemon.readAll();
        return 1;
    }
    return 0;
}

#include "custom_theme_ipc.moc"
