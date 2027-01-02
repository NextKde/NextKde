#pragma once
#include "AppCatalog.h"
#include "FlatpakAppsClient.h"
#include "TaskNotifications.h"
#include <QFileSystemWatcher>
#include <QFutureWatcher>
#include <QTimer>

// Owns session-wide app inventory and catalog refreshes.
class AppUpdateAgent final : public QObject {
    Q_OBJECT
public:
    explicit AppUpdateAgent(QObject* parent = nullptr);
    void startMonitoring();
private:
    friend class AppUpdateAgentTest;
    enum class Pass { Idle, Apps, Widgets, Inventory };
    void tick();
    void start(Pass pass);
    void startInventory();
    void inventoryFinished();
    void publishNativeInventory();
    void publishInventory(FlatpakAppsClient& client, bool development);
    void finish();
    void notifyUpdates();
    FlatpakAppsClient m_client;
    FlatpakAppsClient m_development{this, true};
    TaskNotifications m_notifications;
    QFutureWatcher<AppCatalog::RefreshResult> m_catalogRefresh;
    QFileSystemWatcher m_requests;
    QTimer m_timer;
    QVariantMap m_status, m_notified, m_notificationCandidates, m_nativeUpdates;
    QString m_inventoryError, m_developmentContext;
    Pass m_pass = Pass::Idle;
    bool m_waitingInventory = false;
    bool m_waitingDevelopment = false;
    int m_inventoryRetries = 0;
    qint64 m_nextCheck = 0, m_nextInventory = 0, m_inventoryRequest = 0;
};
