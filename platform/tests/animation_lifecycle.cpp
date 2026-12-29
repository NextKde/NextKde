// Run only under a private dbus-run-session with the matching KWin SDK plugin.
#include "../src/windowanimation/NativeGenie.h"
#include <QCoreApplication>
#include <QDBusConnectionInterface>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTemporaryDir>
#include <QDebug>

using namespace KOS::WindowAnimation;

static bool effects(const QString &style, bool squash, bool lamp)
{
    auto bus = QDBusConnection::sessionBus();
    const auto loaded = [&](const QString &name) -> std::optional<bool> {
        auto msg = QDBusMessage::createMethodCall("org.kde.KWin", "/Effects",
                                                 "org.kde.kwin.Effects", "isEffectLoaded");
        msg << name;
        const QDBusReply<bool> reply = bus.call(msg, QDBus::Block, 1000);
        if (!reply.isValid()) return std::nullopt;
        return reply.value();
    };
    if (loaded("kos_dock_window_animation") != !style.isEmpty()
        || loaded("squash") != squash || loaded("magiclamp") != lamp) return false;
    if (style.isEmpty()) return true;
    const QDBusReply<QString> status = bus.call(QDBusMessage::createMethodCall(
        "org.kde.KWin", "/KOSDockWindowAnimation", "org.kos.KWin.DockWindowAnimation", "status"));
    return status.isValid()
        && QJsonDocument::fromJson(status.value().toUtf8()).object()["hideAnimation"].toString() == style;
}

#define CHECK(x) do { if (!(x)) { qCritical() << "Failed at" << __LINE__ << #x << error; return 1; } } while (false)

int main(int argc, char **argv)
{
    QString error;
    QTemporaryDir home;
    CHECK(home.isValid() && argc == 3);
    qputenv("HOME", home.path().toUtf8());
    qputenv("XDG_RUNTIME_DIR", home.path().toUtf8());
    qputenv("XDG_CONFIG_HOME", home.filePath("config").toUtf8());
    qputenv("XDG_DATA_HOME", home.filePath("data").toUtf8());
    qputenv("XDG_CACHE_HOME", home.filePath("cache").toUtf8());
    qputenv("QT_PLUGIN_PATH", home.filePath("plugins").toUtf8());
    qputenv("QT_QPA_PLATFORM", "offscreen");
    const bool requiresGL = QByteArray(argv[2]) == "6.8";
    if (requiresGL) qputenv("KWIN_COMPOSE", "O2");
    qputenv("KWIN_EFFECTS_FORCE_ANIMATIONS", "1");
    qunsetenv("DISPLAY");
    qunsetenv("WAYLAND_DISPLAY");
    QCoreApplication app(argc, argv);
    auto *bus = QDBusConnection::sessionBus().interface();
    CHECK(bus);
    const auto registered = bus->isServiceRegistered("org.kde.KWin");
    CHECK(registered.isValid() && !registered.value());
    const QString dir = home.filePath("plugins/kwin/effects/plugins");
    CHECK(QDir().mkpath(dir));
    CHECK(QFile::link(QFileInfo(argv[1]).canonicalFilePath(), dir + "/kos_dock_window_animation.so"));

    // Offline installation leaves the previous built-in effect intact.
    const auto config = KSharedConfig::openConfig("kwinrc");
    KConfigGroup plugins(config, "Plugins");
    KConfigGroup animation(config, "Effect-kos_dock_window_animation");
    KConfigGroup lamp(config, "Effect-magiclamp");
    plugins.writeEntry("kos_dock_window_animationEnabled", true);
    plugins.writeEntry("squashEnabled", true);
    plugins.writeEntry("magiclampEnabled", false);
    lamp.writeEntry("AnimationDuration", 711);
    CHECK(config->sync());

    QProcess kwin;
    kwin.setProcessChannelMode(QProcess::ForwardedChannels);
    kwin.start("kwin_wayland", {"--virtual", "--width", "800", "--height", "600",
        "--no-lockscreen", "--no-global-shortcuts", "--no-kactivities", "--socket", "animation-test"});
    CHECK(kwin.waitForStarted());
    QDeadlineTimer startup(15000);
    const auto property = [](const QString &path, const QString &interface, const QString &name) {
        auto msg = QDBusMessage::createMethodCall("org.kde.KWin", path,
                                                  "org.freedesktop.DBus.Properties", "Get");
        msg << interface << name;
        const QDBusReply<QDBusVariant> reply = QDBusConnection::sessionBus().call(msg, QDBus::Block, 1000);
        return reply.value().variant();
    };
    QString backend;
    do {
        CHECK(!startup.hasExpired() && !kwin.waitForFinished(100));
        backend = property("/Compositor", "org.kde.kwin.Compositing", "compositingType").toString();
    } while (backend.isEmpty() || backend == "none");
    qInfo() << "KWin renderer" << backend;
    // Before 6.8 virtual KWin has only QPainter on VMs without a DRM node.
    // Exercise real plugin discovery, refusal and native restoration there.
    const bool software = backend == "qpainter";
    CHECK(!requiresGL || !software);
    while (!effects(software ? QString() : QStringLiteral("scale"), true, false)) {
        if (startup.hasExpired()) {
            qCritical() << "Loaded effects" << property("/Effects", "org.kde.kwin.Effects", "loadedEffects");
            return 1;
        }
        CHECK(!kwin.waitForFinished(100));
    }
    if (software) {
        const auto known = property("/Effects", "org.kde.kwin.Effects", "listOfEffects").toStringList();
        CHECK(known.contains("kos_dock_window_animation"));
        KWinRuntime runtime;
        CHECK(!runtime.supported("kos_dock_window_animation"));
        CHECK(migrate(error));
        CHECK(!animation.hasKey("NativeEffectsManaged") && effects({}, true, false));
        CHECK(!apply("scale", error));
        CHECK(effects({}, true, false));
        // Simulate a previous GL session which owned Squash before GL was lost.
        CHECK(configure(config, "scale"));
        CHECK(runtime.setEnabled("squash", false));
        CHECK(effects({}, false, false));
        CHECK(migrate(error));
        CHECK(effects({}, true, false));
        CHECK(!animation.hasKey("NativeEffectsManaged") && plugins.readEntry("squashEnabled", false));
        qInfo("PASS unsupported Dock preserves and restores native minimization");
    } else {
        CHECK(migrate(error));
        CHECK(effects("scale", false, false));
        CHECK(animation.readEntry("NativeEffectsManaged", false));
        CHECK(apply("genie", error));
        CHECK(effects("none", false, true));
        CHECK(lamp.readEntry("AnimationDuration", 0) == 250);
        CHECK(apply("none", error));
        CHECK(effects("none", true, false));
        CHECK(lamp.readEntry("AnimationDuration", 0) == 711);
        CHECK(apply("scale", error));
        CHECK(effects("scale", false, false));
        CHECK(restoreDefaults(error));
        CHECK(effects({}, true, false));
        CHECK(!animation.hasKey("NativeEffectsManaged") && !animation.hasKey("NativeRestorePending"));
        CHECK(plugins.readEntry("squashEnabled", false) && !plugins.readEntry("magiclampEnabled", true));
        CHECK(migrate(error));
        CHECK(effects({}, true, false));
        qInfo("PASS KWin startup, Scale, Genie, None and uninstall");
    }
    kwin.terminate();
    CHECK(kwin.waitForFinished(5000));
}
