#include "SettingsBridge.h"
#include "ShellIpcClient.h"

#include <QDir>
#include <QFile>
#include <QFileDevice>
#include <QFileInfo>
#include <QProcess>
#include <QProcessEnvironment>
#include <QStandardPaths>
#include <QTimer>

#include <csignal>
#include <unistd.h>

namespace {

constexpr int kOutputThrottleMs = 120;
constexpr int kStopOnCloseMs = 10000;

// The process group includes the build pipeline and password prompt. Never
// signal our own group, even if cancellation arrives before exec completes.
void stopRebuild(QProcess* process)
{
    const auto pid = static_cast<pid_t>(process->processId());
    if (pid > 1 && ::kill(-pid, SIGTERM) != 0)
        process->terminate();
}

// sudo -A runs SUDO_ASKPASS with the sudo prompt as its first argument.
// kdialog --password takes the prompt text as the dialog label, so the prompt
// sudo passes is what the dialog shows, and the title identifies the operation.
QString writeAskPass(const QString& kdialog)
{
    if (kdialog.isEmpty())
        return {};
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    if (dir.isEmpty())
        return {};
    QDir().mkpath(dir);
    const QString script = QDir(dir).filePath(QStringLiteral("kwin-rebuild-askpass.sh"));
    QFile file(script);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return {};
    const QByteArray body = QStringLiteral(
        "#!/bin/sh\nexec \"%1\" --title \"KOS KWin Plugin Rebuild\" --password \"$1\" 2>/dev/null\n")
        .arg(kdialog)
        .toUtf8();
    file.write(body);
    file.close();
    // sudo runs the askpass as the invoking user; keep it private and just
    // executable enough for sudo to exec it.
    QFile::setPermissions(script,
        QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
    return script;
}

} // namespace

bool SettingsBridge::kwinRebuildRunning() const
{
    return m_kwinRebuildProcess != nullptr;
}

QString SettingsBridge::kwinRebuildLog() const
{
    return m_kwinRebuildLog;
}

QString SettingsBridge::kwinRebuildSummary() const
{
    return m_kwinRebuildSummary;
}

bool SettingsBridge::kwinRebuildFailed() const
{
    return m_kwinRebuildFailed;
}

QString SettingsBridge::kwinRebuildSourceRoot() const
{
    // The Shell directory this window talks to names a checkout when the
    // session is a development one; the checkout root is one level up and
    // holds tools/kosctl. An installed shell is a destination, not an edit
    // surface, and has no checkout to rebuild from.
    if (m_sessionShellDir.isEmpty()
        || ShellIpcClient::isInstalledShellDirectory(m_sessionShellDir))
        return {};
    const QString root
        = QDir::cleanPath(QDir(m_sessionShellDir).filePath(QStringLiteral("..")));
    if (QFileInfo::exists(QDir(root).filePath(QStringLiteral("tools/kosctl"))))
        return root;
    return {};
}

void SettingsBridge::rebuildKwinPlugins()
{
    if (kwinRebuildRunning())
        return;

    // The page translates the summary, so it stays an English source string.
    const auto refuse = [this](const QString& reason) {
        m_kwinRebuildLog.clear();
        m_kwinRebuildSummary = reason;
        m_kwinRebuildFailed = true;
        emit kwinRebuildLogChanged();
        emit kwinRebuildSummaryChanged();
    };
    const QString root = kwinRebuildSourceRoot();
    if (root.isEmpty()) {
        refuse(QStringLiteral("Could not locate the NextKde checkout. Open the settings "
            "from a development session (./tools/kosctl dev settings), or run "
            "./tools/kosctl kwin-rebuild from your checkout."));
        return;
    }
    const QString kosctl = QDir(root).filePath(QStringLiteral("tools/kosctl"));

    const QString kdialog = QStandardPaths::findExecutable(QStringLiteral("kdialog"));
    const QString askpass = writeAskPass(kdialog);
    if (askpass.isEmpty()) {
        refuse(QStringLiteral("KDialog was not found; install the kdialog package so the "
            "administrator password can be prompted for."));
        return;
    }

    auto* process = new QProcess(this);
    m_kwinRebuildProcess = process;
    m_kwinRebuildCancelled = false;
    m_kwinRebuildFailed = false;
    m_kwinRebuildLog.clear();
    m_kwinRebuildSummary.clear();
    emit kwinRebuildLogChanged();
    emit kwinRebuildSummaryChanged();

    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("KOS_BUILD_KWIN_PLUGINS"), QStringLiteral("ON"));
    env.insert(QStringLiteral("KOS_SUDO_ASKPASS"), QStringLiteral("1"));
    env.insert(QStringLiteral("SUDO_ASKPASS"), askpass);
    process->setProcessEnvironment(env);
    process->setWorkingDirectory(root);
    process->setProcessChannelMode(QProcess::MergedChannels);
    process->setChildProcessModifier([] {
        if (::setpgid(0, 0) != 0)
            ::_exit(126);
    });
    connect(process, &QProcess::started, this, [this, process] {
        if (m_kwinRebuildCancelled)
            stopRebuild(process);
    });

    // Throttle the log so a chatty build does not repaint the page on every
    // line. The timer is owned by the process and dies with it.
    auto* throttle = new QTimer(process);
    throttle->setSingleShot(true);
    throttle->setInterval(kOutputThrottleMs);
    m_kwinRebuildOutputPending = false;
    connect(throttle, &QTimer::timeout, this, [this] {
        m_kwinRebuildOutputPending = false;
        emit kwinRebuildLogChanged();
    });
    auto appendOutput = [this, throttle] {
        if (!m_kwinRebuildProcess)
            return;
        m_kwinRebuildLog += QString::fromUtf8(m_kwinRebuildProcess->readAll());
        if (!m_kwinRebuildOutputPending) {
            m_kwinRebuildOutputPending = true;
            throttle->start();
        }
    };
    connect(process, &QProcess::readyReadStandardOutput, this, appendOutput);

    enum class Outcome { Done, Cancelled, Failed };
    auto finish = [this, process, throttle](Outcome outcome, const QString& summary) {
        if (m_kwinRebuildProcess != process)
            return;
        throttle->stop();
        m_kwinRebuildLog += QString::fromUtf8(process->readAll());
        if (outcome == Outcome::Failed && process->exitStatus() == QProcess::NormalExit
            && process->exitCode() != 0)
            m_kwinRebuildLog += QStringLiteral("\nexit %1").arg(process->exitCode());
        m_kwinRebuildSummary = summary;
        m_kwinRebuildFailed = outcome == Outcome::Failed;
        m_kwinRebuildProcess = nullptr;
        emit kwinRebuildLogChanged();
        emit kwinRebuildSummaryChanged();
        emit kwinRebuildRunningChanged();
        process->deleteLater();
        // Refresh the ABI status so the page reflects the new install.
        if (outcome == Outcome::Done)
            integrationSnapshot();
    };
    connect(process, &QProcess::finished, this,
        [this, finish](int exitCode, QProcess::ExitStatus status) {
            if (status == QProcess::NormalExit && exitCode == 0) {
                finish(Outcome::Done, QStringLiteral("KWin plugins rebuilt. Log out and back in "
                    "so the compositor loads them."));
            } else if (m_kwinRebuildCancelled && status == QProcess::CrashExit
                && exitCode == SIGTERM) {
                finish(Outcome::Cancelled, QStringLiteral("Rebuild cancelled."));
            } else if (status != QProcess::NormalExit) {
                finish(Outcome::Failed,
                    QStringLiteral("Rebuild was interrupted before completing."));
            } else {
                finish(Outcome::Failed, QStringLiteral("Rebuild failed."));
            }
        });
    connect(process, &QProcess::errorOccurred, this,
        [this, process, finish](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart && m_kwinRebuildProcess == process) {
                m_kwinRebuildLog += process->errorString();
                finish(Outcome::Failed, QStringLiteral("Could not start tools/kosctl. Run it from "
                    "a terminal to see why."));
            }
        });

    process->start(kosctl, { QStringLiteral("kwin-rebuild") });
    emit kwinRebuildRunningChanged();
}

void SettingsBridge::cancelKwinRebuild()
{
    if (!m_kwinRebuildProcess)
        return;
    m_kwinRebuildCancelled = true;
    if (m_kwinRebuildProcess->state() == QProcess::Running)
        stopRebuild(m_kwinRebuildProcess);
}

void SettingsBridge::stopKwinRebuildOnClose()
{
    auto* process = m_kwinRebuildProcess;
    if (!process)
        return;
    process->disconnect(this);
    // waitForFinished can drive timers and signals during bridge destruction.
    for (auto* timer : process->findChildren<QTimer*>())
        timer->stop();
    if (process->state() == QProcess::Starting)
        process->waitForStarted(kStopOnCloseMs);
    stopRebuild(process);
    process->waitForFinished(kStopOnCloseMs);
}
