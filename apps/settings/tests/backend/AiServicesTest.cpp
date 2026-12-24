#include "AiServicesController.h"

#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
#include <QtTest>

#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

class AiServicesTest final : public QObject {
    Q_OBJECT
private slots:
    void parsesStatusJson()
    {
        const QByteArray json = R"({
            "schemaVersion": 1,
            "state": "blocked",
            "action": "install-engine",
            "activeTarget": "engine",
            "stage": "",
            "progress": -1,
            "error": "Missing required build dependencies: opencv4",
            "errorCode": "MISSING_DEPS",
            "missingDeps": ["opencv4"],
            "shellRestartRecommended": false,
            "engine": {
                "installed": false,
                "workerInstalled": false,
                "hasSpatial3D": false,
                "qtRebuildNeeded": false,
                "updateAvailable": false
            },
            "services": [
                {
                    "id": "spatial-wallpaper",
                    "version": "1.0.0",
                    "installed": false,
                    "updateAvailable": false
                }
            ]
        })";
        const auto status = AiServicesController::statusFromJson(json);
        QVERIFY(status.valid);
        QCOMPARE(status.state, QStringLiteral("blocked"));
        QCOMPARE(status.action, QStringLiteral("install-engine"));
        QCOMPARE(status.errorCode, QStringLiteral("MISSING_DEPS"));
        QCOMPARE(status.missingDeps, QStringList{QStringLiteral("opencv4")});
        QCOMPARE(status.services.size(), 1);
        QCOMPARE(status.services.first().toMap().value(QStringLiteral("id")).toString(),
                 QStringLiteral("spatial-wallpaper"));
    }

    // An agent holds agent.lock while it lives. One that is killed leaves its
    // last "busy" behind, which must not keep the page busy until the time limit.
    void noticesAnInterruptedAgent()
    {
        QTemporaryDir state;
        QVERIFY(state.isValid());
        qputenv("KOS_AI_STATE_DIR", state.path().toUtf8());
        const auto write = [&](const QByteArray &name) {
            QFile file(state.filePath(QStringLiteral("status.json")));
            QVERIFY(file.open(QIODevice::WriteOnly));
            file.write(QJsonDocument(QJsonObject{
                {QStringLiteral("schemaVersion"), 1}, {QStringLiteral("state"), QString::fromLatin1(name)},
                {QStringLiteral("action"), QStringLiteral("install-engine")},
                {QStringLiteral("activeTarget"), QStringLiteral("engine")},
                {QStringLiteral("startedAt"), QDateTime::currentDateTimeUtc().toString(Qt::ISODate)},
            }).toJson());
        };
        const int agent = ::open(QFile::encodeName(state.filePath(QStringLiteral("agent.lock"))).constData(),
                                 O_CREAT | O_RDWR | O_CLOEXEC, 0600);
        QVERIFY(agent >= 0);
        QCOMPARE(::flock(agent, LOCK_EX | LOCK_NB), 0);
        write("busy");
        {
            AiServicesController controller;
            QSignalSpy finished(&controller, &AiServicesController::operationFinished);
            QVERIFY(controller.busy());
            QTest::qWait(700);
            QVERIFY(controller.busy());
            QCOMPARE(finished.count(), 0);

            QCOMPARE(::flock(agent, LOCK_UN), 0); // killed
            QTRY_COMPARE_WITH_TIMEOUT(finished.count(), 1, 3000);
            QCOMPARE(finished.at(0).at(0).toString(), QStringLiteral("install-engine"));
            QCOMPARE(finished.at(0).at(1).toString(), QStringLiteral("engine"));
            QCOMPARE(finished.at(0).at(2).toBool(), false);
            QVERIFY(!controller.busy());
            QCOMPARE(controller.errorCode(), QStringLiteral("INTERRUPTED"));
        }
        {
            // Settings opened after a restart.
            AiServicesController controller;
            QVERIFY(!controller.busy());
            QCOMPARE(controller.errorCode(), QStringLiteral("INTERRUPTED"));
        }
        {
            // An agent that ends in the usual way.
            QCOMPARE(::flock(agent, LOCK_EX | LOCK_NB), 0);
            AiServicesController controller;
            QSignalSpy finished(&controller, &AiServicesController::operationFinished);
            QVERIFY(controller.busy());
            write("ready");
            QCOMPARE(::flock(agent, LOCK_UN), 0);
            QTRY_COMPARE_WITH_TIMEOUT(finished.count(), 1, 3000);
            QCOMPARE(finished.at(0).at(2).toBool(), true);
            QVERIFY(controller.error().isEmpty());
        }
        ::close(agent);
    }

    // The old "busy" is still there when the next run starts.
    void startsAgainAfterAnInterruptedAgent()
    {
        QTemporaryDir state;
        QVERIFY(state.isValid());
        qputenv("KOS_AI_STATE_DIR", state.path().toUtf8());
        QFile file(state.filePath(QStringLiteral("status.json")));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(R"({"schemaVersion": 1, "state": "busy", "action": "install-engine", "activeTarget": "engine"})");
        file.close();
        QFile script(state.filePath(QStringLiteral("agent.py")));
        QVERIFY(script.open(QIODevice::WriteOnly));
        // Slower to start than one poll, as on a loaded machine.
        script.write(R"(import fcntl, json, os, time
time.sleep(1.2)
state = os.environ["KOS_AI_STATE_DIR"]
lock = os.open(state + "/agent.lock", os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
open(state + "/new", "w").write(json.dumps({"schemaVersion": 1, "state": "ready", "action": "inspect"}))
os.replace(state + "/new", state + "/status.json")
)");
        script.close();
        qputenv("KOS_AI_AGENT_PATH", script.fileName().toUtf8());
        AiServicesController controller;
        QCOMPARE(controller.errorCode(), QStringLiteral("INTERRUPTED"));
        QSignalSpy finished(&controller, &AiServicesController::operationFinished);
        controller.refresh();
        QVERIFY(controller.busy());
        QTRY_COMPARE_WITH_TIMEOUT(finished.count(), 1, 6000);
        QCOMPARE(finished.at(0).at(2).toBool(), true);
        QVERIFY(controller.error().isEmpty());
    }

    void runsInspectAgainstRealAgent()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString stateDir = temp.filePath(QStringLiteral("state"));
        const QString prefixDir = temp.filePath(QStringLiteral("prefix"));
        const QString configDir = temp.filePath(QStringLiteral("config"));
        const QString cacheDir = temp.filePath(QStringLiteral("cache"));
        QDir().mkpath(stateDir);
        QDir().mkpath(prefixDir);
        QDir().mkpath(configDir);
        QDir().mkpath(cacheDir);

        qputenv("KOS_AI_STATE_DIR", stateDir.toUtf8());
        qputenv("KOS_PREFIX", prefixDir.toUtf8());
        qputenv("XDG_CONFIG_HOME", configDir.toUtf8());
        qputenv("XDG_CACHE_HOME", cacheDir.toUtf8());
        qputenv("KOS_AI_AGENT_PATH",
                QDir::cleanPath(QStringLiteral(KOS_SOURCE_ROOT) + QStringLiteral("/tools/ai/kos-ai-agent.py")).toUtf8());
        qputenv("KOS_AI_SOURCE_ROOT", QStringLiteral(KOS_SOURCE_ROOT).toUtf8());

        AiServicesController controller;
        QSignalSpy finishedSpy(&controller, &AiServicesController::operationFinished);
        controller.refresh();
        QVERIFY(controller.busy());
        QTRY_COMPARE_WITH_TIMEOUT(finishedSpy.count(), 1, 5000);
        QVERIFY(!controller.busy());
        QCOMPARE(finishedSpy.at(0).at(0).toString(), QStringLiteral("inspect"));
        QCOMPARE(finishedSpy.at(0).at(2).toBool(), true);
        QVERIFY(!controller.services().isEmpty());
        QCOMPARE(controller.services().first().toMap().value(QStringLiteral("id")).toString(),
                 QStringLiteral("spatial-wallpaper"));
    }
};

QTEST_GUILESS_MAIN(AiServicesTest)
#include "AiServicesTest.moc"
