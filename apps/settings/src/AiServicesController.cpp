#include "AiServicesController.h"
#include "AgentLock.h"

#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>

#ifdef Q_OS_UNIX
#include <signal.h>
#endif

namespace {
constexpr int inspectLimitSeconds = 90;
constexpr int serviceLimitSeconds = 20 * 60;
constexpr int engineLimitSeconds = 45 * 60;
constexpr qint64 maxStatusBytes = 512 * 1024;

QString releaseRecordPath()
{
    const QString fromEnvironment = qEnvironmentVariable("KOS_RELEASE_RECORD");
    if (!fromEnvironment.isEmpty())
        return fromEnvironment;
    QString prefix = qEnvironmentVariable("KOS_PREFIX");
    if (prefix.isEmpty())
        prefix = QDir::homePath() + QStringLiteral("/.local");
    return prefix + QStringLiteral("/share/kos/release.json");
}

QString stateDirectory()
{
    const QString override = qEnvironmentVariable("KOS_AI_STATE_DIR");
    if (!override.isEmpty())
        return override;
    QString home = qEnvironmentVariable("XDG_STATE_HOME");
    if (home.isEmpty())
        home = QDir::homePath() + QStringLiteral("/.local/state");
    return home + QStringLiteral("/kos/ai");
}
} // namespace

AiServicesController::Status AiServicesController::statusFromJson(const QByteArray &json)
{
    Status status;
    const QJsonDocument document = QJsonDocument::fromJson(json);
    if (!document.isObject())
        return status;
    const QJsonObject object = document.object();
    status.valid = true;
    status.pid = object.value(QStringLiteral("pid")).toInteger(0);
    status.state = object.value(QStringLiteral("state")).toString();
    if (status.state.isEmpty())
        status.state = QStringLiteral("idle");
    status.action = object.value(QStringLiteral("action")).toString();
    status.activeTarget = object.value(QStringLiteral("activeTarget")).toString();
    status.stage = object.value(QStringLiteral("stage")).toString();
    status.progress = object.value(QStringLiteral("progress")).toDouble(-1.0);
    status.startedAt = object.value(QStringLiteral("startedAt")).toString();
    status.checkedAt = object.value(QStringLiteral("checkedAt")).toString();
    status.error = object.value(QStringLiteral("error")).toString();
    status.errorCode = object.value(QStringLiteral("errorCode")).toString();
    for (const QJsonValue &val : object.value(QStringLiteral("missingDeps")).toArray()) {
        const QString dep = val.toString();
        if (!dep.isEmpty())
            status.missingDeps.append(dep);
    }
    status.logPath = object.value(QStringLiteral("logPath")).toString();
    status.catalogUrl = object.value(QStringLiteral("catalogUrl")).toString();
    status.shellRestartRecommended = object.value(QStringLiteral("shellRestartRecommended")).toBool(false);
    status.engine = object.value(QStringLiteral("engine")).toObject().toVariantMap();
    status.services = object.value(QStringLiteral("services")).toArray().toVariantList();
    return status;
}

AiServicesController::AiServicesController(QObject *parent)
    : QObject(parent)
{
    m_stateDir = stateDirectory();
    m_statusPath = m_stateDir + QStringLiteral("/status.json");
    m_poll.setInterval(500);
    connect(&m_poll, &QTimer::timeout, this, &AiServicesController::pollTick);
    readRecord();
    readStatus();
}

bool AiServicesController::checking() const
{
    const QString act = action();
    return busy() && (act == QLatin1String("inspect") || act == QLatin1String("check-updates"));
}

QString AiServicesController::error() const
{
    if (!m_problem.isEmpty())
        return m_problem;
    return m_status.error;
}

QString AiServicesController::logPath() const
{
    if (!m_status.logPath.isEmpty() && QFileInfo::exists(m_status.logPath))
        return m_status.logPath;
    const QString fallback = m_stateDir + QStringLiteral("/agent.log");
    return QFileInfo::exists(fallback) ? fallback : QString();
}

bool AiServicesController::hasUpdates() const
{
    if (m_status.engine.value(QStringLiteral("updateAvailable")).toBool()
        || m_status.engine.value(QStringLiteral("qtRebuildNeeded")).toBool()) {
        return true;
    }
    for (const QVariant &entry : m_status.services) {
        if (entry.toMap().value(QStringLiteral("updateAvailable")).toBool())
            return true;
    }
    return false;
}

void AiServicesController::refresh()
{
    if (busy())
        return;
    launch({QStringLiteral("--inspect")}, QStringLiteral("inspect"), {}, inspectLimitSeconds);
}

void AiServicesController::checkUpdates()
{
    if (busy())
        return;
    launch({QStringLiteral("--check-updates")}, QStringLiteral("check-updates"), {}, inspectLimitSeconds);
}

void AiServicesController::installEngine()
{
    if (busy())
        return;
    launch({QStringLiteral("--install-engine")}, QStringLiteral("install-engine"),
           QStringLiteral("engine"), engineLimitSeconds);
}

void AiServicesController::rebuildEngine()
{
    if (busy())
        return;
    launch({QStringLiteral("--rebuild-engine")}, QStringLiteral("rebuild-engine"),
           QStringLiteral("engine"), engineLimitSeconds);
}

void AiServicesController::uninstallEngine(bool purgeModels)
{
    if (busy())
        return;
    QStringList args{QStringLiteral("--uninstall-engine")};
    if (purgeModels)
        args.append(QStringLiteral("--purge-models"));
    launch(args, QStringLiteral("uninstall-engine"), QStringLiteral("engine"), inspectLimitSeconds);
}

void AiServicesController::installService(const QString &id)
{
    if (busy() || id.trimmed().isEmpty())
        return;
    launch({QStringLiteral("--install-service"), id.trimmed()},
           QStringLiteral("install-service"), id.trimmed(), serviceLimitSeconds);
}

void AiServicesController::updateService(const QString &id)
{
    if (busy() || id.trimmed().isEmpty())
        return;
    launch({QStringLiteral("--update-service"), id.trimmed()},
           QStringLiteral("update-service"), id.trimmed(), serviceLimitSeconds);
}

void AiServicesController::uninstallService(const QString &id, bool purgeModels)
{
    if (busy() || id.trimmed().isEmpty())
        return;
    QStringList args{QStringLiteral("--uninstall-service"), id.trimmed()};
    if (purgeModels)
        args.append(QStringLiteral("--purge-models"));
    launch(args, QStringLiteral("uninstall-service"), id.trimmed(), inspectLimitSeconds);
}

void AiServicesController::cancel()
{
    if (!busy())
        return;
#ifdef Q_OS_UNIX
    readStatus();
    const qint64 pid = m_status.pid;
    if (pid > 0) {
        QFile cmdline(QStringLiteral("/proc/%1/cmdline").arg(pid));
        if (cmdline.open(QIODevice::ReadOnly)) {
            const QByteArray raw = cmdline.read(4096);
            if (raw.contains("kos-ai-agent.py")) {
                ::kill(static_cast<pid_t>(pid), SIGTERM);
                m_poll.start();
            }
        }
    }
#endif
}

void AiServicesController::openLog()
{
    const QString path = logPath();
    if (path.isEmpty() || !QFileInfo::exists(path))
        return;
    QDesktopServices::openUrl(QUrl::fromLocalFile(path));
}

bool AiServicesController::restartShell()
{
    const QString systemctl = QStandardPaths::findExecutable(QStringLiteral("systemctl"));
    if (systemctl.isEmpty() || !QProcess::startDetached(
            systemctl, {QStringLiteral("--user"), QStringLiteral("restart"), QStringLiteral("kos-shell.service")})) {
        fail(QStringLiteral("Failed to restart kos-shell.service."), QStringLiteral("SHELL_RESTART_FAILED"));
        return false;
    }

    m_status.shellRestartRecommended = false;
    QFile file(m_statusPath);
    if (file.open(QIODevice::ReadOnly) && file.size() <= maxStatusBytes) {
        const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
        file.close();
        if (doc.isObject()) {
            QJsonObject obj = doc.object();
            obj.insert(QStringLiteral("shellRestartRecommended"), false);
            QSaveFile save(m_statusPath);
            if (save.open(QIODevice::WriteOnly)) {
                save.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
                save.commit();
            }
        }
    }
    emit changed();
    return true;
}

void AiServicesController::readRecord()
{
    QFile file(releaseRecordPath());
    if (file.open(QIODevice::ReadOnly) && file.size() <= maxStatusBytes) {
        const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
        if (document.isObject()) {
            const QString root = document.object().value(QStringLiteral("sourceRoot")).toString();
            if (!root.isEmpty())
                m_sourceRoot = root;
        }
    }
}

AiServicesController::Status AiServicesController::loadStatus() const
{
    QFile file(m_statusPath);
    if (!file.open(QIODevice::ReadOnly) || file.size() > maxStatusBytes)
        return {};
    return statusFromJson(file.readAll());
}

void AiServicesController::readStatus()
{
    Status status = loadStatus();
    if (!status.valid)
        return;
    if (status.state == QLatin1String("busy") && !agentHoldsLock(m_stateDir)) {
        // Our own agent may not have started yet.
        if (m_active && !m_sawBusy)
            return;
        status = loadStatus();
        if (!status.valid)
            return;
        if (status.state == QLatin1String("busy") && !agentHoldsLock(m_stateDir)) {
            m_status = status;
            fail(QStringLiteral("The operation stopped before it finished."),
                 QStringLiteral("INTERRUPTED"));
            return;
        }
    }
    m_status = status;
    const bool running = m_status.state == QLatin1String("busy");
    if (running) {
        m_sawBusy = true;
        if (!m_active)
            adopt(m_status);
        return;
    }
    if (m_active) {
        const QDateTime stamp = QDateTime::fromString(
            !m_status.checkedAt.isEmpty() ? m_status.checkedAt : m_status.startedAt,
            Qt::ISODateWithMs).toUTC();
        bool fresh = m_sawBusy;
        if (!fresh && m_launchedAt.isValid()) {
            fresh = stamp.isValid()
                ? stamp >= m_launchedAt
                : QFileInfo(m_statusPath).lastModified().toUTC() >= m_launchedAt;
        }
        if (fresh) {
            const QString finishedAction = action();
            const QString finishedTarget = activeTarget();
            const bool ok = m_status.state != QLatin1String("failed")
                && m_status.state != QLatin1String("blocked");
            m_active = false;
            m_poll.stop();
            m_sawBusy = false;
            m_pendingAction.clear();
            m_pendingTarget.clear();
            emit operationFinished(finishedAction, finishedTarget, ok);
        }
    }
}

void AiServicesController::pollTick()
{
    readRecord();
    readStatus();
    if (m_active && m_deadline.isValid() && QDateTime::currentDateTime() > m_deadline) {
        fail(QStringLiteral("AI service agent timed out. Check the log and try again."));
        return;
    }
    emit changed();
}

QString AiServicesController::findAgentScript() const
{
    const QString fromEnv = qEnvironmentVariable("KOS_AI_AGENT_PATH");
    if (!fromEnv.isEmpty() && QFileInfo::exists(fromEnv))
        return fromEnv;

    const QString besideBinary = QDir::cleanPath(
        QCoreApplication::applicationDirPath() + QStringLiteral("/../libexec/kos-ai-agent.py"));
    if (QFileInfo::exists(besideBinary))
        return besideBinary;

    if (!m_sourceRoot.isEmpty()) {
        const QString fromSource = m_sourceRoot + QStringLiteral("/tools/ai/kos-ai-agent.py");
        if (QFileInfo::exists(fromSource))
            return fromSource;
    }

#ifdef SETTINGS_QML_DIR
    const QString fromCheckout = QDir::cleanPath(
        QStringLiteral(SETTINGS_QML_DIR) + QStringLiteral("/../../tools/ai/kos-ai-agent.py"));
    if (QFileInfo::exists(fromCheckout))
        return fromCheckout;
#endif
    return {};
}

void AiServicesController::launch(const QStringList &arguments, const QString &actionName,
                                  const QString &targetName, int limitSeconds)
{
    if (m_active)
        return;
    readRecord();
    const QString python = QStandardPaths::findExecutable(QStringLiteral("python3"));
    const QString agent = findAgentScript();
    m_problem.clear();
    if (python.isEmpty()) {
        fail(QStringLiteral("python3 is required to manage AI services."), QStringLiteral("MISSING_PYTHON"));
        return;
    }
    if (agent.isEmpty()) {
        fail(QStringLiteral("AI service agent script could not be found."), QStringLiteral("MISSING_AGENT"));
        return;
    }

    m_pendingAction = actionName;
    m_pendingTarget = targetName;
    m_deadline = QDateTime::currentDateTime().addSecs(limitSeconds);
    m_launchedAt = QDateTime::currentDateTimeUtc();
    m_sawBusy = false;
    m_active = true;
    m_poll.start();

    QStringList fullArgs{agent};
    fullArgs.append(arguments);
    const QString workDir = !m_sourceRoot.isEmpty() && QFileInfo(m_sourceRoot).isDir()
        ? m_sourceRoot
        : QDir::homePath();
    if (QProcess::startDetached(python, fullArgs, workDir)) {
        emit changed();
    } else {
        fail(QStringLiteral("Could not launch the AI service agent."));
    }
}

void AiServicesController::adopt(const Status &status)
{
    m_active = true;
    m_launchedAt = QDateTime();
    m_pendingAction = status.action;
    m_pendingTarget = status.activeTarget;
    const QDateTime started = QDateTime::fromString(status.startedAt, Qt::ISODateWithMs);
    m_deadline = (started.isValid() ? started : QDateTime::currentDateTime()).addSecs(engineLimitSeconds);
    m_poll.start();
}

void AiServicesController::fail(const QString &message, const QString &code)
{
    const QString act = action();
    const QString tgt = activeTarget();
    m_active = false;
    m_poll.stop();
    m_pendingAction.clear();
    m_pendingTarget.clear();
    m_problem = message;
    m_status.state = QStringLiteral("failed");
    m_status.errorCode = code;
    emit changed();
    emit operationFinished(act, tgt, false);
}
