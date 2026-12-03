#include "WindowSettings.h"
#include "../../../../platform/src/windowanimation/NativeGenie.h"
#include <QCoreApplication>
#include <QTemporaryDir>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <KSharedConfig>
#include <KConfigGroup>
#include <cstdlib>
#include <QProcess>
#include <QTextStream>
#include <QLockFile>
#define CHECK(x) do { if (!(x)) { qFatal("Failed line %d: %s", __LINE__, #x); } } while (false)
int main(int argc, char **argv) {
    if (argc == 2) {
        QCoreApplication app(argc, argv);
        WindowSettings settings;
        if (app.arguments()[1] == "--install-defaults") CHECK(settings.installDefaults());
        QTextStream(stdout) << QJsonDocument(QJsonObject::fromVariantMap(settings.state())).toJson(QJsonDocument::Compact);
        return 0;
    }
    QTemporaryDir temporary;
    CHECK(temporary.isValid());
    qputenv("XDG_CONFIG_HOME", temporary.path().toUtf8());
    qputenv("XDG_DATA_HOME", (temporary.path() + "/data").toUtf8());
    qputenv("GSETTINGS_BACKEND", "keyfile");
    qputenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent-kos-test-bus");
    QCoreApplication app(argc, argv);
    QDir().mkpath(temporary.path() + "/kos");
    QDir().mkpath(temporary.path() + "/gtk-3.0");
    const QString gtkCss = temporary.path() + "/gtk-3.0/gtk.css";
    { QFile file(gtkCss); CHECK(file.open(QIODevice::WriteOnly)); file.write("/* personal GTK style */\n"); }
    auto gtkStyle = [&]() { QFile file(gtkCss); CHECK(file.open(QIODevice::ReadOnly)); return file.readAll(); };
    const QString filename = temporary.path() + "/kos/window-appearance.json";
    auto put = [&](const QByteArray &bytes) { QFile f(filename); CHECK(f.open(QIODevice::WriteOnly)); CHECK(f.write(bytes)==bytes.size()); };
    auto get = [&]() { QFile f(filename); CHECK(f.open(QIODevice::ReadOnly)); return f.readAll(); };
    put(R"({"version":2,"revision":7,"extra":"keep","apps":{"demo":{"enabled":false}},"defaults":{"corners":{"radius":20,"extra":42},"states":{"fullscreen":"off","tiled":"square","extra":42}}})");
    WindowSettings settings;
    CHECK(settings.setRadius(28));
    CHECK(settings.setShadow(false));
    auto json=QJsonDocument::fromJson(get()).object();
    CHECK(json["extra"]=="keep"); CHECK(json["apps"].toObject().contains("demo"));
    CHECK(json["revision"].toInt()==9);
    CHECK(json["defaults"].toObject()["corners"].toObject()["extra"].toInt()==42);
    CHECK(settings.state()["radius"].toInt()==28);
    CHECK(!settings.state()["shadow"].toBool());
    CHECK(!settings.state()["squareMaximized"].toBool());
    CHECK(settings.setSquareMaximized(true));
    CHECK(settings.state()["squareMaximized"].toBool());
    json=QJsonDocument::fromJson(get()).object();
    const auto states=json["defaults"].toObject()["states"].toObject();
    CHECK(states["maximized"]=="square");
    CHECK(states["fullscreen"]=="off"); CHECK(states["tiled"]=="square");
    CHECK(states["extra"].toInt()==42);
    CHECK(settings.state()["radius"].toInt()==28);
    CHECK(!settings.state()["shadow"].toBool());
    CHECK(json["extra"]=="keep"); CHECK(json["apps"].toObject().contains("demo"));
    CHECK(settings.setSquareMaximized(false));
    CHECK(!settings.state()["squareMaximized"].toBool());
    CHECK(QJsonDocument::fromJson(get()).object()["defaults"].toObject()["states"].toObject()["maximized"]=="inherit");
    CHECK(settings.setSquareMaximized(true));
    auto config=KSharedConfig::openConfig("kwinrc");
    KConfigGroup decoration(config,"org.kde.kdecoration2");
    decoration.writeEntry("library", "third_party"); decoration.writeEntry("theme", "theme-a"); CHECK(config->sync());
    CHECK(settings.installDefaults());
    CHECK(settings.state()["decoration"]=="kos_decoration");
    CHECK(gtkStyle().contains("kos_native_controls"));
    CHECK(gtkStyle().contains("personal GTK style"));
    // Exercise the embedded installer, not a source-only mock. It must not
    // send Chromium/GTK originals to the opposite side of KOS overlays.
    for (const auto &version : {"3.0", "4.0"}) {
        QFile ini(temporary.path() + "/gtk-" + QString::fromLatin1(version) + "/settings.ini");
        CHECK(ini.open(QIODevice::ReadOnly));
        const auto lines = QString::fromUtf8(ini.readAll()).split('\n');
        bool found = false;
        for (const auto &line : lines) if (line.startsWith("gtk-decoration-layout=")) {
            found = true;
            const auto parts = line.section('=', 1).split(':');
            CHECK(parts.size() == 2);
            for (const auto &action : {"close", "minimize", "maximize"}) {
                CHECK(!parts[0].split(',').contains(QString::fromLatin1(action)));
                CHECK(parts[1].split(',').contains(QString::fromLatin1(action)));
            }
        }
        CHECK(found);
    }

    CHECK(settings.setButtonGlyphMode("hover"));
    CHECK(gtkStyle().contains("opacity: 0"));
    CHECK(settings.setButtonGlyphMode("always"));
    CHECK(!gtkStyle().contains("opacity: 0;"));
    CHECK(settings.setTakeover(false));
    CHECK(gtkStyle()=="/* personal GTK style */\n");
    CHECK(settings.state()["decoration"]=="third_party");
    CHECK(decoration.readEntry("theme", QString())=="theme-a");
    CHECK(settings.installDefaults()); // upgrade must preserve opt-out
    CHECK(!settings.state()["enabled"].toBool());
    CHECK(settings.setTakeover(true));
    CHECK(gtkStyle().contains("kos_native_controls"));
    // Repeated startup/upgrade sync keeps the choice and does not duplicate CSS.
    CHECK(settings.installDefaults());
    CHECK(gtkStyle().count("NextKde native GTK buttons: begin")==1);
    decoration.writeEntry("library", "changed_externally"); CHECK(config->sync());
    CHECK(settings.setTakeover(false));
    CHECK(settings.state()["decoration"]=="changed_externally");
    CHECK(gtkStyle()=="/* personal GTK style */\n");
    CHECK(settings.setAnimation("close", "fade"));
    CHECK(settings.setAnimation("hide", "none"));
    CHECK(settings.state()["closeAnimation"]=="fade");
    CHECK(settings.state()["hideAnimation"]=="none");
    // An offline upgrade must retain a usable animation, not silently turn off
    // the removed water-drop path. Genie intent is retained for later recovery.
    CHECK(settings.setAnimation("hide", "genie"));
    CHECK(settings.state()["hideAnimation"]=="genie");
    CHECK(!settings.state()["nativeGenieFallback"].toString().isEmpty());
    KConfigGroup offlineAnimation(config, "Effect-kos_dock_window_animation");
    CHECK(offlineAnimation.readEntry("HideAnimation", QString())=="scale");
    CHECK(settings.setAnimation("hide", "none"));

    KConfigGroup plugins(config, "Plugins");
    plugins.writeEntry("magiclampEnabled", false);
    plugins.writeEntry("squashEnabled", true);
    plugins.writeEntry("blurEnabled", true);
    CHECK(config->sync());
    CHECK(KOS::WindowAnimation::configure(config, "genie"));
    KConfigGroup animation(config, "Effect-kos_dock_window_animation");
    CHECK(KOS::WindowAnimation::selection(config)=="genie");
    CHECK(animation.readEntry("HideAnimation", QString())=="none");
    CHECK(plugins.readEntry("magiclampEnabled", false));
    CHECK(!plugins.readEntry("squashEnabled", true));
    CHECK(plugins.readEntry("blurEnabled", false));
    CHECK(KOS::WindowAnimation::configure(config, "scale"));
    CHECK(!plugins.readEntry("magiclampEnabled", true));
    CHECK(animation.readEntry("HideAnimation", QString())=="scale");
    CHECK(KOS::WindowAnimation::configure(config, "none"));
    CHECK(!plugins.readEntry("magiclampEnabled", true));
    CHECK(plugins.readEntry("squashEnabled", false));
    CHECK(!animation.hasKey("NativeEffectsManaged"));
    // Missing keys must restore the compositor's default, not a guessed false.
    plugins.deleteEntry("magiclampEnabled");
    plugins.deleteEntry("squashEnabled");
    CHECK(config->sync());
    CHECK(KOS::WindowAnimation::configure(config, "genie"));
    CHECK(KOS::WindowAnimation::configure(config, "none"));
    CHECK(!plugins.hasKey("magiclampEnabled"));
    CHECK(!plugins.hasKey("squashEnabled"));
    CHECK(settings.state()["buttonGlyphMode"]=="always");
    CHECK(settings.setButtonGlyphMode("hover"));
    CHECK(settings.state()["buttonGlyphMode"]=="hover");
    CHECK(!settings.setButtonGlyphMode("invalid"));
    CHECK(settings.state()["buttonGlyphMode"]=="hover");
    QProcess reopened;
    reopened.start(QCoreApplication::applicationFilePath(), {"--install-defaults"});
    CHECK(reopened.waitForFinished(5000)); CHECK(reopened.exitCode()==0);
    const auto persisted=QJsonDocument::fromJson(reopened.readAllStandardOutput()).object();
    CHECK(persisted["hideAnimation"]=="none"); CHECK(persisted["closeAnimation"]=="fade");
    CHECK(persisted["buttonGlyphMode"]=="hover");
    CHECK(persisted["radius"].toInt()==28); CHECK(!persisted["shadow"].toBool());
    CHECK(persisted["squareMaximized"].toBool());
    CHECK(!persisted["enabled"].toBool()); CHECK(persisted["decoration"]=="changed_externally");
    const auto saved=get();
    CHECK(!settings.setRadius(-1)); CHECK(!settings.setRadius(201)); CHECK(get()==saved);
    { QLockFile lock(filename+".lock"); CHECK(lock.tryLock(0)); CHECK(!settings.setShadow(true)); CHECK(get()==saved); }
    { QLockFile lock(filename+".lock"); CHECK(lock.tryLock(0)); CHECK(!settings.setSquareMaximized(false)); CHECK(get()==saved); }
    CHECK(!settings.setAnimation("close", "genie"));
    CHECK(settings.state()["closeAnimation"]=="fade");
    put("malformed"); CHECK(!settings.setRadius(12)); CHECK(get()=="malformed");
    CHECK(!settings.setSquareMaximized(true)); CHECK(get()=="malformed");
    put(R"({"version":1,"defaults":{"stroke":{"width":1}}})");
    CHECK(settings.setRadius(8)); json=QJsonDocument::fromJson(get()).object();
    CHECK(json["version"].toInt()==1);
    CHECK(json["defaults"].toObject()["stroke"].toObject()["width"].toInt()==1);
    const auto beforeGtkFailure = get();
    const QString managedCss = temporary.path() + "/managed.css";
    { QFile file(managedCss); CHECK(file.open(QIODevice::WriteOnly)); file.write("managed externally"); }
    CHECK(QFile::remove(gtkCss));
    CHECK(QFile::link(managedCss, gtkCss));
    CHECK(!settings.setTakeover(true));
    CHECK(get()==beforeGtkFailure);
    CHECK(gtkStyle()=="managed externally");

    const QString buttonsFilename = temporary.path() + "/kos/window-buttons.json";
    auto putButtons = [&](const QByteArray &bytes) { QFile f(buttonsFilename); CHECK(f.open(QIODevice::WriteOnly)); CHECK(f.write(bytes)==bytes.size()); };
    auto getButtons = [&]() { QFile f(buttonsFilename); CHECK(f.open(QIODevice::ReadOnly)); return f.readAll(); };
    putButtons(R"({"default":{"glyphMode":"hover","background":"dark"},"extra":"keep","apps":{"keep.enabled":{"showButtons":true,"background":"dark"},"md.obsidian.Obsidian":{"showButtons":false,"background":"light"}},"rules":[{"match":{"class":"qq"},"showButtons":true}]})");
    CHECK(settings.state()["buttonExclusions"].toStringList()==QStringList{"md.obsidian.Obsidian"});
    CHECK(settings.setButtonExclusion(" firefox ", true));
    CHECK(settings.state()["buttonExclusions"].toStringList()==QStringList({"firefox", "md.obsidian.Obsidian"}));
    auto buttonsJson=QJsonDocument::fromJson(getButtons()).object();
    CHECK(buttonsJson["extra"]=="keep");
    CHECK(buttonsJson["default"].toObject()["glyphMode"]=="hover");
    CHECK(buttonsJson["default"].toObject()["background"]=="dark");
    CHECK(buttonsJson["apps"].toObject()["md.obsidian.Obsidian"].toObject()["background"]=="light");
    CHECK(buttonsJson["rules"].toArray().size()==1);
    const auto afterFirefoxAdd=getButtons();
    CHECK(settings.setButtonExclusion("firefox", true));
    CHECK(getButtons()==afterFirefoxAdd);
    CHECK(settings.setButtonExclusion("md.obsidian.Obsidian", false));
    buttonsJson=QJsonDocument::fromJson(getButtons()).object();
    CHECK(!buttonsJson["apps"].toObject()["md.obsidian.Obsidian"].toObject().contains("showButtons"));
    CHECK(buttonsJson["apps"].toObject()["md.obsidian.Obsidian"].toObject()["background"]=="light");
    CHECK(settings.state()["buttonExclusions"].toStringList()==QStringList{"firefox"});
    const auto afterObsidianRemove=getButtons();
    CHECK(settings.setButtonExclusion("md.obsidian.Obsidian", false));
    CHECK(getButtons()==afterObsidianRemove);
    CHECK(settings.setButtonExclusion("keep.enabled", false));
    CHECK(getButtons()==afterObsidianRemove);
    CHECK(settings.setButtonExclusion("keep.enabled", true));
    CHECK(settings.setButtonExclusion("keep.enabled", false));
    buttonsJson=QJsonDocument::fromJson(getButtons()).object();
    CHECK(!buttonsJson["apps"].toObject()["keep.enabled"].toObject().contains("showButtons"));
    CHECK(buttonsJson["apps"].toObject()["keep.enabled"].toObject()["background"]=="dark");
    CHECK(settings.setButtonExclusion("firefox", false));
    buttonsJson=QJsonDocument::fromJson(getButtons()).object();
    CHECK(!buttonsJson["apps"].toObject().contains("firefox"));
    CHECK(settings.setButtonExclusion("firefox", true));
    CHECK(settings.setButtonExclusion("firefox", false));
    const auto beforeInvalidButtons=getButtons();
    CHECK(!settings.setButtonExclusion("   ", true));
    CHECK(!settings.error().isEmpty());
    CHECK(getButtons()==beforeInvalidButtons);
    { QLockFile lock(buttonsFilename+".lock"); CHECK(lock.tryLock(0)); CHECK(!settings.setButtonExclusion("firefox", true)); CHECK(getButtons()==beforeInvalidButtons); }
    putButtons("malformed"); CHECK(!settings.setButtonExclusion("firefox", true)); CHECK(getButtons()=="malformed");
    putButtons(R"({"apps":[]})"); CHECK(!settings.setButtonExclusion("firefox", true)); CHECK(getButtons()==R"({"apps":[]})");
    putButtons(R"({"apps":{"firefox":true}})"); CHECK(!settings.setButtonExclusion("firefox", true)); CHECK(getButtons()==R"({"apps":{"firefox":true}})");
    putButtons(R"({"apps":{"firefox":{"showButtons":"false"}}})"); CHECK(!settings.setButtonExclusion("firefox", true)); CHECK(getButtons()==R"({"apps":{"firefox":{"showButtons":"false"}}})");

    putButtons(R"({"extra":42,"default":{"buttonSize":30},"apps":{"demo":{"buttonSize":24}},"rules":[{"match":{"class":"demo"},"buttonSize":26}]})");
    CHECK(!settings.state()["independentButtonBackground"].toBool());
    CHECK(settings.setIndependentButtonBackground(true));
    CHECK(settings.state()["independentButtonBackground"].toBool());
    const auto coverDoc = QJsonDocument::fromJson(getButtons()).object();
    CHECK(coverDoc["extra"].toInt() == 42);
    CHECK(coverDoc["default"].toObject()["buttonSize"].toInt() == 30);
    CHECK(coverDoc["apps"].toObject()["demo"].toObject()["buttonSize"].toInt() == 24);
    CHECK(coverDoc["rules"].isArray());
    WindowSettings reread;
    CHECK(reread.state()["independentButtonBackground"].toBool());
    CHECK(settings.setIndependentButtonBackground(false));
    CHECK(!settings.state()["independentButtonBackground"].toBool());
    const auto beforeCoverFailure = getButtons();
    { QLockFile lock(buttonsFilename + ".lock"); CHECK(lock.tryLock(0)); CHECK(!settings.setIndependentButtonBackground(true)); }
    CHECK(getButtons() == beforeCoverFailure);
    putButtons("malformed");
    CHECK(!settings.setIndependentButtonBackground(true));
    CHECK(getButtons() == "malformed");

    // Button position (right = Windows default, left = macOS top-left):
    // updates window-buttons.json default.position and kwinrc decoration buttons.
    QFile::remove(gtkCss);
    putButtons(R"({"default":{"glyphMode":"hover","background":"dark"}})");
    CHECK(settings.state()["buttonPosition"].toString() == "right");
    CHECK(!settings.setButtonPosition("center"));
    CHECK(settings.setButtonPosition("left"));
    CHECK(settings.state()["buttonPosition"].toString() == "left");
    {
        const auto doc = QJsonDocument::fromJson(getButtons()).object();
        CHECK(doc["default"].toObject()["position"].toString() == "left");
        CHECK(doc["default"].toObject()["glyphMode"].toString() == "hover");
        auto kwin = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
        kwin->reparseConfiguration();
        const KConfigGroup dec(kwin, QStringLiteral("org.kde.kdecoration2"));
        CHECK(dec.readEntry("CustomButtonPositions", false));
        CHECK(dec.readEntry("ButtonsOnLeft", QString()) == "XIA");
        CHECK(dec.readEntry("ButtonsOnRight", QString()).isEmpty());
    }
    CHECK(settings.setButtonPosition("right"));
    CHECK(settings.state()["buttonPosition"].toString() == "right");
    {
        const auto doc = QJsonDocument::fromJson(getButtons()).object();
        CHECK(doc["default"].toObject()["position"].toString() == "right");
        auto kwin = KSharedConfig::openConfig(QStringLiteral("kwinrc"));
        kwin->reparseConfiguration();
        const KConfigGroup dec(kwin, QStringLiteral("org.kde.kdecoration2"));
        CHECK(dec.readEntry("CustomButtonPositions", false));
        CHECK(dec.readEntry("ButtonsOnLeft", QString()).isEmpty());
        CHECK(dec.readEntry("ButtonsOnRight", QString()) == "IAX");
    }
    const auto beforePosFailure = getButtons();
    { QLockFile lock(buttonsFilename + ".lock"); CHECK(lock.tryLock(0)); CHECK(!settings.setButtonPosition("left")); }
    CHECK(getButtons() == beforePosFailure);
    putButtons("malformed");
    CHECK(!settings.setButtonPosition("left"));
    CHECK(getButtons() == "malformed");

    const QString rulesFilename = temporary.path() + "/data/kos/window-buttons-rules.json";
    auto putRules = [&](const QByteArray &bytes) {
        QDir().mkpath(temporary.path() + "/data/kos");
        QFile f(rulesFilename);
        CHECK(f.open(QIODevice::WriteOnly));
        CHECK(f.write(bytes) == bytes.size());
    };
    auto getRules = [&]() { QFile f(rulesFilename); CHECK(f.open(QIODevice::ReadOnly)); return f.readAll(); };
    putRules(R"({"version":1,"rules":[
        {"match":{"class":"wechat wechat","title":"朋友圈","type":"normal"},"overlayMode":"transparent","offset":[24,18]},
        {"match":{"class":"wechat wechat","type":"normal"},"offset":[12,12]},
        {"match":{"class":"obsidian","type":"normal"},"overlayMode":"hidden"}
    ]})");
    auto rulesList = settings.state()["windowButtonRules"].toList();
    CHECK(rulesList.size() == 3);
    const auto firstRule = rulesList[0].toMap();
    const auto thirdRule = rulesList[2].toMap();
    CHECK(firstRule["appClass"].toString() == "wechat");
    CHECK(firstRule["scope"].toString() == "window");
    CHECK(firstRule["canBroadenToApp"].toBool());
    CHECK(firstRule["overlayMode"].toString() == "transparent");
    CHECK(thirdRule["scope"].toString() == "app");
    CHECK(!thirdRule["canBroadenToApp"].toBool());
    CHECK(thirdRule["overlayMode"].toString() == "hidden");

    const QString firstId = firstRule["id"].toString();
    const QString thirdId = thirdRule["id"].toString();
    CHECK(!settings.setWindowButtonRuleMode(firstId, "bogus"));
    CHECK(!settings.setWindowButtonRuleMode(firstId, "auto"));
    CHECK(settings.setWindowButtonRuleMode(firstId, "cover"));
    CHECK(settings.state()["windowButtonRules"].toList()[0].toMap()["overlayMode"].toString() == "cover");
    CHECK(settings.setWindowButtonRuleMode(firstId, "hidden"));
    CHECK(settings.state()["windowButtonRules"].toList()[0].toMap()["overlayMode"].toString() == "hidden");
    CHECK(settings.setWindowButtonRuleMode(firstId, "cover"));
    CHECK(settings.state()["windowButtonRules"].toList()[0].toMap()["overlayMode"].toString() == "cover");

    // Broadening merges over an existing app-wide rule for the same class/type without duplicating it.
    CHECK(settings.setWindowButtonRuleScopeToApp(firstId));
    rulesList = settings.state()["windowButtonRules"].toList();
    CHECK(rulesList.size() == 2);
    CHECK(rulesList[0].toMap()["scope"].toString() == "app");
    CHECK(!rulesList[0].toMap()["canBroadenToApp"].toBool());
    const QString broadenedId = rulesList[0].toMap()["id"].toString();

    CHECK(settings.removeWindowButtonRule(thirdId));
    rulesList = settings.state()["windowButtonRules"].toList();
    CHECK(rulesList.size() == 1);
    CHECK(rulesList[0].toMap()["id"].toString() == broadenedId);

    const auto beforeRuleFailure = getRules();
    { QLockFile lock(rulesFilename + ".lock"); CHECK(lock.tryLock(0)); CHECK(!settings.removeWindowButtonRule(broadenedId)); }
    CHECK(getRules() == beforeRuleFailure);

    // Immersive window: defaults, clamping and persistence in the integration
    // document (the same file the compositor reads).
    CHECK(!settings.state()["contentAdaptiveTitlebar"].toBool());
    CHECK(!settings.state()["contentAdaptivePanel"].toBool());
    CHECK(settings.state()["adaptivePanelSegments"].toInt() == 320);
    CHECK(settings.state()["adaptivePanelFps"].toInt() == 60);
    CHECK(settings.setContentAdaptiveTitlebar(true));
    CHECK(settings.state()["contentAdaptiveTitlebar"].toBool());
    CHECK(settings.setContentAdaptivePanel(true));
    CHECK(settings.state()["contentAdaptivePanel"].toBool());
    CHECK(settings.setAdaptivePanelSegments(4));
    CHECK(settings.state()["adaptivePanelSegments"].toInt() == 16);
    CHECK(settings.setAdaptivePanelSegments(4096));
    CHECK(settings.state()["adaptivePanelSegments"].toInt() == 320);
    CHECK(settings.setAdaptivePanelFps(0));
    CHECK(settings.state()["adaptivePanelFps"].toInt() == 1);
    CHECK(settings.setAdaptivePanelFps(120));
    CHECK(settings.state()["adaptivePanelFps"].toInt() == 60);
    const QString integrationFilename = temporary.path() + "/kos/window-integration.json";
    {
        QFile file(integrationFilename);
        CHECK(file.open(QIODevice::ReadOnly));
        const auto integration = QJsonDocument::fromJson(file.readAll()).object();
        CHECK(integration["contentAdaptiveTitlebar"].toBool());
        CHECK(integration["contentAdaptivePanel"].toBool());
        CHECK(integration["adaptivePanelSegments"].toInt() == 320);
    }
    // A concurrent writer wins: the locked file must not be rewritten.
    {
        QLockFile lock(integrationFilename + ".lock");
        CHECK(lock.tryLock(0));
        CHECK(!settings.setContentAdaptivePanel(false));
    }
    CHECK(settings.state()["contentAdaptivePanel"].toBool());
    qInfo("Window settings configuration checks passed");
}
