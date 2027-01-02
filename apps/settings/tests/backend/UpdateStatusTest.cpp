#include "UpdateController.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QList>
#include <QTemporaryDir>
#include <QTest>
#include <algorithm>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

namespace {

bool writeTestFile(const QString &path, const QByteArray &body, bool executable = false)
{
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate) || file.write(body) != body.size())
        return false;
    file.close();
    return !executable
        || QFile::setPermissions(path, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
}

class SavedEnvironment {
public:
    void save(const char *name)
    {
        m_values.append({QByteArray(name), qgetenv(name), qEnvironmentVariableIsSet(name)});
    }

    ~SavedEnvironment()
    {
        for (const Entry &entry : m_values) {
            if (entry.existed)
                qputenv(entry.name.constData(), entry.value);
            else
                qunsetenv(entry.name.constData());
        }
    }

private:
    struct Entry {
        QByteArray name;
        QByteArray value;
        bool existed;
    };
    QList<Entry> m_values;
};

void saveStandardEnvironment(SavedEnvironment &saved)
{
    for (const char *name : {"HOME", "PATH", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_DATA_DIRS",
                             "XDG_STATE_HOME", "KOS_RELEASE_RECORD", "KOS_PREFIX"}) {
        saved.save(name);
    }
}

} // namespace

// The agent does the work; these tests cover status-file mapping and the
// terminal launch command without running a real update.
class UpdateStatusTest : public QObject {
    Q_OBJECT
private slots:
    void mapsAgentStatus();
    void keepsDefaultsForMissingKeys();
    void rejectsInvalidJson();
    void terminalPreferenceDefaultsAndPersists();
    void updateOpensTerminalWithAgentCommand();
    void updateWithoutTerminalUsesAskpass();
    void staleRunningStatusIsNotAdopted();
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

void UpdateStatusTest::terminalPreferenceDefaultsAndPersists()
{
    QTemporaryDir temp;
    QVERIFY(temp.isValid());
    const QString base = temp.path();
    const QString root = base + QStringLiteral("/checkout");
    const QString record = base + QStringLiteral("/release.json");
    const QString config = base + QStringLiteral("/config");
    QVERIFY(QDir().mkpath(root));
    QVERIFY(QDir().mkpath(config));
    QVERIFY(writeTestFile(record, QJsonDocument(QJsonObject{
        {QStringLiteral("version"), QStringLiteral("0.1.0")},
        {QStringLiteral("revision"), QStringLiteral("abc123")},
        {QStringLiteral("tag"), QString()},
        {QStringLiteral("sourceRoot"), root},
    }).toJson()));

    SavedEnvironment saved;
    saveStandardEnvironment(saved);
    qputenv("HOME", (base + QStringLiteral("/home")).toUtf8());
    qputenv("XDG_CONFIG_HOME", config.toUtf8());
    qputenv("XDG_DATA_HOME", (base + QStringLiteral("/data")).toUtf8());
    qputenv("XDG_DATA_DIRS", (base + QStringLiteral("/data")).toUtf8());
    qputenv("XDG_STATE_HOME", (base + QStringLiteral("/state")).toUtf8());
    qputenv("KOS_RELEASE_RECORD", record.toUtf8());
    qunsetenv("KOS_PREFIX");

    {
        UpdateController controller;
        QVERIFY(controller.useTerminal());
        controller.setUseTerminal(false);
        QVERIFY(!controller.useTerminal());
    }
    QFile choice(config + QStringLiteral("/kos/update-terminal"));
    QVERIFY(choice.open(QIODevice::ReadOnly));
    QCOMPARE(QString::fromUtf8(choice.readAll()).trimmed(), QStringLiteral("0"));
    choice.close();
    {
        UpdateController controller;
        QVERIFY(!controller.useTerminal());
        controller.setUseTerminal(true);
        QVERIFY(controller.useTerminal());
    }
    QVERIFY(choice.open(QIODevice::ReadOnly));
    QCOMPARE(QString::fromUtf8(choice.readAll()).trimmed(), QStringLiteral("1"));
}

void UpdateStatusTest::updateOpensTerminalWithAgentCommand()
{
    QTemporaryDir temp;
    QVERIFY(temp.isValid());
    const QString base = temp.path();
    const QString root = base + QStringLiteral("/checkout");
    const QString agent = root + QStringLiteral("/tools/update/kos-update-agent.py");
    const QString record = base + QStringLiteral("/release.json");
    const QString state = base + QStringLiteral("/state");
    const QString config = base + QStringLiteral("/config");
    const QString data = base + QStringLiteral("/data");
    const QString bin = base + QStringLiteral("/bin");
    const QString calls = base + QStringLiteral("/terminal-calls");
    QVERIFY(QDir().mkpath(QFileInfo(agent).absolutePath()));
    QVERIFY(QDir().mkpath(state + QStringLiteral("/kos/update")));
    QVERIFY(QDir().mkpath(config));
    QVERIFY(QDir().mkpath(data));
    QVERIFY(QDir().mkpath(bin));

    QVERIFY(writeTestFile(agent, "# test agent\n"));
    QVERIFY(writeTestFile(record, QJsonDocument(QJsonObject{
        {QStringLiteral("version"), QStringLiteral("0.1.0")},
        {QStringLiteral("revision"), QStringLiteral("abc123")},
        {QStringLiteral("tag"), QString()},
        {QStringLiteral("sourceRoot"), root},
    }).toJson()));
    QVERIFY(writeTestFile(state + QStringLiteral("/kos/update/status.json"), QJsonDocument(QJsonObject{
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("state"), QStringLiteral("available")},
        {QStringLiteral("channel"), QStringLiteral("main")},
        {QStringLiteral("behind"), 1},
    }).toJson()));

    const QString terminal = bin + QStringLiteral("/konsole");
    const QByteArray quotedCalls = '\'' + calls.toUtf8().replace('\'', "'\\''") + '\'';
    const QByteArray script = "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + quotedCalls
        + "\nexit 0\n";
    QVERIFY(writeTestFile(terminal, script, true));
    QVERIFY(writeTestFile(config + QStringLiteral("/kdeglobals"),
                          "[General]\nTerminalApplication=konsole\n"));

    SavedEnvironment saved;
    saveStandardEnvironment(saved);
    qputenv("HOME", (base + QStringLiteral("/home")).toUtf8());
    qputenv("PATH", (bin + QStringLiteral(":") + qEnvironmentVariable("PATH")).toUtf8());
    qputenv("XDG_CONFIG_HOME", config.toUtf8());
    qputenv("XDG_DATA_HOME", data.toUtf8());
    qputenv("XDG_DATA_DIRS", data.toUtf8());
    qputenv("XDG_STATE_HOME", state.toUtf8());
    qputenv("KOS_RELEASE_RECORD", record.toUtf8());
    qunsetenv("KOS_PREFIX");

    UpdateController controller;
    QVERIFY(controller.useTerminal());
    QVERIFY(controller.canUpdate());
    controller.update();
    QTRY_VERIFY_WITH_TIMEOUT(QFileInfo::exists(calls), 5000);
    QVERIFY(controller.busy());
    QFile file(calls);
    QVERIFY(file.open(QIODevice::ReadOnly));
    const QStringList args = QString::fromUtf8(file.readAll()).split(QLatin1Char('\n'),
                                                                     Qt::SkipEmptyParts);
    QVERIFY2(args.contains(QStringLiteral("/bin/sh")), file.fileName().toLatin1().constData());
    QVERIFY(args.contains(QStringLiteral("-c")));
    QVERIFY(args.contains(QStringLiteral("--noclose")));
    QVERIFY(args.contains(agent));
    QVERIFY(args.contains(QStringLiteral("--run")));
    QVERIFY(args.contains(QStringLiteral("--channel")));
    QVERIFY(args.contains(QStringLiteral("main")));
    QVERIFY(std::any_of(args.cbegin(), args.cend(), [](const QString &arg) {
        return arg.contains(QStringLiteral("Press Enter when done"));
    }));
}

void UpdateStatusTest::updateWithoutTerminalUsesAskpass()
{
    QTemporaryDir temp;
    QVERIFY(temp.isValid());
    const QString base = temp.path();
    const QString root = base + QStringLiteral("/checkout");
    const QString agent = root + QStringLiteral("/tools/update/kos-update-agent.py");
    const QString record = base + QStringLiteral("/release.json");
    const QString state = base + QStringLiteral("/state");
    const QString config = base + QStringLiteral("/config");
    const QString data = base + QStringLiteral("/data");
    const QString bin = base + QStringLiteral("/bin");
    const QString calls = base + QStringLiteral("/agent-calls");
    const QString terminalCalls = base + QStringLiteral("/terminal-calls");
    QVERIFY(QDir().mkpath(QFileInfo(agent).absolutePath()));
    QVERIFY(QDir().mkpath(state + QStringLiteral("/kos/update")));
    QVERIFY(QDir().mkpath(config));
    QVERIFY(QDir().mkpath(data));
    QVERIFY(QDir().mkpath(bin));

    QVERIFY(writeTestFile(agent, "# test agent\n"));
    QVERIFY(writeTestFile(record, QJsonDocument(QJsonObject{
        {QStringLiteral("version"), QStringLiteral("0.1.0")},
        {QStringLiteral("revision"), QStringLiteral("abc123")},
        {QStringLiteral("tag"), QString()},
        {QStringLiteral("sourceRoot"), root},
    }).toJson()));
    QVERIFY(writeTestFile(state + QStringLiteral("/kos/update/status.json"), QJsonDocument(QJsonObject{
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("state"), QStringLiteral("available")},
        {QStringLiteral("channel"), QStringLiteral("main")},
        {QStringLiteral("behind"), 1},
    }).toJson()));

    const QByteArray quotedCalls = '\'' + calls.toUtf8().replace('\'', "'\\''") + '\'';
    QVERIFY(writeTestFile(bin + QStringLiteral("/python3"),
                          "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + quotedCalls + "\n", true));
    const QByteArray quotedTerminalCalls = '\'' + terminalCalls.toUtf8().replace('\'', "'\\''") + '\'';
    QVERIFY(writeTestFile(bin + QStringLiteral("/konsole"),
                          "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + quotedTerminalCalls + "\n", true));
    QVERIFY(writeTestFile(config + QStringLiteral("/kdeglobals"),
                          "[General]\nTerminalApplication=konsole\n"));

    SavedEnvironment saved;
    saveStandardEnvironment(saved);
    qputenv("HOME", (base + QStringLiteral("/home")).toUtf8());
    qputenv("PATH", (bin + QStringLiteral(":") + qEnvironmentVariable("PATH")).toUtf8());
    qputenv("XDG_CONFIG_HOME", config.toUtf8());
    qputenv("XDG_DATA_HOME", data.toUtf8());
    qputenv("XDG_DATA_DIRS", data.toUtf8());
    qputenv("XDG_STATE_HOME", state.toUtf8());
    qputenv("KOS_RELEASE_RECORD", record.toUtf8());
    qunsetenv("KOS_PREFIX");

    UpdateController controller;
    controller.setUseTerminal(false);
    QVERIFY(controller.canUpdate());
    controller.update();
    QTRY_VERIFY_WITH_TIMEOUT(QFileInfo::exists(calls), 5000);
    QVERIFY(controller.busy());
    QVERIFY(!QFileInfo::exists(terminalCalls));
    QFile file(calls);
    QVERIFY(file.open(QIODevice::ReadOnly));
    const QStringList args = QString::fromUtf8(file.readAll()).split(QLatin1Char('\n'),
                                                                     Qt::SkipEmptyParts);
    QVERIFY(args.contains(agent));
    QVERIFY(args.contains(QStringLiteral("--run")));
    QVERIFY(args.contains(QStringLiteral("--askpass")));
    QVERIFY(args.contains(QStringLiteral("--channel")));
    QVERIFY(args.contains(QStringLiteral("main")));
}

void UpdateStatusTest::staleRunningStatusIsNotAdopted()
{
    QTemporaryDir temp;
    QVERIFY(temp.isValid());
    const QString base = temp.path();
    const QString root = base + QStringLiteral("/checkout");
    const QString record = base + QStringLiteral("/release.json");
    const QString state = base + QStringLiteral("/state");
    const QString lockPath = state + QStringLiteral("/kos/update/agent.lock");
    QVERIFY(QDir().mkpath(root));
    QVERIFY(QDir().mkpath(QFileInfo(lockPath).absolutePath()));
    QVERIFY(writeTestFile(record, QJsonDocument(QJsonObject{
        {QStringLiteral("version"), QStringLiteral("0.1.0")},
        {QStringLiteral("revision"), QStringLiteral("abc123")},
        {QStringLiteral("tag"), QString()},
        {QStringLiteral("sourceRoot"), root},
    }).toJson()));
    QVERIFY(writeTestFile(state + QStringLiteral("/kos/update/status.json"),
                          QJsonDocument(QJsonObject{
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("state"), QStringLiteral("updating")},
        {QStringLiteral("stage"), QStringLiteral("install")},
        {QStringLiteral("channel"), QStringLiteral("main")},
    }).toJson()));

    SavedEnvironment saved;
    saveStandardEnvironment(saved);
    qputenv("HOME", (base + QStringLiteral("/home")).toUtf8());
    qputenv("XDG_CONFIG_HOME", (base + QStringLiteral("/config")).toUtf8());
    qputenv("XDG_DATA_HOME", (base + QStringLiteral("/data")).toUtf8());
    qputenv("XDG_DATA_DIRS", (base + QStringLiteral("/data")).toUtf8());
    qputenv("XDG_STATE_HOME", state.toUtf8());
    qputenv("KOS_RELEASE_RECORD", record.toUtf8());
    qunsetenv("KOS_PREFIX");

    {
        UpdateController controller;
        QVERIFY(!controller.busy());
        QVERIFY(controller.failed());
        QCOMPARE(controller.state(), QStringLiteral("failed"));
    }

    const int lock = ::open(QFile::encodeName(lockPath).constData(), O_CREAT | O_RDWR, 0600);
    QVERIFY(lock >= 0);
    QCOMPARE(::flock(lock, LOCK_EX | LOCK_NB), 0);
    {
        UpdateController controller;
        QVERIFY(controller.busy());
        QCOMPARE(controller.state(), QStringLiteral("updating"));
    }
    ::close(lock);
}

QTEST_GUILESS_MAIN(UpdateStatusTest)
#include "UpdateStatusTest.moc"
