#include "GtkMenuBridge.h"

#include <QDBusVariant>
#include <QtTest>

using namespace KosPlatform::GtkMenuBridge;

class GtkMenuBridgeTest : public QObject {
    Q_OBJECT

private slots:
    void decodesProxyIds();
    void findsSubmenuAction();
    void mapsActionPrefixes();
    void skipsWithoutDisplay();
    void sendsNothingWithoutAnItemOrApplication();
    void recognizesUnityEditor();
};

void GtkMenuBridgeTest::decodesProxyIds()
{
    // Ids the proxy served for Unity Editor: the top-level "Edit" and "Undo".
    const auto edit = positionForId(2002);
    QVERIFY(edit);
    QCOMPARE(edit->subscription, 0u);
    QCOMPARE(edit->section, 2u);
    QCOMPARE(edit->index, 2);
    const auto undo = positionForId(52001001);
    QVERIFY(undo);
    QCOMPARE(undo->subscription, 52u);
    QCOMPARE(undo->section, 1u);
    QCOMPARE(undo->index, 1);
    QVERIFY(!positionForId(0));
    QVERIFY(!positionForId(-3));
    // Index 0 is the section itself, not an item.
    QVERIFY(!positionForId(52000000));
}

void GtkMenuBridgeTest::findsSubmenuAction()
{
    const QList<Section> sections{
        {0, 1, {QVariantMap{{QStringLiteral("label"), QStringLiteral("About")}}}},
        {0, 2, {QVariantMap{{QStringLiteral("label"), QStringLiteral("File")},
                            {QStringLiteral("submenu-action"), QStringLiteral("unity.File-0")}},
                QVariantMap{{QStringLiteral("label"), QStringLiteral("Edit")},
                            {QStringLiteral("submenu-action"),
                             QVariant::fromValue(QDBusVariant(QVariant(QStringLiteral("unity.Edit-0"))))}}}},
    };
    QCOMPARE(submenuActionAt(sections, Position{0, 2, 1}), QStringLiteral("unity.File-0"));
    QCOMPARE(submenuActionAt(sections, Position{0, 2, 2}), QStringLiteral("unity.Edit-0"));
    QVERIFY(submenuActionAt(sections, Position{0, 2, 3}).isEmpty());
    QVERIFY(submenuActionAt(sections, Position{0, 1, 1}).isEmpty());
    QVERIFY(submenuActionAt(sections, Position{7, 2, 1}).isEmpty());
}

void GtkMenuBridgeTest::mapsActionPrefixes()
{
    Address address;
    address.unityPath = QStringLiteral("/org/appmenu/gtk/window/1");
    address.windowPath = QStringLiteral("/org/gtk/app/window/1");

    const ActionTarget unity = actionTarget(address, QStringLiteral("unity.Edit-0"));
    QCOMPARE(unity.path, address.unityPath);
    QCOMPARE(unity.name, QStringLiteral("Edit-0"));
    const ActionTarget window = actionTarget(address, QStringLiteral("win.file"));
    QCOMPARE(window.path, address.windowPath);
    QCOMPARE(window.name, QStringLiteral("file"));
    // No exported group, an unknown prefix, or no name: nothing to call.
    QVERIFY(actionTarget(address, QStringLiteral("app.quit")).path.isEmpty());
    QVERIFY(actionTarget(address, QStringLiteral("other.thing")).path.isEmpty());
    QVERIFY(actionTarget(address, QStringLiteral("unity.")).path.isEmpty());
}

void GtkMenuBridgeTest::skipsWithoutDisplay()
{
    qunsetenv("DISPLAY");
    QVERIFY(!findAddress(QStringLiteral("/MenuBar/1")));
}

void GtkMenuBridgeTest::sendsNothingWithoutAnItemOrApplication()
{
    QVERIFY(!setSubmenuShown(Address{}, 2002, true));
    QVERIFY(!setSubmenuShown(Address{QStringLiteral(":1.5"), QStringLiteral("/menus")}, 0, true));
}

void GtkMenuBridgeTest::recognizesUnityEditor()
{
    const auto withClass = [](const QString &windowClass) {
        Address address;
        address.windowClass = windowClass;
        return address;
    };
    QVERIFY(togglesAreMeaningless(withClass(QStringLiteral("Unity-6000.6.11f1"))));
    QVERIFY(togglesAreMeaningless(withClass(QStringLiteral("Unity"))));
    QVERIFY(!togglesAreMeaningless(withClass(QStringLiteral("unity-control-center"))));
    QVERIFY(!togglesAreMeaningless(withClass(QStringLiteral("UnityHub"))));
    QVERIFY(!togglesAreMeaningless(withClass(QStringLiteral("Gimp-2.10"))));
    QVERIFY(!togglesAreMeaningless(withClass(QString())));
}

QTEST_GUILESS_MAIN(GtkMenuBridgeTest)
#include "test_gtk_menu_bridge.moc"
