#pragma once

#include <KConfigGroup>
#include <KSharedConfig>
#include <QDBusConnection>
#include <QDeadlineTimer>
#include <QDir>
#include <QLockFile>
#include <QStandardPaths>
#include <QUuid>
#include <QDBusReply>
#include <optional>

namespace KOS::WindowAnimation {

inline QString selection(const KSharedConfigPtr &config)
{
    const KConfigGroup group(config, QStringLiteral("Effect-kos_dock_window_animation"));
    return group.readEntry("HideAnimationSelection",
        group.readEntry("HideAnimation", group.readEntry("AnimationStyle", QStringLiteral("scale"))));
}

// The small runtime interface also lets regressions exercise unavailable and
// failed KWin operations without touching a desktop or replacing the algorithm.
class EffectRuntime {
public:
    virtual ~EffectRuntime() = default;
    virtual bool available() = 0;
    virtual bool sessionRunning() { return available(); }
    virtual std::optional<bool> dockLoaded() = 0;
    virtual bool supported(const QString &name) = 0;
    virtual bool setEnabled(const QString &name, bool enabled) = 0;
    virtual bool reconfigureDock() = 0;
};

// Called only from a worker or the command-line installer. Raw messages avoid
// QDBusInterface's implicit, unbounded introspection on construction.
class KWinRuntime final : public EffectRuntime {
    const QString m_busName = QStringLiteral("kos-animation-") + QUuid::createUuid().toString();
    QDBusConnection m_bus = QDBusConnection::connectToBus(QDBusConnection::SessionBus, m_busName);
    QDeadlineTimer m_deadline{4000};
    QDBusMessage call(const QString &method, const QVariantList &arguments = {}) {
        if (m_deadline.hasExpired())
            return QDBusMessage::createError(QStringLiteral("org.kos.Timeout"), QStringLiteral("Animation operation timed out"));
        auto message = QDBusMessage::createMethodCall(QStringLiteral("org.kde.KWin"),
            QStringLiteral("/Effects"), QStringLiteral("org.kde.kwin.Effects"), method);
        message.setArguments(arguments);
        return m_bus.call(message, QDBus::Block, int(qMin<qint64>(1000, m_deadline.remainingTime())));
    }
public:
    ~KWinRuntime() override { QDBusConnection::disconnectFromBus(m_busName); }
    bool available() override {
        // This also verifies the effects endpoint without introspection.
        const QDBusReply<bool> reply = call(QStringLiteral("isEffectLoaded"), {QStringLiteral("magiclamp")});
        return reply.isValid();
    }
    bool sessionRunning() override {
        // A slow compositor still owns its plugin. Only allow an offline
        // uninstall when the bus is absent or confirms KWin has gone away.
        if (!m_bus.isConnected()) return false;
        auto request = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"),
            QStringLiteral("/org/freedesktop/DBus"), QStringLiteral("org.freedesktop.DBus"),
            QStringLiteral("NameHasOwner"));
        request << QStringLiteral("org.kde.KWin");
        const QDBusReply<bool> reply = m_bus.call(request, QDBus::Block, 1000);
        return !reply.isValid() || reply.value();
    }
    std::optional<bool> dockLoaded() override {
        const QDBusReply<bool> reply = call(QStringLiteral("isEffectLoaded"), {QStringLiteral("kos_dock_window_animation")});
        if (!reply.isValid()) return std::nullopt;
        return reply.value();
    }
    bool supported(const QString &name) override {
        const QDBusReply<bool> reply = call(QStringLiteral("isEffectSupported"), {name});
        return reply.isValid() && reply.value();
    }
    bool setEnabled(const QString &name, bool enabled) override {
        QDBusReply<bool> state = call(QStringLiteral("isEffectLoaded"), {name});
        if (!state.isValid()) return false;
        if (state.value() != enabled) {
            const auto reply = call(enabled ? QStringLiteral("loadEffect") : QStringLiteral("unloadEffect"), {name});
            if (reply.type() == QDBusMessage::ErrorMessage) return false;
            state = call(QStringLiteral("isEffectLoaded"), {name});
        }
        return state.isValid() && state.value() == enabled;
    }
    bool reconfigureDock() override {
        // Never load a replaced plugin binary into a running compositor.
        if (!dockLoaded().value_or(false)) return false;
        return call(QStringLiteral("reconfigureEffect"), {QStringLiteral("kos_dock_window_animation")}).type()
            != QDBusMessage::ErrorMessage;
    }
};

// The two switches form one user choice. A change in System Settings while
// KOS owns them supersedes the original snapshot, including deleted keys.
inline bool nativeChoiceChanged(const KConfigGroup &animation, const KConfigGroup &plugins)
{
    return animation.readEntry("NativeEffectsManaged", false)
        && (!plugins.hasKey("squashEnabled") || plugins.readEntry("squashEnabled", false)
            || !plugins.hasKey("magiclampEnabled")
            || plugins.readEntry("magiclampEnabled", false) != animation.readEntry("NativeDurationManaged", false));
}

inline void restoreLampDuration(KConfigGroup &animation, KConfigGroup &lamp)
{
    if (animation.readEntry("NativeDurationManaged", false)) {
        if (lamp.readEntry("AnimationDuration", -1) == 250) {
            if (animation.readEntry("Previous-LampDurationPresent", false))
                lamp.writeEntry("AnimationDuration", animation.readEntry("Previous-LampDuration", 0));
            else
                lamp.deleteEntry("AnimationDuration");
        }
        animation.deleteEntry("NativeDurationManaged");
        animation.deleteEntry("Previous-LampDurationPresent");
        animation.deleteEntry("Previous-LampDuration");
    }
}

inline void releaseNativeSettings(const KSharedConfigPtr &config)
{
    KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    KConfigGroup plugins(config, QStringLiteral("Plugins"));
    KConfigGroup lamp(config, QStringLiteral("Effect-magiclamp"));
    if (animation.readEntry("NativeEffectsManaged", false)) {
        const bool keepChoice = nativeChoiceChanged(animation, plugins);
        for (const QString &key : {QStringLiteral("magiclampEnabled"), QStringLiteral("squashEnabled")}) {
            if (!keepChoice) {
                if (animation.readEntry("Previous-" + key + "Present", false))
                    plugins.writeEntry(key, animation.readEntry("Previous-" + key, false));
                else
                    plugins.deleteEntry(key);
            }
            animation.deleteEntry("Previous-" + key + "Present");
            animation.deleteEntry("Previous-" + key);
        }
        animation.deleteEntry("NativeEffectsManaged");
    }
    restoreLampDuration(animation, lamp);
}

// Preserve the requested Genie choice even when its effective backend is Scale.
// Writing none for native Genie also retires water-drop code in older plugins.
inline bool configure(const KSharedConfigPtr &config, const QString &style,
                      bool native = true, const QString &fallback = {}, bool manage = true)
{
    if (style != QLatin1String("none") && style != QLatin1String("scale")
        && style != QLatin1String("genie")) return false;
    KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    KConfigGroup plugins(config, QStringLiteral("Plugins"));
    KConfigGroup lamp(config, QStringLiteral("Effect-magiclamp"));
    const bool useLamp = style == QLatin1String("genie") && native;
    if (!manage || style == QLatin1String("none")) {
        releaseNativeSettings(config);
    } else {
        // Leave a changed native choice intact when releasing ownership. An
        // explicit new selection starts a fresh backup of those preferences.
        if (nativeChoiceChanged(animation, plugins))
            releaseNativeSettings(config);
        if (!animation.readEntry("NativeEffectsManaged", false)) {
            for (const QString &key : {QStringLiteral("magiclampEnabled"), QStringLiteral("squashEnabled")}) {
                animation.writeEntry("Previous-" + key + "Present", plugins.hasKey(key));
                animation.writeEntry("Previous-" + key, plugins.readEntry(key, false));
            }
            animation.writeEntry("NativeEffectsManaged", true);
        }
        if (useLamp && !animation.readEntry("NativeDurationManaged", false)) {
            animation.writeEntry("Previous-LampDurationPresent", lamp.hasKey("AnimationDuration"));
            animation.writeEntry("Previous-LampDuration", lamp.readEntry("AnimationDuration", 0));
            animation.writeEntry("NativeDurationManaged", true);
            lamp.writeEntry("AnimationDuration", 250);
        } else if (!useLamp && animation.readEntry("NativeDurationManaged", false)) {
            restoreLampDuration(animation, lamp);
        }
        plugins.writeEntry("magiclampEnabled", useLamp);
        plugins.writeEntry("squashEnabled", false);
    }
    animation.writeEntry("HideAnimationSelection", style);
    animation.writeEntry("HideAnimation", style == QLatin1String("genie")
        ? (native ? QStringLiteral("none") : QStringLiteral("scale")) : style);
    if (fallback.isEmpty()) animation.deleteEntry("NativeGenieFallback");
    else animation.writeEntry("NativeGenieFallback", fallback);
    return config->sync();
}

inline bool applyWithRuntime(const KSharedConfigPtr &config, const QString &style,
                             EffectRuntime &runtime, QString &error)
{
    const bool connected = runtime.available();
    const KConfigGroup dockPlugins(config, QStringLiteral("Plugins"));
    const bool enabled = dockPlugins.readEntry("kos_dock_window_animationEnabled", false);
    const auto loaded = connected ? runtime.dockLoaded() : std::optional<bool>(false);
    if (!loaded || (connected && style != QLatin1String("none") && (!enabled || !*loaded))) {
        error = QStringLiteral("Dock animation is not active; enable it and restart the session");
        return false;
    }
    const bool native = style == QLatin1String("genie") && connected
        && runtime.supported(QStringLiteral("magiclamp"));
    QString fallback;
    if (style == QLatin1String("genie") && !native)
        fallback = connected ? QStringLiteral("Magic Lamp unavailable; using Scale")
                             : QStringLiteral("KWin unavailable; Scale configured until reconnect");
    KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    KConfigGroup plugins(config, QStringLiteral("Plugins"));
    KConfigGroup lamp(config, QStringLiteral("Effect-magiclamp"));
    const auto previousLamp = lamp.entryMap();
    const auto previousAnimation = animation.entryMap();
    const auto previousPlugins = plugins.entryMap();
    if (!configure(config, style, native, fallback, connected)) {
        error = QStringLiteral("Could not save the animation configuration");
        return false;
    }
    if (!connected) return true; // Persist a usable fallback for the next session.

    const auto synchronize = [&]() {
        // Disable first so a failed native load never runs beside Scale.
        if (!runtime.setEnabled(QStringLiteral("magiclamp"), false)
            || !runtime.setEnabled(QStringLiteral("squash"), false)) return false;
        if (*loaded && !runtime.reconfigureDock()) return false;
        if (!runtime.setEnabled(QStringLiteral("squash"), plugins.readEntry("squashEnabled", true))) return false;
        return runtime.setEnabled(QStringLiteral("magiclamp"), plugins.readEntry("magiclampEnabled", false));
    };
    bool applied = synchronize();
    if (!applied && native) {
        // A supported effect may still fail to load. The old mesh is gone, so
        // settle on the project-provided Scale backend rather than no motion.
        fallback = QStringLiteral("Magic Lamp failed to load; using Scale");
        applied = configure(config, style, false, fallback) && synchronize();
    }
    if (applied) return true;
    const auto restore = [](KConfigGroup &group, const QMap<QString, QString> &entries) {
        for (const QString &key : group.keyList())
            if (!entries.contains(key)) group.deleteEntry(key);
        for (auto it = entries.cbegin(); it != entries.cend(); ++it)
            group.writeEntry(it.key(), it.value());
    };
    // Other desktop settings can change unrelated effect keys while KWin is
    // slow. Roll back only the entries owned by this transaction.
    const auto restoreKey = [](KConfigGroup &group, const QMap<QString, QString> &entries, const QString &key) {
        if (entries.contains(key)) group.writeEntry(key, entries.value(key));
        else group.deleteEntry(key);
    };
    restoreKey(lamp, previousLamp, QStringLiteral("AnimationDuration"));
    restore(animation, previousAnimation);
    restoreKey(plugins, previousPlugins, QStringLiteral("magiclampEnabled"));
    restoreKey(plugins, previousPlugins, QStringLiteral("squashEnabled"));
    config->sync();
    // Attempt every restoration step even if one backend is still broken.
    bool restored = runtime.setEnabled(QStringLiteral("magiclamp"), false);
    restored = runtime.setEnabled(QStringLiteral("squash"), false) && restored;
    if (*loaded) restored = runtime.reconfigureDock() && restored;
    restored = runtime.setEnabled(QStringLiteral("squash"), plugins.readEntry("squashEnabled", true)) && restored;
    restored = runtime.setEnabled(QStringLiteral("magiclamp"), plugins.readEntry("magiclampEnabled", false)) && restored;
    error = restored ? QStringLiteral("Could not apply animation; previous settings restored")
                     : QStringLiteral("Could not apply animation; restart KWin to restore previous settings");
    return false;
}

inline QString lockPath()
{
    const auto directory = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    QDir().mkpath(directory);
    return directory + QStringLiteral("/kos-window-animation.lock");
}

inline bool apply(const QString &style, QString &error)
{
    QLockFile lock(lockPath());
    if (!lock.tryLock(3000)) { error = QStringLiteral("The configuration is being updated; please retry"); return false; }
    const auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    KWinRuntime runtime;
    return applyWithRuntime(config, style, runtime, error);
}

// Release the native settings without rewriting the user's selected style.
// A failed live restore remains retryable even after kwinrc has been restored.
inline bool restoreDefaultsWithRuntime(const KSharedConfigPtr &config, EffectRuntime &runtime, QString &error)
{
    KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    if (!animation.readEntry("NativeEffectsManaged", false)
        && !animation.readEntry("NativeRestorePending", false)) return true;

    const bool connected = runtime.sessionRunning();
    if (connected && !runtime.setEnabled(QStringLiteral("kos_dock_window_animation"), false)) {
        error = QStringLiteral("Could not unload the Dock animation; retry before removing its plugin");
        return false;
    }
    releaseNativeSettings(config);
    if (connected) animation.writeEntry("NativeRestorePending", true);
    else animation.deleteEntry("NativeRestorePending");
    if (!config->sync()) {
        error = QStringLiteral("Could not restore the animation configuration");
        return false;
    }
    if (!connected) return true;

    const KConfigGroup plugins(config, QStringLiteral("Plugins"));
    const bool squash = plugins.readEntry("squashEnabled", true);
    const bool lamp = plugins.readEntry("magiclampEnabled", false);
    // Disable unwanted effects before enabling any restored ones.
    bool ok = runtime.setEnabled(QStringLiteral("magiclamp"), false);
    ok = runtime.setEnabled(QStringLiteral("squash"), false) && ok;
    if (squash) ok = runtime.setEnabled(QStringLiteral("squash"), true) && ok;
    if (lamp) ok = runtime.setEnabled(QStringLiteral("magiclamp"), true) && ok;
    if (!ok) {
        error = QStringLiteral("Native animation settings saved but KWin did not restore them; retry or restart the session");
        return false;
    }
    animation.deleteEntry("NativeRestorePending");
    if (!config->sync()) {
        error = QStringLiteral("Could not finish restoring the animation configuration");
        return false;
    }
    return true;
}

inline bool reconcileWithRuntime(const KSharedConfigPtr &config, EffectRuntime &runtime, QString &error)
{
    const KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    const KConfigGroup plugins(config, QStringLiteral("Plugins"));
    const bool managed = animation.readEntry("NativeEffectsManaged", false);
    const QString current = selection(config);
    if (animation.readEntry("NativeRestorePending", false)
        || !plugins.readEntry("kos_dock_window_animationEnabled", false))
        return restoreDefaultsWithRuntime(config, runtime, error);
    if (current != QLatin1String("genie") && current != QLatin1String("scale")) return true;
    if (!runtime.available()) return true;
    const auto loaded = runtime.dockLoaded();
    if (!loaded) {
        error = QStringLiteral("Could not query the Dock animation state");
        return false;
    }
    // Only claim minimize effects after KWin has actually loaded the plugin.
    // This includes missing binaries and ABI mismatches after an upgrade.
    if (!*loaded) return restoreDefaultsWithRuntime(config, runtime, error);
    if (nativeChoiceChanged(animation, plugins))
        return applyWithRuntime(config, QStringLiteral("none"), runtime, error);
    if (current == QLatin1String("scale") && managed) return true;
    return applyWithRuntime(config, current, runtime, error);
}

inline bool restoreDefaults(QString &error)
{
    QLockFile lock(lockPath());
    if (!lock.tryLock(3000)) { error = QStringLiteral("The configuration is being updated; please retry"); return false; }
    const auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    KWinRuntime runtime;
    return restoreDefaultsWithRuntime(config, runtime, error);
}

inline bool migrate(QString &error, const QString &legacyStyle = {})
{
    QLockFile lock(lockPath());
    if (!lock.tryLock(3000)) { error = QStringLiteral("The configuration is being updated; please retry"); return false; }
    const auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    if (!legacyStyle.isEmpty()) {
        KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
        animation.writeEntry("AnimationStyle", legacyStyle);
        if (!config->sync()) { error = QStringLiteral("Could not save the animation configuration"); return false; }
    }
    KWinRuntime runtime;
    return reconcileWithRuntime(config, runtime, error);
}

} // namespace KOS::WindowAnimation
