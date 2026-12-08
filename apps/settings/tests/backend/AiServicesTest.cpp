#include "AiServicesController.h"

#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
#include <QtTest>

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
