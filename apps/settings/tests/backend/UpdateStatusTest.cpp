#include "UpdateController.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

// Only reading the status file is covered: the agent does the work, and every
// other path here starts a real process.
class UpdateStatusTest : public QObject {
    Q_OBJECT
private slots:
    void mapsAgentStatus();
    void keepsDefaultsForMissingKeys();
    void rejectsInvalidJson();
    void noticesAnInterruptedAgent();
};

void UpdateStatusTest::mapsAgentStatus()
{
    const QByteArray json = R"({
        "schemaVersion": 1,
        "state": "available",
        "stage": "fetch",
        "startedAt": "2026-11-11T09:59:58Z",
        "branch": "main",
        "upstream": "origin/main",
        "channel": "main",
        "behind": 3,
        "logPath": "/home/user/.local/state/kos/update/agent.log",
        "error": "",
        "needsRestart": false,
        "sourceAhead": true
    })";
    const UpdateController::Status status = UpdateController::statusFromJson(json);
    QVERIFY(status.valid);
    QCOMPARE(status.state, QStringLiteral("available"));
    QCOMPARE(status.stage, QStringLiteral("fetch"));
    QCOMPARE(status.branch, QStringLiteral("main"));
    QCOMPARE(status.upstream, QStringLiteral("origin/main"));
    QCOMPARE(status.channel, QStringLiteral("main"));
    // readStatus compares this with the click time to reject stale results.
    QCOMPARE(status.startedAt, QStringLiteral("2026-11-11T09:59:58Z"));
    QCOMPARE(status.behind, 3);
    QVERIFY(!status.needsRestart);
    QVERIFY(status.sourceAhead);
    QCOMPARE(status.logPath, QStringLiteral("/home/user/.local/state/kos/update/agent.log"));
}

void UpdateStatusTest::keepsDefaultsForMissingKeys()
{
    const UpdateController::Status status
        = UpdateController::statusFromJson(R"({"schemaVersion": 1})");
    QVERIFY(status.valid);
    QCOMPARE(status.state, QStringLiteral("idle"));
    QVERIFY(status.stage.isEmpty());
    QCOMPARE(status.behind, 0);
    QVERIFY(!status.needsRestart);
    QVERIFY(status.error.isEmpty());
}

void UpdateStatusTest::rejectsInvalidJson()
{
    for (const QByteArray &bytes : {QByteArray(), QByteArray("not json"), QByteArray("[]"),
             QByteArray("null")}) {
        const UpdateController::Status status = UpdateController::statusFromJson(bytes);
        QVERIFY2(!status.valid, bytes.constData());
        QCOMPARE(status.state, QStringLiteral("idle"));
    }
}

// The agent holds agent.lock while it lives, so "updating" without that lock is
// what a killed agent left behind.
void UpdateStatusTest::noticesAnInterruptedAgent()
{
    QTemporaryDir home;
    QVERIFY(home.isValid());
    qputenv("XDG_STATE_HOME", home.path().toUtf8());
    qputenv("XDG_CONFIG_HOME", home.path().toUtf8());
    qputenv("KOS_RELEASE_RECORD", home.filePath(QStringLiteral("release.json")).toUtf8());
    const QString state = home.filePath(QStringLiteral("kos/update"));
    QVERIFY(QDir().mkpath(state));
    const auto write = [&](const QString &path, const QByteArray &text) {
        QFile file(path);
        return file.open(QIODevice::WriteOnly) && file.write(text) == text.size();
    };
    QVERIFY(write(home.filePath(QStringLiteral("release.json")),
        "{\"sourceRoot\": \"" + home.path().toUtf8() + "\"}"));
    const QString status = state + QStringLiteral("/status.json");
    const QByteArray started = QDateTime::currentDateTimeUtc().toString(Qt::ISODate).toUtf8();
    QVERIFY(write(status, "{\"schemaVersion\": 1, \"state\": \"updating\", \"startedAt\": \"" + started + "\"}"));
    const int agent = ::open(QFile::encodeName(state + QStringLiteral("/agent.lock")).constData(),
        O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    QVERIFY(agent >= 0);
    QCOMPARE(::flock(agent, LOCK_EX | LOCK_NB), 0);
    {
        UpdateController controller;
        QVERIFY(controller.busy());
        QTest::qWait(1200); // one poll
        QVERIFY(controller.busy());
        QCOMPARE(::flock(agent, LOCK_UN), 0);
        QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 3000);
        QVERIFY(controller.failed());
        QVERIFY(controller.error().startsWith(QStringLiteral("The update agent stopped before")));
        QVERIFY(controller.canCheck());
    }
    {
        UpdateController controller; // after a restart
        QVERIFY(!controller.busy());
        QVERIFY(controller.failed());
    }
    {
        QCOMPARE(::flock(agent, LOCK_EX | LOCK_NB), 0);
        UpdateController controller;
        QVERIFY(controller.busy());
        QVERIFY(write(status, R"({"schemaVersion": 1, "state": "up-to-date"})"));
        QCOMPARE(::flock(agent, LOCK_UN), 0);
        QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 3000);
        QVERIFY(controller.upToDate());
        QVERIFY(controller.error().isEmpty());
    }
    ::close(agent);
}

QTEST_GUILESS_MAIN(UpdateStatusTest)
#include "UpdateStatusTest.moc"
