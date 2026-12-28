#include "DesktopTypography.h"
#include "FontSettings.h"
#include "TextPixelSnap.h"

#include <KConfig>
#include <KConfigGroup>
#include <QDBusConnection>
#include <QDir>
#include <QFile>

#include <cmath>
#include <QFileInfo>
#include <QFontInfo>
#include <QGuiApplication>
#include <QImage>
#include <QMap>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QScopeGuard>
#include <QScopedPointer>
#include <QTemporaryDir>
#include <QTest>
#include <QtQml/qqmlextensionplugin.h>

Q_IMPORT_QML_PLUGIN(Kos_DemoPlugin)

static QQuickItem *visualItem(QQuickItem *root, const QString &name)
{
    if (root->objectName() == name) return root;
    for (auto *child : root->childItems())
        if (auto *found = visualItem(child, name)) return found;
    return nullptr;
}

class DesktopFontBridge : public QObject {
    Q_OBJECT
public:
    QString family;
    Q_INVOKABLE void appearanceSnapshot()
    {
        emit appearanceSnapshotChanged({{"desktopFontAvailable", true},
            {"desktopFontFamily", family}, {"systemFontFamily", "Noto Sans"}});
    }
    Q_INVOKABLE void updateDesktopFontFamily(const QString &value)
    {
        QTimer::singleShot(10, this, [this, value] { family = value; appearanceSnapshot(); });
    }
signals:
    void appearanceSnapshotChanged(const QVariantMap &state);
    void desktopFontSnapshotReceived(const QVariantMap &state);
};

class FontsTest : public QObject {
    Q_OBJECT
    int refreshCount = 0;
public slots:
    void fontRefreshReceived() { ++refreshCount; }
private slots:
    void initTestCase()
    {
        // Listen on CTest's private bus: save must delegate to KDE's real
        // refresh path, not merely make our own UI appear up to date.
        QVERIFY(QDBusConnection::sessionBus().connect(QString(), QStringLiteral("/KDEPlatformTheme"),
            QStringLiteral("org.kde.KDEPlatformTheme"), QStringLiteral("refreshFonts"),
            this, SLOT(fontRefreshReceived())));
        KConfig config(QStringLiteral("kdeglobals"));
        KConfigGroup(&config, "General").writeEntry("NextKdeUnknownFontOption", "preserve-me");
        QVERIFY(config.sync());
    }

    void settingsTextUsesPlatformRasterization()
    {
        const QFont originalFont = qGuiApp->font();
        const auto originalRenderer = QQuickWindow::textRenderType();
        const auto restore = qScopeGuard([&] {
            qGuiApp->setFont(originalFont);
            QQuickWindow::setTextRenderType(originalRenderer);
        });
        QFont desktopFont = originalFont;
        desktopFont.setHintingPreference(QFont::PreferVerticalHinting);
        qGuiApp->setFont(desktopFont);
        QQmlEngine engine;
        QQuickWindow::setTextRenderType(QQuickWindow::QtTextRendering);
        Kos::App::applyDesktopTypography(*qGuiApp, engine);

        QQmlComponent component(&engine);
        component.setData(R"(
            import QtQuick.Controls
            Label { text: "Settings" }
        )", QUrl());
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> label(component.create());
        QVERIFY2(label, qPrintable(component.errorString()));
        QCOMPARE(QQuickWindow::textRenderType(), QQuickWindow::NativeTextRendering);
        QCOMPARE(label->property("renderType").toInt(), int(QQuickWindow::NativeTextRendering));
        QCOMPARE(qGuiApp->font().hintingPreference(), desktopFont.hintingPreference());
    }

    void nativeTextAlignsToDevicePixels()
    {
        QQmlEngine engine;
        QQmlComponent component(&engine);
        component.setData(R"(
            import QtQuick
            Item {
                objectName: "host"
                x: 0.5
                y: 0.4
                Text {
                    objectName: "label"
                    text: "官方网站"
                    font.pixelSize: 12
                }
                Item {
                    objectName: "scaled"
                    scale: 1.25
                    Text {
                        objectName: "scaledLabel"
                        x: 0.4
                        y: 1.6
                        text: "官方网站"
                    }
                }
            }
        )", QUrl());
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QQuickWindow window;
        window.resize(220, 140);
        QScopedPointer<QObject> root(component.create());
        auto *host = qobject_cast<QQuickItem *>(root.data());
        QVERIFY2(host, qPrintable(component.errorString()));
        host->setParentItem(window.contentItem());
        auto *label = host->findChild<QQuickItem *>(QStringLiteral("label"));
        auto *scaledLabel = host->findChild<QQuickItem *>(QStringLiteral("scaledLabel"));
        QVERIFY(label);
        QVERIFY(scaledLabel);

        const qreal dpr = window.effectiveDevicePixelRatio();
        const auto aligned = [dpr](QQuickItem *item) {
            const QPointF scene = item->mapToScene(QPointF(0, 0));
            return qAbs(scene.x() * dpr - std::round(scene.x() * dpr)) < 0.02
                && qAbs(scene.y() * dpr - std::round(scene.y() * dpr)) < 0.02;
        };
        const auto nearLayout = [](QPointF scene, QPointF layout) {
            return qAbs(scene.x() - layout.x()) < 0.51 && qAbs(scene.y() - layout.y()) < 0.51;
        };

        Kos::App::snapTextToDevicePixels(&window);
        QVERIFY(aligned(label));
        auto *snap = label->findChild<QObject *>(
            QStringLiteral("kosDevicePixelSnap"), Qt::FindDirectChildrenOnly);
        QVERIFY(snap);
        QVERIFY(nearLayout(label->mapToScene(QPointF(0, 0)), QPointF(0.5, 0.4)));
        QVERIFY(!scaledLabel->findChild<QObject *>(QStringLiteral("kosDevicePixelSnap"), Qt::FindDirectChildrenOnly));

        // Scaled or rotated text renders through Qt's distance field and must
        // not keep an old device-grid translation.
        label->setRotation(15);
        Kos::App::snapTextToDevicePixels(&window);
        QCOMPARE(snap->property("x").toDouble(), 0.0);
        QCOMPARE(snap->property("y").toDouble(), 0.0);
        label->setRotation(0);
        Kos::App::snapTextToDevicePixels(&window);
        QVERIFY(aligned(label));

        host->setX(2.25);
        host->setY(4.75);
        Kos::App::snapTextToDevicePixels(&window);
        QVERIFY(aligned(label));
        QVERIFY(nearLayout(label->mapToScene(QPointF(0, 0)), QPointF(2.25, 4.75)));
        QVERIFY(!scaledLabel->findChild<QObject *>(QStringLiteral("kosDevicePixelSnap"), Qt::FindDirectChildrenOnly));

        const QPointF landed(std::round(8 * dpr) / dpr, std::round(10 * dpr) / dpr);
        host->setX(landed.x());
        host->setY(landed.y());
        Kos::App::snapTextToDevicePixels(&window);
        const QPointF settled = label->mapToScene(QPointF(0, 0));
        QVERIFY(qAbs(settled.x() - landed.x()) < 0.02);
        QVERIFY(qAbs(settled.y() - landed.y()) < 0.02);
    }

    void sharedTextFollowsProcessRenderer_data()
    {
        QTest::addColumn<int>("renderer");
        QTest::newRow("distance-field") << int(QQuickWindow::QtTextRendering);
        QTest::newRow("native") << int(QQuickWindow::NativeTextRendering);
    }

    void sharedTextFollowsProcessRenderer()
    {
        QFETCH(int, renderer);
        const auto originalRenderer = QQuickWindow::textRenderType();
        const auto restore = qScopeGuard([originalRenderer] {
            QQuickWindow::setTextRenderType(originalRenderer);
        });

        QQmlEngine engine;
        Kos::App::initializePlasmaTheme(engine);
        QQmlComponent component(&engine);
        component.setData(R"(
            import QtQuick
            import Kos.Demo as Demo

            Item {
                Demo.SettingsTextField {
                    objectName: "editor"
                    text: "Settings"
                }
            }
        )", QUrl());
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QQuickWindow::setTextRenderType(static_cast<QQuickWindow::TextRenderType>(renderer));
        QScopedPointer<QObject> fixture(component.create());
        auto *container = qobject_cast<QQuickItem *>(fixture.data());
        QVERIFY2(container, qPrintable(component.errorString()));
        auto *editor = visualItem(container, QStringLiteral("editor"));
        QVERIFY(editor);
        const int transformedRenderer = renderer == QQuickWindow::NativeTextRendering
            ? int(QQuickWindow::QtTextRendering) : renderer;

        QCOMPARE(editor->property("renderType").toInt(), renderer);
        container->setScale(0.9);
        QCOMPARE(editor->property("renderType").toInt(), transformedRenderer);
        container->setScale(1);
        QCOMPARE(editor->property("renderType").toInt(), renderer);
        editor->setRotation(15);
        QCOMPARE(editor->property("renderType").toInt(), transformedRenderer);
        editor->setRotation(0);
        QCOMPARE(editor->property("renderType").toInt(), renderer);
    }

    void explicitTransformsUseDistanceFieldRendering()
    {
        const auto originalRenderer = QQuickWindow::textRenderType();
        const auto restore = qScopeGuard([originalRenderer] {
            QQuickWindow::setTextRenderType(originalRenderer);
        });

        QQmlEngine engine;
        QQmlComponent component(&engine);
        component.setData(R"(
            import QtQuick
            import Kos.Demo as Demo

            Item {
                property Item editorItem: editor
                property QtObject scaleTransform: scaleObject
                property QtObject rotationTransform: rotationObject

                Demo.SettingsTextField {
                    id: editor
                    objectName: "editor"
                    text: "Settings"
                    transform: [
                        Scale { id: scaleObject; xScale: 1; yScale: 1 },
                        Rotation { id: rotationObject; angle: 0 }
                    ]
                }
            }
        )", QUrl());
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QQuickWindow::setTextRenderType(QQuickWindow::NativeTextRendering);
        QScopedPointer<QObject> fixture(component.create());
        QVERIFY2(fixture, qPrintable(component.errorString()));
        auto *editor = fixture->property("editorItem").value<QQuickItem *>();
        auto *scaleTransform = fixture->property("scaleTransform").value<QObject *>();
        auto *rotationTransform = fixture->property("rotationTransform").value<QObject *>();
        QVERIFY(editor);
        QVERIFY(scaleTransform);
        QVERIFY(rotationTransform);
        QCOMPARE(editor->property("renderType").toInt(), int(QQuickWindow::NativeTextRendering));

        scaleTransform->setProperty("xScale", 1.25);
        QTRY_COMPARE(editor->property("renderType").toInt(), int(QQuickWindow::QtTextRendering));
        scaleTransform->setProperty("xScale", 1);
        QTRY_COMPARE(editor->property("renderType").toInt(), int(QQuickWindow::NativeTextRendering));

        rotationTransform->setProperty("angle", 15);
        QTRY_COMPARE(editor->property("renderType").toInt(), int(QQuickWindow::QtTextRendering));
        rotationTransform->setProperty("angle", 0);
        QTRY_COMPARE(editor->property("renderType").toInt(), int(QQuickWindow::NativeTextRendering));
    }

    void kdeRoundTrip()
    {
        QQmlEngine engine;
        FontSettings settings(&engine);
        settings.refresh();
        QVERIFY2(settings.available(), qPrintable(settings.error()));
        QVERIFY(settings.fonts());
        QVERIFY(settings.rendering());
        QCOMPARE(settings.subPixelOptions().size(), 5);
        QCOMPARE(settings.hintingOptions().size(), 4);
        QTRY_VERIFY(!settings.needsSave());

        QFont original = settings.fonts()->property("font").value<QFont>();
        QFont chosen = original;
        chosen.setPointSizeF(original.pointSizeF() + 2);
        settings.setFont(QStringLiteral("font"), chosen);
        QTRY_VERIFY(settings.needsSave());
        settings.refresh(); // Navigation/activation must not discard staged edits.
        QCOMPARE(settings.fonts()->property("font").value<QFont>(), chosen);
        settings.reset();
        QCOMPARE(settings.fonts()->property("font").value<QFont>(), original);
        QTRY_VERIFY(!settings.needsSave());

        settings.setFont(QStringLiteral("font"), chosen);
        settings.setRendering(QStringLiteral("antiAliasing"), false);
        settings.setSubPixel(2);
        settings.setHinting(3);
        QTRY_VERIFY(settings.needsSave());
        const int beforeSave = refreshCount;
        QVERIFY2(settings.apply(), qPrintable(settings.error()));
        QTRY_VERIFY(refreshCount > beforeSave);
        settings.reset();
        // KConfig normalizes a named "Regular" style to an empty styleName on
        // reload. Compare the actual font selection, not that serialization hint.
        const QFont restored = settings.fonts()->property("font").value<QFont>();
        QCOMPARE(restored.family(), chosen.family());
        QCOMPARE(restored.pointSizeF(), chosen.pointSizeF());
        QCOMPARE(restored.weight(), chosen.weight());
        QCOMPARE(restored.style(), chosen.style());
        QCOMPARE(settings.rendering()->property("antiAliasing").toBool(), false);
        QCOMPARE(settings.module()->property("subPixelCurrentIndex").toInt(), 2);
        QCOMPARE(settings.module()->property("hintingCurrentIndex").toInt(), 3);
        QTRY_VERIFY(!settings.needsSave());

        QFile persisted(qEnvironmentVariable("XDG_CONFIG_HOME") + QStringLiteral("/kdeglobals"));
        QVERIFY(persisted.open(QIODevice::ReadOnly));
        QVERIFY(persisted.readAll().contains("font="));
        QVERIFY(QFile::exists(qEnvironmentVariable("XDG_CONFIG_HOME") + QStringLiteral("/fontconfig/fonts.conf")));

        const QFont fixed = settings.fonts()->property("fixed").value<QFont>();
        chosen.setPointSize(14);
        settings.adjustAllFonts(chosen, true, false, true);
        QCOMPARE(settings.fonts()->property("smallestReadableFont").value<QFont>().pointSize(), 12);
        if (!QFontInfo(chosen).fixedPitch())
            QCOMPARE(settings.fonts()->property("fixed").value<QFont>().family(), fixed.family());
        QCOMPARE(settings.fonts()->property("fixed").value<QFont>().pointSize(), 14);
        settings.defaults();
        QTRY_VERIFY(settings.needsSave());
        settings.reset();
        QTRY_VERIFY(!settings.needsSave());
    }

    void allRolesAndRenderingRoundTrip()
    {
        QQmlEngine engine;
        FontSettings settings(&engine);
        settings.refresh();
        QVERIFY2(settings.available(), qPrintable(settings.error()));
        const QStringList roles{QStringLiteral("font"), QStringLiteral("fixed"),
            QStringLiteral("smallestReadableFont"), QStringLiteral("toolBarFont"),
            QStringLiteral("menuFont"), QStringLiteral("activeFont")};
        QMap<QString, QFont> chosen;
        for (const auto &role : roles) {
            QVERIFY(settings.fontEditable(role));
            auto font = settings.fonts()->property(role.toUtf8().constData()).value<QFont>();
            font.setPointSizeF(font.pointSizeF() + 1);
            chosen.insert(role, font);
            settings.setFont(role, font);
        }
        settings.setRendering(QStringLiteral("antiAliasing"), true);
        settings.setRendering(QStringLiteral("exclude"), true);
        settings.setRendering(QStringLiteral("excludeFrom"), 9);
        settings.setRendering(QStringLiteral("excludeTo"), 17);
        const bool x11 = QGuiApplication::platformName() == QLatin1String("xcb");
        if (qEnvironmentVariableIsSet("KOS_EXPECT_FONT_DPI"))
            QCOMPARE(settings.dpiAvailable(), qEnvironmentVariableIntValue("KOS_EXPECT_FONT_DPI") == 1);
        const bool canSetDpi = x11 && settings.dpiAvailable();
        QCOMPARE(settings.renderingEditable(QStringLiteral("dpi")), canSetDpi);
        const int initialDpi = settings.rendering()->property("dpi").toInt();
        settings.setRendering(QStringLiteral("dpi"), 120);
        QCOMPARE(settings.rendering()->property("dpi").isValid(), settings.dpiAvailable());
        QCOMPARE(settings.rendering()->property("dpi").toInt(), canSetDpi ? 120 : initialDpi);
        QTRY_VERIFY(settings.needsSave());
        const int beforeSave = refreshCount;
        QVERIFY2(settings.apply(), qPrintable(settings.error()));
        QTRY_COMPARE(refreshCount, beforeSave + 1);
        settings.reset();
        for (const auto &role : roles) {
            const auto font = settings.fonts()->property(role.toUtf8().constData()).value<QFont>();
            QCOMPARE(font.family(), chosen[role].family());
            QCOMPARE(font.pointSizeF(), chosen[role].pointSizeF());
            QCOMPARE(font.weight(), chosen[role].weight());
            QCOMPARE(font.style(), chosen[role].style());
        }
        QCOMPARE(settings.rendering()->property("antiAliasing").toBool(), true);
        QCOMPARE(settings.rendering()->property("exclude").toBool(), true);
        QCOMPARE(settings.rendering()->property("excludeFrom").toInt(), 9);
        QCOMPARE(settings.rendering()->property("excludeTo").toInt(), 17);
        QCOMPARE(settings.rendering()->property("dpi").toInt(), canSetDpi ? 120 : initialDpi);
        KConfig persisted(QStringLiteral("kdeglobals"));
        // Read independent KConfig data as well as the live KCM model. A model
        // round trip alone could pass while changes have not reached disk.
        persisted.reparseConfiguration();
        for (const auto &role : roles) {
            const auto group = role == QLatin1String("activeFont") ? "WM" : "General";
            const auto font = KConfigGroup(&persisted, group).readEntry(role, QFont());
            QCOMPARE(font.family(), chosen[role].family());
            QCOMPARE(font.pointSizeF(), chosen[role].pointSizeF());
            QCOMPARE(font.weight(), chosen[role].weight());
            QCOMPARE(font.style(), chosen[role].style());
        }
        QCOMPARE(KConfigGroup(&persisted, "General").readEntry("NextKdeUnknownFontOption", QString()),
            QStringLiteral("preserve-me"));
        if (canSetDpi) {
            settings.setRendering(QStringLiteral("dpi"), 0);
            QTRY_VERIFY(settings.needsSave());
            const int beforeDpiSave = refreshCount;
            QVERIFY2(settings.apply(), qPrintable(settings.error()));
            QTRY_COMPARE(refreshCount, beforeDpiSave + 1);
            settings.reset();
            QCOMPARE(settings.rendering()->property("dpi").toInt(), 0);
        }
        QTRY_VERIFY(!settings.needsSave());
    }

    void debouncedSave()
    {
        QQmlEngine engine;
        FontSettings settings(&engine);
        settings.refresh();
        QVERIFY2(settings.available(), qPrintable(settings.error()));
        auto font = settings.fonts()->property("font").value<QFont>();
        const int beforeSave = refreshCount;
        font.setPointSizeF(font.pointSizeF() + 1);
        settings.setFont(QStringLiteral("font"), font);
        QTest::qWait(80);
        QCOMPARE(refreshCount, beforeSave);
        font.setPointSizeF(font.pointSizeF() + 1);
        settings.setFont(QStringLiteral("font"), font);
        settings.refresh(); // Page activation must not reload over pending edits.
        QCOMPARE(settings.fonts()->property("font").value<QFont>(), font);
        QTRY_COMPARE_WITH_TIMEOUT(refreshCount, beforeSave + 1, 3000);
        QTRY_VERIFY(!settings.needsSave());
        QTest::qWait(450);
        QCOMPARE(refreshCount, beforeSave + 1); // One KDE refresh for the burst.
        KConfig persisted(QStringLiteral("kdeglobals"));
        QCOMPARE(KConfigGroup(&persisted, "General").readEntry("font", QFont()).pointSizeF(), font.pointSizeF());
    }

    void flushPendingEditOnExit()
    {
        QQmlEngine engine;
        QFont chosen;
        const int beforeSave = refreshCount;
        {
            FontSettings settings(&engine);
            settings.refresh();
            QVERIFY2(settings.available(), qPrintable(settings.error()));
            // KDE registers its settings on the next event-loop turn; a real
            // user reaches the controls only after the first frame is shown.
            QTest::qWait(1);
            chosen = settings.fonts()->property("menuFont").value<QFont>();
            chosen.setPointSizeF(chosen.pointSizeF() + 1);
            settings.setFont(QStringLiteral("menuFont"), chosen);
            // No wait after the edit: exiting during debounce must still persist.
        }
        // Consume this save's asynchronous D-Bus notification in its own test.
        QTRY_COMPARE(refreshCount, beforeSave + 1);
        KConfig persisted(QStringLiteral("kdeglobals"));
        QCOMPARE(KConfigGroup(&persisted, "General").readEntry("menuFont", QFont()).pointSizeF(), chosen.pointSizeF());
    }

    void nativePage()
    {
        const QFont originalFont = qGuiApp->font();
        const auto originalRenderer = QQuickWindow::textRenderType();
        const auto restore = qScopeGuard([&] {
            qGuiApp->setFont(originalFont);
            QQuickWindow::setTextRenderType(originalRenderer);
        });
        QQmlEngine engine;
        Kos::App::applyDesktopTypography(*qGuiApp, engine);
        FontSettings settings(&engine);
        settings.refresh();
        QVERIFY2(settings.available(), qPrintable(settings.error()));
        // Load the production form against the actual plugin properties, not a
        // mock: private KCM property/type changes must fail before shipping.
        QStringList warnings;
        QObject warningScope;
        connect(&engine, &QQmlEngine::warnings, &warningScope, [&warnings](const QList<QQmlError> &errors) {
            for (const auto &error : errors) {
                // Plasma 6.6/6.7's hidden KCM assigns Array.find() to its bool
                // usingDisplayFont property. No match produces undefined each
                // time a font changes. Keep the upstream warning in Qt's log,
                // but do not mistake it for a warning from our picker.
                if (error.url() == QUrl(QStringLiteral("qrc:/kcm/kcm_fonts/main.qml"))
                    && error.line() == 33
                    && error.description() == QLatin1String("Unable to assign [undefined] to bool"))
                    continue;
                warnings.append(error.toString());
            }
        });
        QQmlComponent component(&engine, QUrl::fromLocalFile(QStringLiteral(FONT_SETTINGS_PAGE)));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        const QVariantMap colors{{"primaryText", "#1c1c1e"}, {"secondaryText", "#6d6d72"},
            {"card", "#ffffff"}, {"accent", "#0a84ff"}, {"dark", false}};
        QQuickWindow window;
        DesktopFontBridge desktopBridge;
        window.setColor(QColor("#eff0f1"));
        window.resize(550, 1500);
        auto page = qobject_cast<QQuickItem *>(component.createWithInitialProperties(
            {{"colors", colors}, {"backend", QVariant::fromValue(&settings)},
                {"bridge", QVariant::fromValue(&desktopBridge)}}));
        QVERIFY2(page, qPrintable(component.errorString()));
        page->setParent(&window);
        page->setParentItem(window.contentItem());
        page->setX(15);
        page->setY(15);
        page->setWidth(520);
        QTRY_VERIFY(page->property("ready").toBool());
        window.show();
        window.requestActivate();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QTRY_VERIFY(window.isActive());
        auto dpiRow = page->findChild<QQuickItem *>(QStringLiteral("font-dpi-row"));
        QVERIFY(dpiRow);
        QCOMPARE(dpiRow->isVisible(), settings.dpiAvailable() && QGuiApplication::platformName() == QLatin1String("xcb"));
        // Application activation refreshes the form. Stage the edit afterwards,
        // as a real interaction does, rather than racing that initial reload.
        settings.setRendering(QStringLiteral("antiAliasing"), true);
        QTRY_VERIFY(page->property("antiAliasing").toBool());
        auto preview = page->findChild<QQuickItem *>(QStringLiteral("font-rendering-preview"));
        QVERIFY(preview);
        QTRY_COMPARE(preview->property("status").toInt(), 1); // Image.Ready
        QTRY_VERIFY(preview->width() > 10 && preview->height() > 5);
        // Wait for the form's layout polish and toggle transition before the
        // screenshot; Image.Ready can precede the first painted preview frame.
        QTest::qWait(400);
        QVERIFY(preview->isVisible());
        const QRectF previewBounds = preview->mapRectToItem(page, preview->boundingRect());
        QVERIFY(previewBounds.left() >= 0 && previewBounds.right() <= page->width());
        const auto screenshot = qEnvironmentVariable("KOS_FONT_SCREENSHOT");
        if (!screenshot.isEmpty()) {
            QDir().mkpath(QFileInfo(screenshot).absolutePath());
            QVERIFY(window.grabWindow().save(screenshot));
        }
        // The compact value row itself is the font picker affordance.
        auto fontRow = visualItem(page, QStringLiteral("choose-font-font"));
        auto picker = page->findChild<QObject *>(QStringLiteral("font-picker"));
        QVERIFY(fontRow);
        QVERIFY(picker);
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            fontRow->mapToScene(fontRow->boundingRect().center()).toPoint());
        QTRY_VERIFY(picker->property("visible").toBool());
        auto previewLabel = visualItem(window.contentItem(), QStringLiteral("font-selection-preview"));
        auto sizeInput = visualItem(window.contentItem(), QStringLiteral("font-size-input"));
        auto confirm = visualItem(window.contentItem(), QStringLiteral("font-picker-confirm"));
        QVERIFY(previewLabel);
        QVERIFY(sizeInput);
        QVERIFY(confirm);
        QTRY_VERIFY(picker->property("opened").toBool());
        QCOMPARE(previewLabel->property("renderType").toInt(), int(QQuickWindow::NativeTextRendering));
        const auto original = settings.fonts()->property("font").value<QFont>();
        const QString chosenSize = QString::number(original.pointSizeF() + 2);
        sizeInput->setProperty("text", chosenSize);
        QVERIFY(QMetaObject::invokeMethod(sizeInput, "textEdited"));
        QCOMPARE(picker->property("selectedFont").value<QFont>().pointSizeF(), chosenSize.toDouble());
        QCOMPARE(picker->property("selectedFont").value<QFont>().weight(), original.weight());
        QCOMPARE(picker->property("selectedFont").value<QFont>().style(), original.style());
        QCOMPARE(settings.fonts()->property("font").value<QFont>(), original);
        if (!screenshot.isEmpty()) {
            QTest::qWait(250);
            QVERIFY(window.grabWindow().save(screenshot + QStringLiteral(".picker.png")));
        }
        QVERIFY(QMetaObject::invokeMethod(picker, "reject"));
        QTRY_VERIFY(!picker->property("visible").toBool());
        QCOMPARE(settings.fonts()->property("font").value<QFont>(), original);
        QTest::qWait(250); // Finish the close animation before reopening.
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            fontRow->mapToScene(fontRow->boundingRect().center()).toPoint());
        QTRY_VERIFY(picker->property("visible").toBool());
        sizeInput->setProperty("text", chosenSize);
        QVERIFY(QMetaObject::invokeMethod(sizeInput, "textEdited"));
        QTest::qWait(250);
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            confirm->mapToScene(confirm->boundingRect().center()).toPoint());
        QTRY_VERIFY(!picker->property("visible").toBool());
        QTRY_COMPARE(settings.fonts()->property("font").value<QFont>().pointSizeF(), chosenSize.toDouble());
        QTest::qWait(450);
        KConfig persisted(QStringLiteral("kdeglobals"));
        persisted.reparseConfiguration();
        QCOMPARE(KConfigGroup(&persisted, "General").readEntry("font", QFont()).pointSizeF(), chosenSize.toDouble());
        QTest::qWait(250);
        auto desktopRow = visualItem(page, QStringLiteral("choose-desktop-font"));
        QVERIFY(desktopRow);
        const auto kdeFont = settings.fonts()->property("font").value<QFont>();
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            desktopRow->mapToScene(desktopRow->boundingRect().center()).toPoint());
        QTRY_VERIFY(picker->property("visible").toBool());
        QVERIFY(picker->property("familyOnly").toBool());
        QVERIFY(!sizeInput->isVisible());
        auto styleSelect = visualItem(window.contentItem(), QStringLiteral("font-style-select"));
        QVERIFY(styleSelect && !styleSelect->isVisible());
        const auto customFamily = settings.fontFamilies().first();
        QVERIFY(QMetaObject::invokeMethod(picker, "selectFamily", Q_ARG(QVariant, QVariant(customFamily))));
        QVERIFY(QMetaObject::invokeMethod(picker, "reject"));
        QTRY_VERIFY(!picker->property("visible").toBool());
        QCOMPARE(desktopBridge.family, QString());
        QTest::qWait(250);
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            desktopRow->mapToScene(desktopRow->boundingRect().center()).toPoint());
        QTRY_VERIFY(picker->property("visible").toBool());
        QVERIFY(QMetaObject::invokeMethod(picker, "selectFamily", Q_ARG(QVariant, QVariant(customFamily))));
        QTest::qWait(250);
        if (!screenshot.isEmpty())
            QVERIFY(window.grabWindow().save(screenshot + QStringLiteral(".desktop-picker.png")));
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            confirm->mapToScene(confirm->boundingRect().center()).toPoint());
        QTRY_COMPARE(page->property("desktopFontFamily").toString(), customFamily);
        QTest::qWait(250);
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            desktopRow->mapToScene(desktopRow->boundingRect().center()).toPoint());
        QTRY_VERIFY(picker->property("visible").toBool());
        auto followSystem = visualItem(window.contentItem(), QStringLiteral("font-follow-system"));
        QVERIFY(followSystem && followSystem->isVisible());
        QTest::qWait(250);
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            followSystem->mapToScene(followSystem->boundingRect().center()).toPoint());
        QTest::mouseClick(&window, Qt::LeftButton, Qt::NoModifier,
            confirm->mapToScene(confirm->boundingRect().center()).toPoint());
        QTRY_COMPARE(page->property("desktopFontFamily").toString(), QString());
        QCOMPARE(settings.fonts()->property("font").value<QFont>(), kdeFont);
        persisted.reparseConfiguration();
        QCOMPARE(KConfigGroup(&persisted, "General").readEntry("font", QFont()).pointSizeF(), chosenSize.toDouble());
        const auto previewSource = preview->property("source");
        // Hiding a window need not change focus on the offscreen platform.
        // Activate another top-level window to exercise an actual focus change.
        QQuickWindow otherWindow;
        otherWindow.resize(100, 100);
        otherWindow.show();
        QVERIFY(QTest::qWaitForWindowExposed(&otherWindow));
        otherWindow.requestActivate();
        QTRY_VERIFY(otherWindow.isActive());
        QTRY_VERIFY(!window.isActive());
        QCOMPARE(preview->property("source"), previewSource);
        QCOMPARE(preview->property("status").toInt(), 1);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
    }
};

int main(int argc, char **argv)
{
    // The real KDE module writes several files and exports settings. Isolate all
    // user roots before constructing Qt/KConfig, and use CTest's private D-Bus.
    QTemporaryDir home;
    if (!home.isValid()) return 1;
    qputenv("HOME", home.path().toUtf8());
    for (const auto &entry : {"XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_RUNTIME_DIR"}) {
        const QString path = home.path() + QLatin1Char('/') + QString::fromLatin1(entry);
        QDir().mkpath(path);
        QFile::setPermissions(path, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        qputenv(entry, path.toUtf8());
    }
    qputenv("QT_QPA_PLATFORM", qgetenv("KOS_FONT_TEST_PLATFORM").isEmpty()
        ? QByteArray("offscreen") : qgetenv("KOS_FONT_TEST_PLATFORM"));
    qputenv("QT_QUICK_BACKEND", "software");
    qputenv("KDE_FULL_SESSION", "true");
    // CTest provides a private Xvfb: KDE's font preview uses Xft even when Qt
    // itself renders offscreen. Keep DISPLAY for that provider and xrdb export.
    qunsetenv("WAYLAND_DISPLAY");
    QGuiApplication app(argc, argv);
    FontsTest test;
    return QTest::qExec(&test, argc, argv);
}

#include "FontsTest.moc"
