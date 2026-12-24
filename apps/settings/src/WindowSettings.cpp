#include "WindowSettings.h"
#include <QCoreApplication>
#include "../../../platform/src/windowanimation/AnimationTask.h"
#include "../../../platform/src/windowanimation/NativeGenie.h"
#include <KConfigGroup>
#include <KSharedConfig>
#include <QDBusInterface>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
#include <QSaveFile>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QProcess>

namespace {
QString path(const QString &name) {
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
        + QStringLiteral("/kos/") + name;
}
QString dataPath(const QString &name) {
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
        + QStringLiteral("/kos/") + name;
}
QString ruleMatchKey(const QJsonObject &match) {
    return QString::fromUtf8(QJsonDocument(match).toJson(QJsonDocument::Compact));
}
// The window shadow levels besides "off". Medium repeats the defaults of ShadowSettings in the
// KWin bridge. Blurs are gaussian sigmas in logical pixels.
struct ShadowPreset {
    QLatin1String id;
    double strength;
    double activeBlur;
    double inactiveBlur;
};
constexpr ShadowPreset shadowPresets[] = {
    {QLatin1String("subtle"), 0.30, 14, 10},
    {QLatin1String("medium"), 0.50, 22, 16},
    {QLatin1String("strong"), 0.75, 30, 22},
};
constexpr const ShadowPreset &mediumShadow = shadowPresets[1];
// The level a configuration shows as. Values written by hand count as the level closest in
// strength, and `custom` tells them apart.
QString shadowLevel(const QJsonObject &shadow, bool &custom) {
    custom = false;
    if (!shadow.value(QStringLiteral("enabled")).toBool(true)) return QStringLiteral("off");
    const double strength = shadow.value(QStringLiteral("strength")).toDouble(mediumShadow.strength);
    const double active = shadow.value(QStringLiteral("activeBlur")).toDouble(mediumShadow.activeBlur);
    const double inactive = shadow.value(QStringLiteral("inactiveBlur")).toDouble(mediumShadow.inactiveBlur);
    const ShadowPreset *closest = &mediumShadow;
    for (const auto &preset : shadowPresets)
        if (qAbs(preset.strength - strength) < qAbs(closest->strength - strength)) closest = &preset;
    custom = !qFuzzyCompare(closest->strength, strength) || !qFuzzyCompare(closest->activeBlur, active)
        || !qFuzzyCompare(closest->inactiveBlur, inactive);
    return closest->id;
}
QString normalizedOverlayMode(const QString &mode) {
    if (mode == QLatin1String("transparent") || mode == QLatin1String("hidden")) {
        return mode;
    }
    return QStringLiteral("cover");
}
QJsonObject read(const QString &filename, QString *error = nullptr) {
    QFile file(filename);
    if (!file.exists()) return {};
    if (!file.open(QIODevice::ReadOnly)) {
        if (error) *error = file.errorString();
        return {};
    }
    QJsonParseError parse;
    const auto doc = QJsonDocument::fromJson(file.readAll(), &parse);
    if (parse.error != QJsonParseError::NoError || !doc.isObject()) {
        if (error) *error = QStringLiteral("The configuration file is corrupted; original left untouched: ") + filename;
        return {};
    }
    return doc.object();
}
bool write(const QString &filename, const QJsonObject &value, QString &error) {
    QDir().mkpath(QFileInfo(filename).absolutePath());
    QSaveFile file(filename);
    const auto bytes = QJsonDocument(value).toJson();
    if (!file.open(QIODevice::WriteOnly)
        || file.write(bytes) != bytes.size() || !file.commit()) {
        error = file.errorString();
        return false;
    }
    return true;
}
void reconfigure(const QString &effect) {
    auto message = QDBusMessage::createMethodCall(QStringLiteral("org.kde.KWin"),
        QStringLiteral("/Effects"), QStringLiteral("org.kde.kwin.Effects"),
        QStringLiteral("reconfigureEffect"));
    message.setArguments({effect});
    QDBusConnection::sessionBus().asyncCall(message, 1000);
}

bool syncGtkControls(bool enabled, const QString &glyphMode, QString &error) {
    QTemporaryDir temporary;
    if (!temporary.isValid()) { error = QStringLiteral("Could not prepare GTK window controls"); return false; }
    const QStringList assets{QStringLiteral("tools/integration/gtk-window-buttons.py"),
        QStringLiteral("shared/gtk/gtk-3.0.css"), QStringLiteral("shared/gtk/gtk-4.0.css"),
        QStringLiteral("tools/integration/firefox_buttons.py"), QStringLiteral("shared/firefox/window-buttons.css")};
    for (const auto &asset : assets) {
        const QString destination = temporary.filePath(asset);
        if (!QDir().mkpath(QFileInfo(destination).absolutePath())
            || !QFile::copy(QStringLiteral(":/kos/gtk-integration/") + asset, destination)) {
            error = QStringLiteral("Could not prepare GTK window control resources"); return false;
        }
    }
    QStringList arguments{temporary.filePath(assets.first()),
        QStringLiteral("sync"), QStringLiteral("--enabled"), enabled ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--glyph-mode"), glyphMode};
#ifdef KOS_GTK_MODULE_BUILD_PATH
    QString module = QDir(QCoreApplication::applicationDirPath()).absoluteFilePath(
        QStringLiteral("../lib/gtk-3.0/modules/libkos-gtk-window-controls.so"));
    if (QCoreApplication::applicationDirPath() == QStringLiteral(KOS_SETTINGS_BUILD_DIR))
        module = QStringLiteral(KOS_GTK_MODULE_BUILD_PATH);
    arguments << QStringLiteral("--gtk3-module") << QDir::cleanPath(module);
#endif
#ifdef KOS_GTK4_OBSERVER_BUILD_PATH
    QString observer = QDir(QCoreApplication::applicationDirPath()).absoluteFilePath(
        QStringLiteral("../lib/libkos-gtk4-window-controls.so"));
    if (QCoreApplication::applicationDirPath() == QStringLiteral(KOS_SETTINGS_BUILD_DIR))
        observer = QStringLiteral(KOS_GTK4_OBSERVER_BUILD_PATH);
    arguments << QStringLiteral("--gtk4-observer") << QDir::cleanPath(observer);
#endif
    QProcess process;
    process.start(QStringLiteral("python3"), arguments);
    if (!process.waitForStarted(1000) || !process.waitForFinished(5000)) {
        process.kill();
        process.waitForFinished(1000);
        error = QStringLiteral("Could not synchronize GTK window controls: ") + process.errorString();
        return false;
    }
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0) {
        error = QStringLiteral("Could not synchronize GTK window controls: ")
            + QString::fromUtf8(process.readAllStandardError()).trimmed();
        return false;
    }
    return true;
}
}

WindowSettings::WindowSettings(QObject *parent) : QObject(parent) {
    // Startup reconciliation belongs to the platform service, not page creation.
}

QVariantMap WindowSettings::state() const {
    const auto doc = read(path(QStringLiteral("window-appearance.json")));
    const auto defaults = doc.value(QStringLiteral("defaults")).toObject();
    const auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    const KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    const KConfigGroup decoration(config, QStringLiteral("org.kde.kdecoration2"));
    const QString hide = KOS::WindowAnimation::selection(config);
    const auto buttonsDoc = read(path(QStringLiteral("window-buttons.json")));
    const auto buttonsDefault = buttonsDoc.value(QStringLiteral("default")).toObject();
    bool customShadow = false;
    const QString shadow = shadowLevel(defaults.value(QStringLiteral("shadow")).toObject(), customShadow);
    const QString buttonGlyphMode = buttonsDefault.value(QStringLiteral("glyphMode")).toString(QStringLiteral("always"));
    QStringList buttonExclusions;
    const auto buttonApps = buttonsDoc.value(QStringLiteral("apps")).toObject();
    for (auto it = buttonApps.constBegin(); it != buttonApps.constEnd(); ++it) {
        const auto showButtons = it.value().toObject().value(QStringLiteral("showButtons"));
        if (showButtons.isBool() && !showButtons.toBool()) buttonExclusions.append(it.key());
    }
    buttonExclusions.sort(Qt::CaseSensitive);
    const auto rulesDoc = read(dataPath(QStringLiteral("window-buttons-rules.json")));
    QVariantList windowButtonRules;
    const auto rulesArray = rulesDoc.value(QStringLiteral("rules")).toArray();
    for (const auto &entry : rulesArray) {
        if (!entry.isObject()) continue;
        const auto ruleObj = entry.toObject();
        const auto match = ruleObj.value(QStringLiteral("match")).toObject();
        if (match.isEmpty()) continue;
        const QString rawClass = match.value(QStringLiteral("class")).toString();
        const QString primaryClass = rawClass.section(QLatin1Char(' '), 0, 0).trimmed();
        const QString title = match.value(QStringLiteral("title")).toString();
        const QString titleRegex = match.value(QStringLiteral("titleRegex")).toString();
        const QString role = match.value(QStringLiteral("role")).toString();
        const QString type = match.value(QStringLiteral("type")).toString();
        const bool hasWindowScope = !title.isEmpty() || !titleRegex.isEmpty() || !role.isEmpty();
        windowButtonRules.append(QVariantMap{
            {QStringLiteral("id"), ruleMatchKey(match)},
            {QStringLiteral("appClass"), primaryClass.isEmpty() ? rawClass : primaryClass},
            {QStringLiteral("title"), title.isEmpty() ? titleRegex : title},
            {QStringLiteral("role"), role},
            {QStringLiteral("type"), type},
            {QStringLiteral("scope"), hasWindowScope ? QStringLiteral("window") : QStringLiteral("app")},
            {QStringLiteral("canBroadenToApp"), hasWindowScope && !rawClass.isEmpty()},
            {QStringLiteral("overlayMode"), normalizedOverlayMode(ruleObj.value(QStringLiteral("overlayMode")).toString())},
        });
    }
    return {{"enabled", doc.value("enabled").toBool(true)},
            {"radius", defaults.value("corners").toObject().value("radius").toInt(20)},
            {"squareMaximized", defaults.value("states").toObject().value("maximized").toString() == QLatin1String("square")},
            {"shadowLevel", shadow},
            {"customShadow", customShadow},
            {"hideAnimation", hide},
            {"nativeGenieFallback", animation.readEntry("NativeGenieFallback", QString())},
            {"closeAnimation", animation.readEntry("CloseAnimation", QStringLiteral("scale"))},
            {"decoration", decoration.readEntry("library", QStringLiteral("org.kde.breeze"))},
            {"buttonGlyphMode", buttonGlyphMode},
            {"buttonExclusions", buttonExclusions},
            {"independentButtonBackground", buttonsDoc.value("independentButtonBackground").toBool(false)},
            {"windowButtonRules", windowButtonRules}};
}

bool WindowSettings::patchAppearance(const QString &section, const QJsonObject &values) {
    m_error.clear();
    const QString filename = path(QStringLiteral("window-appearance.json"));
    QDir().mkpath(QFileInfo(filename).absolutePath());
    QLockFile lock(filename + QStringLiteral(".lock"));
    if (!lock.tryLock(0)) { m_error = QStringLiteral("The configuration is being updated; please retry"); emit changed(); return false; }
    auto doc = read(filename, &m_error);
    if (!m_error.isEmpty()) { emit changed(); return false; }
    if (!doc.isEmpty() && doc.value("version").toInt() != 1 && doc.value("version").toInt() != 2) {
        m_error = QStringLiteral("Unsupported window configuration version"); emit changed(); return false;
    }
    if (doc.isEmpty()) doc.insert("version", 2);
    if (doc.contains("defaults") && !doc.value("defaults").isObject()) {
        m_error = QStringLiteral("defaults must be a configuration object"); emit changed(); return false;
    }
    const auto patch = [&values](QJsonObject &target) {
        for (auto it = values.begin(); it != values.end(); ++it) {
            if (it.value().isNull()) target.remove(it.key());
            else target.insert(it.key(), it.value());
        }
    };
    if (section.isEmpty()) patch(doc);
    else {
        auto defaults = doc.value("defaults").toObject();
        auto part = defaults.value(section).toObject();
        patch(part);
        defaults.insert(section, part);
        doc.insert("defaults", defaults);
    }
    doc.insert("revision", doc.value("revision").toInt() + 1);
    const bool saved = write(filename, doc, m_error);
    emit changed();
    return saved;
}
bool WindowSettings::setRadius(int radius) {
    if (radius < 0 || radius > 200) return false;
    return patchAppearance("corners", {{"radius", radius}});
}
bool WindowSettings::setShadowLevel(const QString &level) {
    if (level == QLatin1String("off"))
        return patchAppearance("shadow", {{"enabled", false}});
    for (const auto &preset : shadowPresets) {
        if (level != preset.id) continue;
        // KWin draws medium without these keys, so they are removed and the level keeps
        // following the built-in look.
        const bool builtIn = &preset == &mediumShadow;
        const auto value = [builtIn](double number) {
            return builtIn ? QJsonValue() : QJsonValue(number);
        };
        return patchAppearance("shadow", {{"enabled", true}, {"strength", value(preset.strength)},
            {"activeBlur", value(preset.activeBlur)}, {"inactiveBlur", value(preset.inactiveBlur)}});
    }
    return false;
}
bool WindowSettings::setSquareMaximized(bool enabled) {
    return patchAppearance("states",
        {{"maximized", enabled ? QStringLiteral("square") : QStringLiteral("inherit")}});
}
bool WindowSettings::setTakeover(bool enabled) {
    m_error.clear();
    const QString filename = path(QStringLiteral("window-integration.json"));
    QDir().mkpath(QFileInfo(filename).absolutePath());
    QLockFile lock(filename + QStringLiteral(".lock"));
    if (!lock.tryLock(0)) { m_error = QStringLiteral("Window takeover settings are being updated; please retry"); emit changed(); return false; }
    auto integration = read(filename, &m_error);
    if (!m_error.isEmpty()) { emit changed(); return false; }
    auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    KConfigGroup decoration(config, QStringLiteral("org.kde.kdecoration2"));
    const QString selected = decoration.readEntry("library", QStringLiteral("org.kde.breeze"));
    if (!integration.contains("originalDecoration")
        || (enabled && !state().value("enabled").toBool() && selected != "kos_decoration")) {
        QString original = decoration.readEntry("library", QStringLiteral("org.kde.breeze"));
        if (original == "kos_decoration") original = QStringLiteral("org.kde.breeze");
        integration.insert("originalDecoration", original);
        integration.insert("originalTheme", decoration.readEntry("theme", QString()));
        if (!write(filename, integration, m_error)) { emit changed(); return false; }
    }
    const auto previous = state();
    const bool gtkWasEnabled = previous.value("enabled").toBool()
        && selected == QLatin1String("kos_decoration");
    const QString glyphMode = previous.value("buttonGlyphMode").toString();
    if (!syncGtkControls(enabled, glyphMode, m_error)) { emit changed(); return false; }
    if (!patchAppearance({}, {{"enabled", enabled}})) {
        QString ignored;
        syncGtkControls(gtkWasEnabled, glyphMode, ignored);
        return false;
    }
    if (enabled || selected == "kos_decoration") {
        decoration.writeEntry("library", enabled ? QStringLiteral("kos_decoration")
            : integration.value("originalDecoration").toString(QStringLiteral("org.kde.breeze")));
        if (!enabled) decoration.writeEntry("theme", integration.value("originalTheme").toString());
    }
    KConfigGroup plugins(config, QStringLiteral("Plugins"));
    // Keep Bridge resident: its buttons are required until KWin switches away
    // from KOS decoration on the next login. JSON disables only its appearance.
    plugins.writeEntry("kos_bridgeEnabled", true);
    if (!config->sync()) { m_error = QStringLiteral("Could not save the KWin configuration"); emit changed(); return false; }
    emit changed();
    return true;
}
bool WindowSettings::requestAnimation(const QString &kind, const QString &style) {
    if (m_animationBusy) return false;
    if ((kind != "hide" && kind != "close") || (kind == "hide"
        ? style != "none" && style != "scale" && style != "genie"
        : style != "none" && style != "scale" && style != "fade")) return false;
    m_animationBusy = true;
    m_error.clear();
    emit changed();
    new KOS::WindowAnimation::AnimationTask(this, [kind, style] {
        // The synchronous entry point is also used by the CLI; keep all of its
        // configuration and D-Bus objects on this worker's thread.
        WindowSettings worker;
        const bool saved = worker.setAnimation(kind, style);
        return KOS::WindowAnimation::AnimationTask::Result{saved, worker.error()};
    }, [this](const auto &result) {
        m_animationBusy = false;
        m_error = result.second;
        emit changed();
    });
    return true;
}

bool WindowSettings::setAnimation(const QString &kind, const QString &style) {
    const bool close = kind == "close";
    if ((!close && kind != "hide") || (close
        ? style != "none" && style != "fade" && style != "scale"
        : style != "none" && style != "scale" && style != "genie")) return false;
    m_error.clear();
    if (!close) {
        const bool saved = KOS::WindowAnimation::apply(style, m_error);
        emit changed();
        return saved;
    }
    QLockFile lock(KOS::WindowAnimation::lockPath());
    if (!lock.tryLock(3000)) { m_error = QStringLiteral("The configuration is being updated; please retry"); emit changed(); return false; }
    auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    animation.writeEntry(close ? "CloseAnimation" : "HideAnimation", style);
    const bool saved = config->sync();
    if (!saved) m_error = QStringLiteral("Could not save the animation configuration");
    else reconfigure(QStringLiteral("kos_dock_window_animation"));
    emit changed();
    return saved;
}
bool WindowSettings::setButtonGlyphMode(const QString &mode) {
    if (mode != QLatin1String("always") && mode != QLatin1String("hover")) return false;
    m_error.clear();
    const QString filename = path(QStringLiteral("window-buttons.json"));
    QDir().mkpath(QFileInfo(filename).absolutePath());
    // Serialize the shared switch and icon mode: otherwise a concurrent mode
    // update could restore GTK just as takeover is being enabled.
    QLockFile integrationLock(path(QStringLiteral("window-integration.json.lock")));
    if (!integrationLock.tryLock(0)) {
        m_error = QStringLiteral("Window takeover settings are being updated; please retry");
        emit changed();
        return false;
    }
    QLockFile lock(filename + QStringLiteral(".lock"));
    if (!lock.tryLock(0)) {
        m_error = QStringLiteral("The configuration is being updated; please retry");
        emit changed();
        return false;
    }
    auto doc = read(filename, &m_error);
    if (!m_error.isEmpty()) { emit changed(); return false; }
    auto defaultObj = doc.value(QStringLiteral("default")).toObject();
    const auto current = state();
    const bool gtkEnabled = current.value("enabled").toBool()
        && current.value("decoration").toString() == QLatin1String("kos_decoration");
    if (!syncGtkControls(gtkEnabled, mode, m_error)) { emit changed(); return false; }
    defaultObj.insert(QStringLiteral("glyphMode"), mode);
    doc.insert(QStringLiteral("default"), defaultObj);
    const bool saved = write(filename, doc, m_error);
    if (!saved) {
        QString ignored;
        syncGtkControls(gtkEnabled, current.value("buttonGlyphMode").toString(), ignored);
    }
    if (saved) reconfigure(QStringLiteral("kos_bridge"));
    emit changed();
    return saved;
}
bool WindowSettings::setButtonExclusion(const QString &appClass, bool excluded) {
    m_error.clear();
    const QString klass = appClass.trimmed();
    if (klass.isEmpty()) {
        m_error = QStringLiteral("Application class cannot be empty");
        emit changed();
        return false;
    }
    const QString filename = path(QStringLiteral("window-buttons.json"));
    QDir().mkpath(QFileInfo(filename).absolutePath());
    QLockFile lock(filename + QStringLiteral(".lock"));
    if (!lock.tryLock(0)) {
        m_error = QStringLiteral("The configuration is being updated; please retry");
        emit changed();
        return false;
    }
    auto doc = read(filename, &m_error);
    if (!m_error.isEmpty()) { emit changed(); return false; }
    if (doc.contains(QStringLiteral("apps")) && !doc.value(QStringLiteral("apps")).isObject()) {
        m_error = QStringLiteral("apps must be a configuration object");
        emit changed();
        return false;
    }
    auto apps = doc.value(QStringLiteral("apps")).toObject();
    if (apps.contains(klass) && !apps.value(klass).isObject()) {
        m_error = QStringLiteral("Application button override is malformed");
        emit changed();
        return false;
    }
    auto app = apps.value(klass).toObject();
    const auto showButtons = app.value(QStringLiteral("showButtons"));
    if (!showButtons.isUndefined() && !showButtons.isBool()) {
        m_error = QStringLiteral("Application button override is malformed");
        emit changed();
        return false;
    }
    if ((excluded && showButtons.isBool() && !showButtons.toBool())
        || (!excluded && (showButtons.isUndefined() || showButtons.toBool()))) {
        emit changed();
        return true;
    }
    if (excluded) app.insert(QStringLiteral("showButtons"), false);
    else app.remove(QStringLiteral("showButtons"));
    if (app.isEmpty()) apps.remove(klass);
    else apps.insert(klass, app);
    if (apps.isEmpty()) doc.remove(QStringLiteral("apps"));
    else doc.insert(QStringLiteral("apps"), apps);
    const bool saved = write(filename, doc, m_error);
    if (saved) reconfigure(QStringLiteral("kos_bridge"));
    emit changed();
    return saved;
}
bool WindowSettings::setIndependentButtonBackground(bool enabled) {
    m_error.clear();
    const QString filename = path(QStringLiteral("window-buttons.json"));
    QDir().mkpath(QFileInfo(filename).absolutePath());
    QLockFile lock(filename + QStringLiteral(".lock"));
    if (!lock.tryLock(0)) {
        m_error = QStringLiteral("The configuration is being updated; please retry");
        emit changed();
        return false;
    }
    auto doc = read(filename, &m_error);
    if (!m_error.isEmpty()) { emit changed(); return false; }
    // A global policy outside app rules; preserve all saved custom geometry.
    doc.insert(QStringLiteral("independentButtonBackground"), enabled);
    const bool saved = write(filename, doc, m_error);
    if (saved) reconfigure(QStringLiteral("kos_bridge"));
    emit changed();
    return saved;
}
bool WindowSettings::patchButtonRules(
    const std::function<bool(QJsonArray &rules, bool &shouldWrite)> &mutator) {
    m_error.clear();
    const QString filename = dataPath(QStringLiteral("window-buttons-rules.json"));
    QDir().mkpath(QFileInfo(filename).absolutePath());
    QLockFile lock(filename + QStringLiteral(".lock"));
    if (!lock.tryLock(100)) {
        m_error = QStringLiteral("The configuration is being updated; please retry");
        emit changed();
        return false;
    }
    auto doc = read(filename, &m_error);
    if (!m_error.isEmpty()) { emit changed(); return false; }
    auto rules = doc.value(QStringLiteral("rules")).toArray();
    bool shouldWrite = true;
    if (!mutator(rules, shouldWrite)) {
        emit changed();
        return false;
    }
    if (!shouldWrite) {
        emit changed();
        return true;
    }
    doc.insert(QStringLiteral("version"), 1);
    doc.insert(QStringLiteral("rules"), rules);
    const bool saved = write(filename, doc, m_error);
    if (saved) reconfigure(QStringLiteral("kos_bridge"));
    emit changed();
    return saved;
}
bool WindowSettings::setWindowButtonRuleMode(const QString &ruleId, const QString &mode) {
    if (mode != QLatin1String("cover")
        && mode != QLatin1String("transparent")
        && mode != QLatin1String("hidden")) {
        m_error = QStringLiteral("Unknown window button overlay mode");
        emit changed();
        return false;
    }
    return patchButtonRules([&](QJsonArray &rules, bool &) {
        for (int i = 0; i < rules.size(); ++i) {
            if (!rules[i].isObject()) continue;
            auto obj = rules[i].toObject();
            if (ruleMatchKey(obj.value(QStringLiteral("match")).toObject()) != ruleId) continue;
            if (mode == QLatin1String("cover")) obj.remove(QStringLiteral("overlayMode"));
            else obj.insert(QStringLiteral("overlayMode"), mode);
            rules[i] = obj;
            return true;
        }
        m_error = QStringLiteral("Window button rule no longer exists");
        return false;
    });
}
bool WindowSettings::setWindowButtonRuleScopeToApp(const QString &ruleId) {
    return patchButtonRules([&](QJsonArray &rules, bool &) {
        int sourceIndex = -1;
        QJsonObject updatedObj;
        QJsonObject targetMatch;
        for (int i = 0; i < rules.size(); ++i) {
            if (!rules[i].isObject()) continue;
            const auto obj = rules[i].toObject();
            const auto match = obj.value(QStringLiteral("match")).toObject();
            if (ruleMatchKey(match) != ruleId) continue;
            if (match.value(QStringLiteral("class")).toString().isEmpty()) {
                m_error = QStringLiteral("Rule has no application class");
                return false;
            }
            targetMatch.insert(QStringLiteral("class"), match.value(QStringLiteral("class")).toString());
            if (match.contains(QStringLiteral("type"))) {
                targetMatch.insert(QStringLiteral("type"), match.value(QStringLiteral("type")));
            }
            updatedObj = obj;
            updatedObj.insert(QStringLiteral("match"), targetMatch);
            sourceIndex = i;
            break;
        }
        if (sourceIndex < 0) {
            m_error = QStringLiteral("Window button rule no longer exists");
            return false;
        }
        const QString targetKey = ruleMatchKey(targetMatch);
        QJsonArray nextRules;
        for (int i = 0; i < rules.size(); ++i) {
            if (i == sourceIndex) {
                nextRules.append(updatedObj);
                continue;
            }
            if (rules[i].isObject()
                && ruleMatchKey(rules[i].toObject().value(QStringLiteral("match")).toObject()) == targetKey) {
                continue;
            }
            nextRules.append(rules[i]);
        }
        rules = nextRules;
        return true;
    });
}
bool WindowSettings::removeWindowButtonRule(const QString &ruleId) {
    return patchButtonRules([&](QJsonArray &rules, bool &shouldWrite) {
        QJsonArray nextRules;
        bool removed = false;
        for (const auto &entry : rules) {
            if (entry.isObject()
                && ruleMatchKey(entry.toObject().value(QStringLiteral("match")).toObject()) == ruleId) {
                removed = true;
                continue;
            }
            nextRules.append(entry);
        }
        if (!removed) {
            shouldWrite = false;
            return true;
        }
        rules = nextRules;
        return true;
    });
}
bool WindowSettings::installDefaults() {
    // PlatformServer reconciles Genie at startup. Installation may have just
    // replaced the effect binaries and must leave the current KWin alone.
    m_error.clear();
    QString error;
    const auto integration = read(path(QStringLiteral("window-integration.json")), &error);
    if (!error.isEmpty()) { m_error = error; return false; }
    // Never undo a saved opt-out on an upgrade or `kosctl start`.
    if (integration.contains("originalDecoration")) {
        QLockFile lock(path(QStringLiteral("window-integration.json.lock")));
        if (!lock.tryLock(0)) { m_error = QStringLiteral("Window takeover settings are being updated; please retry"); return false; }
        const auto current = state();
        return syncGtkControls(current.value("enabled").toBool()
            && current.value("decoration").toString() == QLatin1String("kos_decoration"),
            current.value("buttonGlyphMode").toString(), m_error);
    }
    return setTakeover(state().value("enabled").toBool());
}
bool WindowSettings::restoreAnimationDefaults() {
    m_error.clear();
    QLockFile lock(KOS::WindowAnimation::lockPath());
    if (!lock.tryLock(3000)) {
        m_error = QStringLiteral("The configuration is being updated; please retry");
        return false;
    }
    const auto config = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
    config->reparseConfiguration();
    const KConfigGroup animation(config, QStringLiteral("Effect-kos_dock_window_animation"));
    if (!animation.readEntry("NativeEffectsManaged", false)) return true;
    if (KOS::WindowAnimation::configure(config, QStringLiteral("none"))) return true;
    m_error = QStringLiteral("Could not restore the animation configuration");
    return false;
}
