#include "../../../../platform/src/windowanimation/NativeGenie.h"
#include <QCoreApplication>
#include <QTemporaryDir>
#include <QDebug>
#include <functional>

#define CHECK(x) do { if (!(x)) qFatal("Line %d: %s", __LINE__, #x); } while (false)

class FakeKWin : public KOS::WindowAnimation::EffectRuntime {
public:
    std::function<void()> onFailure;
    bool connected = true;
    bool unresponsive = false;
    bool supportsLamp = true;
    bool failLampLoad = false;
    bool failDock = false;
    bool failDockQuery = false;
    bool failDockUnload = false;
    int dockReconfigures = 0;
    int dockLoads = 0;
    std::optional<bool> dockLoaded() override {
        if (failDockQuery) return std::nullopt;
        return loaded["kos_dock_window_animation"];
    }
    bool failDisableAfterLoadOnce = false;
    bool failSquashDisableOnce = false;
    QMap<QString, bool> loaded{{"magiclamp", false}, {"squash", true},
                              {"kos_dock_window_animation", true}};
    bool available() override { return connected && !unresponsive; }
    bool sessionRunning() override { return connected; }
    bool supported(const QString &name) override { return name == "magiclamp" && supportsLamp; }
    bool setEnabled(const QString &name, bool enabled) override {
        if (unresponsive) return false;
        if (name == "kos_dock_window_animation") {
            if (enabled) ++dockLoads;
            else if (failDockUnload) return false;
        }
        if (name == "magiclamp" && !enabled && failDisableAfterLoadOnce && loaded[name]) {
            failDisableAfterLoadOnce = false;
            return false;
        }
        if (name == "magiclamp" && enabled && failLampLoad) return false;
        if (name == "squash" && !enabled && failSquashDisableOnce) {
            failSquashDisableOnce = false;
            if (onFailure) onFailure();
            return false;
        }
        loaded[name] = enabled;
        return true;
    }
    bool reconfigureDock() override { ++dockReconfigures; return !failDock && loaded["kos_dock_window_animation"]; }
};

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    QTemporaryDir temporary;
    CHECK(temporary.isValid());
    int scenario = 0;
    auto fresh = [&]() {
        auto config = KSharedConfig::openConfig(temporary.path() + "/" + QString::number(scenario++) + ".rc");
        KConfigGroup plugins(config, "Plugins");
        plugins.writeEntry("magiclampEnabled", false);
        plugins.writeEntry("squashEnabled", true);
        plugins.writeEntry("blurEnabled", true);
        plugins.writeEntry("kos_dock_window_animationEnabled", true);
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        animation.writeEntry("CloseAnimation", "fade");
        CHECK(config->sync());
        return config;
    };
    QString error;
    // A previous custom duration (and absence of the key) must survive repeated
    // Genie selection, fallback, switching away, and failed transactions.
    for (bool present : {false, true}) {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup lamp(config, "Effect-magiclamp");
        if (present) lamp.writeEntry("AnimationDuration", 911);
        CHECK(config->sync());
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        CHECK(lamp.readEntry("AnimationDuration", 0) == 250);
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        kwin.failSquashDisableOnce = true;
        kwin.onFailure = [&] {
            KConfigGroup plugins(config, "Plugins");
            plugins.writeEntry("blurEnabled", false);
            CHECK(config->sync());
        };
        CHECK(!KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        CHECK(lamp.readEntry("AnimationDuration", 0) == 250);
        CHECK(!KConfigGroup(config, "Plugins").readEntry("blurEnabled", true));
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        CHECK(lamp.hasKey("AnimationDuration") == present);
        CHECK(lamp.readEntry("AnimationDuration", 0) == (present ? 911 : 0));
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        kwin.failLampLoad = true;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        CHECK(lamp.hasKey("AnimationDuration") == present);
        CHECK(lamp.readEntry("AnimationDuration", 0) == (present ? 911 : 0));
    }

    // Standard installations need no manual KCM step, even when Lamp starts disabled.
    {
        auto config = fresh(); FakeKWin kwin;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        CHECK(animation.readEntry("HideAnimation", QString()) == "none");
        CHECK(kwin.loaded["magiclamp"] && !kwin.loaded["squash"]);
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        CHECK(animation.readEntry("HideAnimation", QString()) == "scale");
        CHECK(!kwin.loaded["magiclamp"] && !kwin.loaded["squash"]);
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "none", kwin, error));
        CHECK(!kwin.loaded["magiclamp"] && kwin.loaded["squash"]);
        CHECK(KConfigGroup(config, "Plugins").readEntry("blurEnabled", false));
        CHECK(animation.readEntry("CloseAnimation", QString()) == "fade");
        qInfo("PASS disabled built-in enables; switches are exclusive; None restores previous state");
    }
    // Missing/unsupported effect: retain Genie intent and use project Scale.
    {
        auto config = fresh(); FakeKWin kwin; kwin.supportsLamp = false;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        CHECK(KOS::WindowAnimation::selection(config) == "genie");
        CHECK(animation.readEntry("HideAnimation", QString()) == "scale");
        CHECK(!animation.readEntry("NativeGenieFallback", QString()).isEmpty());
        CHECK(!kwin.loaded["magiclamp"] && !kwin.loaded["squash"]);
        // A later startup after repair recovers native without losing the preference.
        kwin.supportsLamp = true;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        CHECK(animation.readEntry("HideAnimation", QString()) == "none");
        CHECK(!animation.hasKey("NativeGenieFallback"));
        qInfo("PASS missing effect falls back and recovers after support returns");
    }
    {
        auto config = fresh(); FakeKWin kwin; kwin.failLampLoad = true;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        CHECK(animation.readEntry("HideAnimation", QString()) == "scale");
        CHECK(animation.readEntry("NativeGenieFallback", QString()).contains("failed to load"));
        CHECK(!kwin.loaded["magiclamp"] && !kwin.loaded["squash"]);
        qInfo("PASS supported effect load failure settles on Scale");
    }
    {
        auto config = fresh(); FakeKWin kwin; kwin.connected = false;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        CHECK(KConfigGroup(config, "Effect-kos_dock_window_animation").readEntry("HideAnimation", QString()) == "scale");
        qInfo("PASS disconnected installation persists usable fallback for next session");
    }
    {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        animation.writeEntry("HideAnimation", "genie"); CHECK(config->sync());
        kwin.supportsLamp = false;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(animation.readEntry("HideAnimation", QString()) == "scale");
        CHECK(animation.readEntry("HideAnimationSelection", QString()) == "genie");
        kwin.supportsLamp = true;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(kwin.loaded["magiclamp"]);
        qInfo("PASS legacy water-drop and saved Genie startup migration");
    }
    {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        animation.writeEntry("HideAnimation", "none"); CHECK(config->sync());
        const auto before = animation.entryMap(); const auto loaded = kwin.loaded;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(animation.entryMap() == before && kwin.loaded == loaded);
        qInfo("PASS explicit None is untouched by startup reconciliation");
    }
    {
        auto config = fresh(); FakeKWin kwin; kwin.failSquashDisableOnce = true;
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        KConfigGroup plugins(config, "Plugins");
        const auto before = animation.entryMap(); const auto beforePlugins = plugins.entryMap();
        CHECK(!KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        CHECK(animation.entryMap() == before && plugins.entryMap() == beforePlugins);
        CHECK(!kwin.loaded["magiclamp"] && kwin.loaded["squash"]);
        qInfo("PASS failed exclusivity switch restores configuration and loaded effects");
    }
    {
        auto config = fresh(); FakeKWin kwin; kwin.failDock = true;
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        const auto before = animation.entryMap();
        CHECK(!KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        CHECK(animation.entryMap() == before);
        CHECK(kwin.loaded["squash"] && !kwin.loaded["magiclamp"]);
        CHECK(error.contains("restart KWin"));
        qInfo("PASS failed fallback backend reports rollback limit rather than claiming success");
    }
    {
        auto config = fresh(); FakeKWin kwin;
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        const auto before = KConfigGroup(config, "Effect-kos_dock_window_animation").entryMap();
        kwin.failDisableAfterLoadOnce = true;
        CHECK(!KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        CHECK(KConfigGroup(config, "Effect-kos_dock_window_animation").entryMap() == before);
        CHECK(kwin.loaded["magiclamp"] && !kwin.loaded["squash"]);
        qInfo("PASS failed switch from active native Genie restores active native state");
    }
    // Default Scale installation/startup must disable KWin's built-in minimize
    // effects once so squash does not play a second minimize animation (issue #602).
    {
        auto config = fresh(); FakeKWin kwin;
        CHECK(KOS::WindowAnimation::selection(config) == "scale");
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        KConfigGroup plugins(config, "Plugins");
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        CHECK(!kwin.loaded["squash"] && !kwin.loaded["magiclamp"]);
        CHECK(!plugins.readEntry("squashEnabled", true));
        CHECK(!plugins.readEntry("magiclampEnabled", true));
        CHECK(animation.readEntry("NativeEffectsManaged", false));
        // Once managed, later startup reconciliation does not override manual tweaks.
        kwin.loaded["squash"] = true;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(kwin.loaded["squash"]);
        qInfo("PASS default Scale startup reconciliation disables squash once");
    }
    // Install only persists the Dock plugin choice. Wait for a live backend,
    // including when the daemon starts first or a plugin upgrade fails.
    {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup plugins(config, "Plugins");
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        const auto original = plugins.entryMap();
        kwin.connected = false;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(plugins.entryMap() == original);
        kwin.connected = true;
        kwin.loaded["kos_dock_window_animation"] = false;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(!KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        CHECK(!animation.hasKey("NativeEffectsManaged") && plugins.entryMap() == original);
        CHECK(kwin.loaded["squash"] && !kwin.dockLoads && !kwin.dockReconfigures);
        kwin.loaded["kos_dock_window_animation"] = true;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(!kwin.loaded["squash"] && animation.readEntry("NativeEffectsManaged", false));
        kwin.failDockQuery = true;
        CHECK(!KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(animation.readEntry("NativeEffectsManaged", false));
        kwin.failDockQuery = false;
        kwin.loaded["kos_dock_window_animation"] = false;
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(plugins.entryMap() == original && kwin.loaded["squash"] && !kwin.dockLoads);
        CHECK(KOS::WindowAnimation::selection(config) == "scale");
        qInfo("PASS activation waits for a loaded Dock and restores native effects after loss");
    }
    for (bool missing : {false, true}) {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup plugins(config, "Plugins");
        if (missing) plugins.deleteEntry("kos_dock_window_animationEnabled");
        else plugins.writeEntry("kos_dock_window_animationEnabled", false);
        CHECK(config->sync());
        const auto before = plugins.entryMap();
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(kwin.loaded["squash"] && !kwin.dockReconfigures && !kwin.dockLoads);
        CHECK(plugins.entryMap() == before);
    }
    {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup plugins(config, "Plugins");
        KConfigGroup lamp(config, "Effect-magiclamp");
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "genie", kwin, error));
        lamp.writeEntry("AnimationDuration", 712);
        CHECK(config->sync());
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(lamp.readEntry("AnimationDuration", 0) == 712);
        CHECK(KOS::WindowAnimation::applyWithRuntime(config, "scale", kwin, error));
        plugins.writeEntry("magiclampEnabled", true);
        CHECK(config->sync());
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        CHECK(KOS::WindowAnimation::selection(config) == "none");
        CHECK(kwin.loaded["magiclamp"] && !kwin.loaded["squash"]);
        CHECK(lamp.readEntry("AnimationDuration", 0) == 712);
        qInfo("PASS subsequent native choices and custom duration take precedence");
    }
    {
        auto config = fresh(); FakeKWin kwin;
        KConfigGroup plugins(config, "Plugins");
        KConfigGroup animation(config, "Effect-kos_dock_window_animation");
        plugins.writeEntry("magiclampEnabled", true);
        plugins.writeEntry("squashEnabled", false);
        CHECK(config->sync());
        CHECK(KOS::WindowAnimation::reconcileWithRuntime(config, kwin, error));
        kwin.failDock = true;
        kwin.unresponsive = true;
        CHECK(!KOS::WindowAnimation::restoreDefaultsWithRuntime(config, kwin, error));
        CHECK(animation.readEntry("NativeEffectsManaged", false));
        kwin.unresponsive = false;
        kwin.failDockUnload = true;
        CHECK(!KOS::WindowAnimation::restoreDefaultsWithRuntime(config, kwin, error));
        CHECK(error.contains("unload") && animation.readEntry("NativeEffectsManaged", false));
        kwin.failDockUnload = false;
        kwin.failLampLoad = true;
        CHECK(!KOS::WindowAnimation::restoreDefaultsWithRuntime(config, kwin, error));
        CHECK(error.contains("retry") && animation.readEntry("NativeRestorePending", false));
        CHECK(plugins.readEntry("magiclampEnabled", false) && !plugins.readEntry("squashEnabled", true));
        kwin.failLampLoad = false;
        CHECK(KOS::WindowAnimation::restoreDefaultsWithRuntime(config, kwin, error));
        CHECK(!animation.hasKey("NativeEffectsManaged") && !animation.hasKey("NativeRestorePending"));
        CHECK(!kwin.loaded["kos_dock_window_animation"] && !kwin.dockLoads);
        CHECK(!kwin.loaded["squash"] && kwin.loaded["magiclamp"]);
        CHECK(KOS::WindowAnimation::restoreDefaultsWithRuntime(config, kwin, error));
        qInfo("PASS failed uninstall reports errors and retry succeeds without loading Dock");
    }
}
