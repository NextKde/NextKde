#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

// Front end for the out-of-process AI engine and model service agent
// (tools/ai/kos-ai-agent.py). Reads status.json, starts agent actions, and
// opens the current agent log without invoking privileged commands.
class AiServicesController final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(bool checking READ checking NOTIFY changed)
    Q_PROPERTY(QString action READ action NOTIFY changed)
    Q_PROPERTY(QString activeTarget READ activeTarget NOTIFY changed)
    Q_PROPERTY(QString stage READ stage NOTIFY changed)
    Q_PROPERTY(double progress READ progress NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(QString errorCode READ errorCode NOTIFY changed)
    Q_PROPERTY(QStringList missingDeps READ missingDeps NOTIFY changed)
    Q_PROPERTY(QString logPath READ logPath NOTIFY changed)
    Q_PROPERTY(QString catalogUrl READ catalogUrl NOTIFY changed)
    Q_PROPERTY(QVariantMap engine READ engine NOTIFY changed)
    Q_PROPERTY(QVariantList services READ services NOTIFY changed)
    Q_PROPERTY(bool hasUpdates READ hasUpdates NOTIFY changed)
    Q_PROPERTY(bool shellRestartRecommended READ shellRestartRecommended NOTIFY changed)
public:
    struct Status {
        bool valid = false;
        qint64 pid = 0;
        QString state = QStringLiteral("idle");
        QString action;
        QString activeTarget;
        QString stage;
        double progress = -1.0;
        QString startedAt;
        QString checkedAt;
        QString error;
        QString errorCode;
        QStringList missingDeps;
        QString logPath;
        QString catalogUrl;
        bool shellRestartRecommended = false;
        QVariantMap engine;
        QVariantList services;
    };

    static Status statusFromJson(const QByteArray &json);

    explicit AiServicesController(QObject *parent = nullptr);

    bool busy() const { return m_active || m_status.state == QLatin1String("busy"); }
    bool checking() const;
    QString action() const { return m_active && !m_pendingAction.isEmpty() ? m_pendingAction : m_status.action; }
    QString activeTarget() const { return m_active && !m_pendingTarget.isEmpty() ? m_pendingTarget : m_status.activeTarget; }
    QString stage() const { return m_status.stage; }
    double progress() const { return m_status.progress; }
    QString error() const;
    QString errorCode() const { return m_status.errorCode; }
    QStringList missingDeps() const { return m_status.missingDeps; }
    QString logPath() const;
    QString catalogUrl() const { return m_status.catalogUrl; }
    QVariantMap engine() const { return m_status.engine; }
    QVariantList services() const { return m_status.services; }
    bool hasUpdates() const;
    bool shellRestartRecommended() const { return m_status.shellRestartRecommended; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void checkUpdates();
    Q_INVOKABLE void installEngine();
    Q_INVOKABLE void rebuildEngine();
    Q_INVOKABLE void uninstallEngine(bool purgeModels = false);
    Q_INVOKABLE void installService(const QString &id);
    Q_INVOKABLE void updateService(const QString &id);
    Q_INVOKABLE void uninstallService(const QString &id, bool purgeModels = false);
    Q_INVOKABLE void cancel();
    Q_INVOKABLE void openLog();
    Q_INVOKABLE bool restartShell();

signals:
    void changed();
    void operationFinished(const QString &action, const QString &target, bool ok);

private:
    void readRecord();
    void readStatus();
    void pollTick();
    void launch(const QStringList &arguments, const QString &actionName,
                const QString &targetName, int limitSeconds);
    Status loadStatus() const;
    void adopt(const Status &status);
    void fail(const QString &message, const QString &code = QStringLiteral("AGENT_ERROR"));
    QString findAgentScript() const;

    Status m_status;
    QTimer m_poll;
    QDateTime m_deadline;
    QDateTime m_launchedAt;
    QString m_stateDir;
    QString m_statusPath;
    QString m_sourceRoot;
    QString m_pendingAction;
    QString m_pendingTarget;
    QString m_problem;
    bool m_active = false;
    bool m_sawBusy = false;
};
