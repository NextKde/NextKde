#include "UpdateController.h"
#include "AgentLock.h"

#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>
#include <QUrl>
#include <KTerminalLauncherJob>

namespace {
constexpr int checkLimitSeconds = 5 * 60;
constexpr int updateLimitSeconds = 90 * 60;
constexpr int statusBytes = 256 * 1024;

QString shellQuote(const QString &value)
{
    QString escaped = value;
    escaped.replace(QLatin1Char('\''), QStringLiteral("'\\''"));
    return QLatin1Char('\'') + escaped + QLatin1Char('\'');
}

// KTerminalLauncherJob splits this string like a shell after appending it to
// " -e ", so every argument is quoted and a wrapping shell prints the result
// and waits before the session exits.
QString updateTerminalCommand(const QString &python, const QString &agent, const QString &channel)
{
    const QString script = QStringLiteral(
        "\"$@\"; status=$?; printf \"\\nUpdate finished (exit %s). Press Enter when done... \" "
        "\"$status\"; read -r _");
    const QStringList parts = {
        shellQuote(QStringLiteral("/bin/sh")), QStringLiteral("-c"), shellQuote(script),
        QStringLiteral("sh"), shellQuote(python), shellQuote(agent),
        shellQuote(QStringLiteral("--run")), shellQuote(QStringLiteral("--channel")),
        shellQuote(channel),
    };
    return parts.join(QLatin1Char(' '));
}

// Same resolution order as the agent and tools/kosctl, so both sides open the
// same record without a shared library.
QString releaseRecordPath()
{
    const QString fromEnvironment = qEnvironmentVariable("KOS_RELEASE_RECORD");
    if (!fromEnvironment.isEmpty()) return fromEnvironment;
    QString prefix = qEnvironmentVariable("KOS_PREFIX");
    if (prefix.isEmpty()) prefix = QDir::homePath() + QStringLiteral("/.local");
    return prefix + QStringLiteral("/share/kos/release.json");
}

QString stateDirectory()
{
    QString home = qEnvironmentVariable("XDG_STATE_HOME");
    if (home.isEmpty()) home = QDir::homePath() + QStringLiteral("/.local/state");
    return home + QStringLiteral("/kos/update");
}

QString configFilePath(const QString &name)
{
    QString config = qEnvironmentVariable("XDG_CONFIG_HOME");
    if (config.isEmpty()) config = QDir::homePath() + QStringLiteral("/.config");
    return config + QStringLiteral("/kos/") + name;
}

bool isKnownChannel(const QString &channel)
{
    return channel == QLatin1String("stable") || channel == QLatin1String("main");
}
}

UpdateController::Status UpdateController::statusFromJson(const QByteArray &json)
{
    Status status;
    const QJsonDocument document = QJsonDocument::fromJson(json);
    if (!document.isObject()) return status;
    const QJsonObject object = document.object();
    status.valid = true;
    status.state = object.value(QStringLiteral("state")).toString();
    if (status.state.isEmpty()) status.state = QStringLiteral("idle");
    status.stage = object.value(QStringLiteral("stage")).toString();
    status.startedAt = object.value(QStringLiteral("startedAt")).toString();
    status.branch = object.value(QStringLiteral("branch")).toString();
    status.upstream = object.value(QStringLiteral("upstream")).toString();
    status.channel = object.value(QStringLiteral("channel")).toString();
    status.logPath = object.value(QStringLiteral("logPath")).toString();
    status.error = object.value(QStringLiteral("error")).toString();
    status.behind = object.value(QStringLiteral("behind")).toInt();
    status.needsRestart = object.value(QStringLiteral("needsRestart")).toBool();
    status.sourceAhead = object.value(QStringLiteral("sourceAhead")).toBool();
    return status;
}

UpdateController::UpdateController(QObject *parent)
    : QObject(parent)
{
    m_stateDir = stateDirectory();
    m_statusPath = m_stateDir + QStringLiteral("/status.json");
    m_poll.setInterval(1000);
    connect(&m_poll, &QTimer::timeout, this, &UpdateController::refresh);
    QFile channelFile(configFilePath(QStringLiteral("update-channel")));
    if (channelFile.open(QIODevice::ReadOnly) && channelFile.size() <= 32) {
        const QString saved = QString::fromUtf8(channelFile.readAll()).trimmed();
        if (isKnownChannel(saved)) {
            m_channel = saved;
            m_channelSaved = true;
        }
    }
    QFile terminalFile(configFilePath(QStringLiteral("update-terminal")));
    if (terminalFile.open(QIODevice::ReadOnly) && terminalFile.size() <= 8) {
        const QString saved = QString::fromUtf8(terminalFile.readAll()).trimmed();
        if (saved == QLatin1String("0") || saved == QLatin1String("1"))
            m_useTerminal = saved == QLatin1String("1");
    }
    readRecord();
    readStatus();
}

QString UpdateController::error() const
{
    if (!m_problem.isEmpty()) return m_problem;
    if (!m_status.error.isEmpty()) return m_status.error;
    return m_configError;
}

QString UpdateController::logPath() const
{
    // Only expose a path once the agent has written the file: a path that opens
    // nothing would show a working-looking button that does nothing.
    if (!m_status.logPath.isEmpty() && QFileInfo::exists(m_status.logPath))
        return m_status.logPath;
    const QString fallback = m_stateDir + QStringLiteral("/agent.log");
    return QFileInfo::exists(fallback) ? fallback : QString();
}

void UpdateController::setChannel(const QString &channel)
{
    if (m_active || !isKnownChannel(channel) || channel == m_channel) return;
    m_channel = channel;
    m_channelSaved = true;
    const QString path = configFilePath(QStringLiteral("update-channel"));
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (file.open(QIODevice::WriteOnly)) {
        file.write(m_channel.toUtf8() + '\n');
        file.commit();
    }
    // A result from the previous channel no longer applies; a finished update
    // still needs its restart.
    const bool needsRestart = m_status.needsRestart;
    m_status = Status();
    m_status.needsRestart = needsRestart;
    m_problem.clear();
    emit changed();
}

void UpdateController::setUseTerminal(bool useTerminal)
{
    if (m_active || useTerminal == m_useTerminal) return;
    m_useTerminal = useTerminal;
    const QString path = configFilePath(QStringLiteral("update-terminal"));
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (file.open(QIODevice::WriteOnly)) {
        file.write(m_useTerminal ? "1\n" : "0\n");
        file.commit();
    }
    emit changed();
}

void UpdateController::check()
{
    launch(QStringLiteral("--check"), checkLimitSeconds);
}

void UpdateController::update()
{
    if (canUpdate()) launch(QStringLiteral("--run"), updateLimitSeconds, m_useTerminal);
}

void UpdateController::restart()
{
    if (m_sourceRoot.isEmpty()) return;
    const QString kosctl = m_sourceRoot + QStringLiteral("/tools/kosctl");
    if (!QProcess::startDetached(kosctl, {QStringLiteral("start")}, m_sourceRoot)) {
        m_problem = QStringLiteral("Could not start kosctl to restart KOS.");
        emit changed();
        return;
    }
    m_restarted = true;
    emit changed();
}

void UpdateController::openLog()
{
    const QString path = logPath();
    if (path.isEmpty() || !QFileInfo::exists(path)) return;
    QDesktopServices::openUrl(QUrl::fromLocalFile(path));
}

void UpdateController::readRecord()
{
    m_configError.clear();
    // A missing record is normal while kosctl install rewrites it; keep the last
    // known paths instead of blanking them for that second.
    QFile file(releaseRecordPath());
    if (file.open(QIODevice::ReadOnly) && file.size() <= statusBytes) {
        const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
        if (document.isObject()) {
            const QJsonObject record = document.object();
            m_currentVersion = record.value(QStringLiteral("version")).toString();
            m_currentRevision = record.value(QStringLiteral("revision")).toString();
            m_currentTag = record.value(QStringLiteral("tag")).toString();
            m_sourceRoot = record.value(QStringLiteral("sourceRoot")).toString();
            if (!m_channelSaved) {
                const QString tag = record.value(QStringLiteral("tag")).toString();
                m_channel = tag.isEmpty() ? QStringLiteral("main")
                                          : QStringLiteral("stable");
            }
        }
    }
    // Installs made before kosctl recorded sourceRoot land here: there is nothing
    // safe to update until the user runs install once from the checkout.
    if (m_sourceRoot.isEmpty()) {
        m_configError = QFileInfo::exists(QStringLiteral("/etc/NIXOS"))
            ? QStringLiteral("NixOS manages KOS updates through its flake/NixOS module; "
                             "in-app source updates are unavailable.")
            : QStringLiteral("This KOS install does not record its source "
                             "checkout. Run ./tools/kosctl install once, then "
                             "reopen Settings.");
    } else if (!QFileInfo(m_sourceRoot).isDir()) {
        m_configError = QStringLiteral("The recorded source checkout (%1) is gone. "
                                       "Run ./tools/kosctl install from a valid checkout.")
                            .arg(m_sourceRoot);
    }
}

UpdateController::Status UpdateController::loadStatus() const
{
    QFile file(m_statusPath);
    if (!file.open(QIODevice::ReadOnly) || file.size() > statusBytes) return {};
    Status status = statusFromJson(file.readAll());
    // A result for another channel does not describe this one: stay idle until
    // the agent writes for the selected channel. Old files without the key load.
    if (!status.channel.isEmpty() && !m_channel.isEmpty() && status.channel != m_channel)
        return {};
    return status;
}

bool UpdateController::Status::running() const
{
    return state == QLatin1String("checking") || state == QLatin1String("updating");
}

void UpdateController::readStatus()
{
    Status status = loadStatus();
    if (!status.valid) return;
    if (status.running() && !agentHoldsLock(m_stateDir)) {
        // Our own agent may not have started yet.
        if (m_active && !m_sawBusy) return;
        status = loadStatus();
        if (!status.valid) return;
        if (status.running() && !agentHoldsLock(m_stateDir)) {
            m_status = status;
            fail(QStringLiteral("The update agent stopped before it finished. See the log, "
                                "then check again."));
            return;
        }
    }
    m_status = status;
    if (m_status.state != QLatin1String("updated")) m_restarted = false;
    if (m_status.running()) {
        // Adopt a run started by another Settings window or by the previous one.
        m_sawBusy = true;
        if (!m_active) adopt(m_status);
        return;
    }
    // Before the agent's first write the file still holds the previous result.
    // Ignore it unless it was written for this run: a fast check can finish
    // before the poll ever sees "checking", and its startedAt (or, failing that,
    // a newer mtime) is what tells the two apart.
    if (m_active) {
        const QDateTime started
            = QDateTime::fromString(m_status.startedAt, Qt::ISODate).toUTC();
        bool fresh = m_sawBusy;
        if (!fresh && m_launchedAt.isValid()) {
            fresh = started.isValid()
                ? started >= m_launchedAt
                : QFileInfo(m_statusPath).lastModified().toUTC() >= m_launchedAt;
        }
        // A run repeats the check before it merges, so "available" is only a
        // waypoint there: the install has not started yet and the agent may
        // still be waiting for the sudo prompt.
        const bool waypoint = m_mode == QLatin1String("--run")
            && m_status.state == QLatin1String("available");
        if (fresh && !waypoint) {
            m_active = false;
            m_poll.stop();
            m_sawBusy = false;
        }
    }
}

void UpdateController::refresh()
{
    readRecord();
    readStatus();
    if (m_active && m_deadline.isValid() && QDateTime::currentDateTime() > m_deadline) {
        fail(QStringLiteral("The update agent stopped reporting progress. See the log, "
                            "then check again."));
        return;
    }
    emit changed();
}

void UpdateController::launch(const QString &mode, int limitSeconds, bool terminal)
{
    if (m_active) return;
    readRecord();
    if (!m_configError.isEmpty()) {
        emit changed();
        return;
    }
    const QString python = QStandardPaths::findExecutable(QStringLiteral("python3"));
    const QString agent = m_sourceRoot + QStringLiteral("/tools/update/kos-update-agent.py");
    m_problem.clear();
    if (python.isEmpty()) {
        fail(QStringLiteral("python3 is required to run the update agent."));
        return;
    }
    if (!QFileInfo::exists(agent)) {
        fail(QStringLiteral("The update agent is missing from this checkout. Run "
                            "./tools/kosctl install."));
        return;
    }
    m_deadline = QDateTime::currentDateTime().addSecs(limitSeconds);
    m_mode = mode;
    m_launchedAt = QDateTime::currentDateTimeUtc();
    m_sawBusy = false;
    m_restarted = false;
    m_active = true;
    m_poll.start();
    const QStringList args = {agent, mode, QStringLiteral("--channel"), m_channel};
    QStringList detachedArgs = args;
    if (mode == QLatin1String("--run"))
        detachedArgs.append(QStringLiteral("--askpass"));
    if (terminal) {
        const QString command = updateTerminalCommand(python, agent, m_channel);
        const QString root = m_sourceRoot;
        auto *job = new KTerminalLauncherJob(command, this);
        connect(job, &KJob::result, this, [this, job, python, detachedArgs, root] {
            if (job->error() == KJob::NoError) return;
            // No terminal available: the update still works from Settings.
            if (!m_active || m_mode != QLatin1String("--run")) return;
            if (!QProcess::startDetached(python, detachedArgs, root))
                fail(QStringLiteral("Could not start the update agent."));
        });
        job->start();
        emit changed();
        return;
    }
    if (QProcess::startDetached(python, detachedArgs, m_sourceRoot))
        emit changed();
    else fail(QStringLiteral("Could not start the update agent."));
}

void UpdateController::adopt(const Status &status)
{
    m_active = true;
    // Adopted run: no click of ours to compare against, but its busy state was
    // already seen, so readStatus clears it on the first terminal write.
    m_launchedAt = QDateTime();
    m_mode = status.state == QLatin1String("checking") ? QStringLiteral("--check")
                                                       : QStringLiteral("--run");
    const int limit = status.state == QLatin1String("checking") ? checkLimitSeconds
                                                                : updateLimitSeconds;
    const QDateTime started = QDateTime::fromString(status.startedAt, Qt::ISODate);
    m_deadline = (started.isValid() ? started : QDateTime::currentDateTime()).addSecs(limit);
    m_poll.start();
}

void UpdateController::fail(const QString &message)
{
    m_active = false;
    m_poll.stop();
    m_problem = message;
    m_status.state = QStringLiteral("failed");
    emit changed();
}
