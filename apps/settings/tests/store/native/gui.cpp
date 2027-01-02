#include "AppStore.h"
#include "AppUpdateAgent.h"
#include <QDir>
#include <QLockFile>
#include <QSignalSpy>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickView>
#include <QTest>

namespace {
QQuickItem *visibleChild(QQuickItem *root, const QString &name)
{
    if (root->objectName() == name && root->isVisible()) return root;
    for (auto *item : root->childItems())
        if (auto *result = visibleChild(item, name)) return result;
    return nullptr;
}
bool click(QQuickView &view, const QString &name)
{
    auto *item = visibleChild(view.contentItem(), name);
    if (!item || !item->isEnabled()) return false;
    QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier,
                      item->mapToScene(item->boundingRect().center()).toPoint());
    return true;
}
}

class AppUpdateAgentTest : public QObject {
    Q_OBJECT
private slots:
    void servicePage()
    {
        const auto action = qEnvironmentVariable("STORE_GUI_ACTION");
        QVERIFY(action == "install" || action == "update" || action == "uninstall");
        const bool monitor = qEnvironmentVariable("STORE_GUI_APP") == "org.nextkde.NkMonitor";
        const auto appId = monitor ? QStringLiteral("org.nextkde.NkMonitor") : QStringLiteral("org.example.NativeSample");
        const auto button = monitor ? QStringLiteral("nkmonitorAction") : QStringLiteral("sampleAction");
        QLockFile lock(AppCatalog::stateDirectory() + "/update-agent.lock");
        QVERIFY(lock.tryLock(0));
        AppUpdateAgent agent;
        agent.publishNativeInventory();
        QCOMPARE(agent.m_nativeUpdates.contains("native:" + appId), action == "update");
        AppStore store;
        auto state = [&]() -> QVariantMap {
            for (const auto &value : store.apps())
                if (value.toMap().value("appId") == appId) return value.toMap();
            return {};
        };
        QCOMPARE(state().value("format").toString(), QString("native-bundle"));
        QCOMPARE(state().value("installed").toBool(), action != "install");
        QCOMPARE(store.updateCount(), action == "update" ? 1 : 0);
        QQuickView view;
        view.rootContext()->setContextProperty("storeUnderTest", &store);
        view.setSource(QUrl::fromLocalFile(QStringLiteral(NATIVE_TEST_PAGE)));
        QCOMPARE(view.status(), QQuickView::Ready);
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        QTRY_VERIFY_WITH_TIMEOUT(visibleChild(view.contentItem(), button), 5000);
        QTest::qWait(100);
        if (action == "uninstall") {
            QVERIFY(click(view, button + "Details"));
            QTRY_VERIFY(visibleChild(view.contentItem(), button + "Secondary"));
            QTest::qWait(250);
            QVERIFY(click(view, button + "Secondary"));
        } else {
            QVERIFY(click(view, button));
        }
        QTRY_VERIFY_WITH_TIMEOUT(visibleChild(view.contentItem(), "nativePermissionNotice"), 6000);
        QCOMPARE(state().value("nativeBundle").toMap().value("plan").toMap().value("operation").toString(), action);
        QCOMPARE(state().value("installed").toBool(), action != "install");
        QTest::qWait(250);
        const auto capture = qEnvironmentVariable("STORE_GUI_CAPTURE");
        if (!capture.isEmpty()) QVERIFY(view.grabWindow().save(capture, "png"));
        if (action == "install") {
            QVERIFY(click(view, "flatpakPlanCancel"));
            QTRY_VERIFY(!visibleChild(view.contentItem(), "nativePermissionNotice"));
            QVERIFY(!state().value("installed").toBool());
            QTest::qWait(200);
            QVERIFY(click(view, button));
            QTRY_VERIFY(visibleChild(view.contentItem(), "nativePermissionNotice"));
            QTest::qWait(250);
        }
        QSignalSpy finished(&store, &AppStore::taskFinished);
        QVERIFY(click(view, "flatpakPlanConfirm"));
        QTRY_VERIFY_WITH_TIMEOUT(!store.anyBusy() && finished.size() == 1, 20000);
        QCOMPARE(finished.first().at(1).toString(), QString());
        QCOMPARE(state().value("installed").toBool(), action != "uninstall");
        QVERIFY(!state().value("updateAvailable").toBool());
        if (action == "update") {
            if (monitor) {
                QCOMPARE(state().value("version").toString(), qEnvironmentVariable("STORE_GUI_VERSION"));
                return; // The release smoke test explicitly launches the real application.
            }
            QCOMPARE(state().value("version").toString(), QString("1.1.0"));
            QTest::qWait(250);
            QVERIFY(click(view, button));
            QTRY_VERIFY_WITH_TIMEOUT(QFileInfo::exists(QDir::homePath() + "/launched"), 15000);
            QTRY_VERIFY(!store.anyBusy());
        }
    }
};
QTEST_MAIN(AppUpdateAgentTest)
#include "gui.moc"
