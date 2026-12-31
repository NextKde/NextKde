#include "AppUpdateAgent.h"
#include "NativeBundle.h"

#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QLockFile>
#include <QRandomGenerator>
#include <QUuid>
#include <QtConcurrentRun>

namespace {
qint64 requestTime(const QString& name)
{
    return AppCatalog::readState(name).value("timestamp").toLongLong();
}

QString nowString()
{
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
}
}

AppUpdateAgent::AppUpdateAgent(QObject* parent) : QObject(parent)
{
    m_status = AppCatalog::readState("update-status");
    if (!m_status.contains("completedCheck"))
        m_status["completedCheck"] = QDateTime::fromString(m_status.value("finishedAt").toString(),
            Qt::ISODate).toMSecsSinceEpoch();
    m_status["running"] = false;
    m_status["fetching"] = false;
    AppCatalog::writeState("update-status", m_status);
    m_notified = AppCatalog::readState("notified");
    const auto last = QDateTime::fromString(m_status.value("finishedAt").toString(), Qt::ISODate).toSecsSinceEpoch();
    m_nextCheck = qMax(QDateTime::currentSecsSinceEpoch() + 120 + QRandomGenerator::global()->bounded(120),
        last + 6 * 3600);
    m_timer.setInterval(15000);
    connect(&m_timer, &QTimer::timeout, this, &AppUpdateAgent::tick);
    connect(&m_requests, &QFileSystemWatcher::directoryChanged, this, &AppUpdateAgent::tick);
    connect(&m_catalogRefresh, &QFutureWatcher<AppCatalog::RefreshResult>::finished, this, [this] {
        m_status["fetching"] = false;
        AppCatalog::writeState("update-status", m_status);
        if (m_pass == Pass::Widgets) finish();
        else startInventory();
    });
    connect(&m_client, &FlatpakAppsClient::changed, this, &AppUpdateAgent::inventoryFinished, Qt::QueuedConnection);
    connect(&m_development, &FlatpakAppsClient::changed, this, &AppUpdateAgent::inventoryFinished, Qt::QueuedConnection);
    connect(&m_notifications, &TaskNotifications::updatesDelivered, this, [this] {
        for (auto it = m_notificationCandidates.begin(); it != m_notificationCandidates.end(); ++it)
            m_notified[it.key()] = it.value();
        AppCatalog::writeState("notified", m_notified);
        m_notificationCandidates.clear();
    });
}

void AppUpdateAgent::startMonitoring()
{
    const auto path = AppCatalog::stateDirectory();
    if (QDir().mkpath(path)) m_requests.addPath(path);
    m_timer.start();
    tick();
}

void AppUpdateAgent::tick()
{
    if (m_pass != Pass::Idle) return;
    const auto now = QDateTime::currentSecsSinceEpoch();
    const auto preferences = AppCatalog::readState("preferences");
    if (requestTime("check-request") > m_status.value("completedCheck").toLongLong()
        || (preferences.value("automaticUpdates", true).toBool() && now >= m_nextCheck))
        start(Pass::Apps);
    else if (requestTime("widget-check-request") > m_status.value("completedWidgetCheck").toLongLong())
        start(Pass::Widgets);
    else if (requestTime("inventory-request") > m_status.value("completedInventory").toLongLong()
        || now >= m_nextInventory)
        start(Pass::Inventory);
}

void AppUpdateAgent::start(Pass pass)
{
    QLockFile mutationLock(AppCatalog::stateDirectory() + "/flatpak-mutation.lock");
    if (pass != Pass::Widgets && !mutationLock.tryLock(0)) return;
    m_pass = pass;
    m_inventoryError.clear();
    m_inventoryRetries = 0;
    if (pass == Pass::Inventory) {
        startInventory();
        return;
    }
    m_status["running"] = true;
    m_status["fetching"] = true;
    m_status["widgetsOnly"] = pass == Pass::Widgets;
    m_status["startedAt"] = nowString();
    AppCatalog::writeState("update-status", m_status);
    m_catalogRefresh.setFuture(QtConcurrent::run([pass] {
        return AppCatalog::refreshCatalog([] { return false; }, false, {}, pass == Pass::Widgets);
    }));
}

void AppUpdateAgent::startInventory()
{
    m_inventoryRequest = requestTime("inventory-request");
    m_waitingInventory = true;
    if (m_pass == Pass::Apps) m_client.scanUpdates();
    else m_client.refresh();
}

void AppUpdateAgent::inventoryFinished()
{
    if (m_waitingInventory && !m_client.querying()) {
        m_waitingInventory = false;
        // A completed mutation can supersede an inventory already in progress.
        if (requestTime("inventory-request") > m_inventoryRequest) {
            startInventory();
            return;
        }
        const auto snapshot = m_client.inventorySnapshot();
        if (snapshot.value("errorCode") == "CATALOG_BUSY" && m_inventoryRetries++ < 2) {
            QTimer::singleShot(250, this, &AppUpdateAgent::startInventory);
            return;
        }
        if (!snapshot.value("known").toBool()) {
            const auto code = snapshot.value("errorCode").toString();
            if (code == "CATALOG_BUSY") m_inventoryError = QStringLiteral("Application source configuration is busy");
            else if (code != "FLATPAK_NOT_INSTALLED")
                m_inventoryError = QStringLiteral("Could not read installed applications.");
            qWarning() << "App inventory refresh:" << snapshot.value("error").toString();
        }
        for (const auto& error : snapshot.value("scanErrors").toStringList())
            qWarning().noquote() << "App version check:" << error;
        publishNativeInventory();
        publishInventory(m_client, false);
        if (AppCatalog::developmentEnabled() && !AppCatalog::apps(true).isEmpty()) {
            m_developmentContext = AppCatalog::contextToken(true);
            m_waitingDevelopment = true;
            m_development.refresh();
        } else {
            finish();
        }
        return;
    }
    if (m_waitingDevelopment && !m_development.querying()) {
        m_waitingDevelopment = false;
        if (m_developmentContext == AppCatalog::contextToken(true)) publishInventory(m_development, true);
        finish();
    }
}

void AppUpdateAgent::publishNativeInventory()
{
    QVariantMap apps;
    m_nativeUpdates.clear();
    for (const auto &value : NativeBundle::entries()) {
        const auto entry = value.toMap();
        const auto id = entry.value("appId").toString();
        const auto state = NativeBundle::inventory(entry);
        if (!state.value("installed").toBool()) continue;
        apps[id] = QVariantMap{{"version", state.value("version")}, {"code", state.value("code")},
            {"latestVersion", state.value("latestVersion")}, {"updateAvailable", state.value("updateAvailable")},
            {"canOpen", state.value("canOpen")}, {"sha256", state.value("sha256")}};
        if (state.value("updateAvailable").toBool())
            m_nativeUpdates["native:" + id] = state.value("latestVersion").toString() + ':' + state.value("sha256").toString();
    }
    // The snapshot is informational only. The installer never accepts it as authority.
    if (!AppCatalog::writeState("native-inventory", {{"apps", apps}, {"checkedAt", nowString()}}))
        qWarning() << "Could not save native application inventory";
}

void AppUpdateAgent::publishInventory(FlatpakAppsClient& client, bool development)
{
    auto snapshot = client.inventorySnapshot();
    const auto name = development ? "development-inventory" : "app-inventory";
    const auto previous = AppCatalog::readState(name);
    const auto context = AppCatalog::contextToken(development);
    if (!snapshot.value("known").toBool() && snapshot.value("errorCode") == "CATALOG_BUSY"
        && previous.value("known").toBool() && previous.value("context") == context) return;
    auto apps = snapshot.value("apps").toMap();
    const auto previousApps = previous.value("apps").toMap();
    for (auto it = apps.begin(); it != apps.end(); ++it) {
        auto app = it.value().toMap();
        const auto prior = previousApps.value(it.key()).toMap();
        const bool checked = m_pass == Pass::Apps && !development && !app.value("update").toMap().isEmpty();
        if (app.value("update").toMap().isEmpty() && app.value("installations") == prior.value("installations"))
            app["update"] = prior.value("update");
        if (checked)
            app["lastChecked"] = nowString();
        else app["lastChecked"] = prior.value("lastChecked");
        it.value() = app;
    }
    snapshot["apps"] = apps;
    snapshot.remove("scanErrors");
    snapshot["context"] = context;
    snapshot["revision"] = QUuid::createUuid().toString(QUuid::WithoutBraces);
    if (AppCatalog::writeState(name, snapshot)) m_status["inventoryRevision"] = snapshot.value("revision");
    else qWarning() << "Could not save app inventory:" << name;
}

void AppUpdateAgent::finish()
{
    if (m_pass == Pass::Apps || m_pass == Pass::Widgets) {
        const auto result = m_catalogRefresh.result();
        m_status["widgetError"] = result.widgetError;
        if (!result.widgetError.isEmpty()) qWarning() << "Plugin catalog refresh:" << result.widgetError;
        m_status["completedWidgetCheck"] = requestTime("widget-check-request");
        if (m_pass == Pass::Apps) {
            if (!result.appError.isEmpty()) qWarning() << "App catalog refresh:" << result.appError;
            m_status["error"] = result.appError.isEmpty() ? m_inventoryError : result.appError;
            m_status["incomplete"] = !m_client.inventorySnapshot().value("scanErrors").toStringList().isEmpty();
            m_status["finishedAt"] = nowString();
            m_nextCheck = QDateTime::currentSecsSinceEpoch() + (result.appError.isEmpty() ? 6 * 3600 : 3600)
                + QRandomGenerator::global()->bounded(300);
            notifyUpdates();
            m_status["completedCheck"] = requestTime("check-request");
        }
        m_status["running"] = false;
        m_status["fetching"] = false;
    }
    if (m_pass != Pass::Widgets) {
        m_status["completedInventory"] = m_inventoryRequest;
        m_nextInventory = QDateTime::currentSecsSinceEpoch() + (m_inventoryError.isEmpty() ? 6 * 3600 : 60);
    }
    AppCatalog::writeState("update-status", m_status);
    m_client.releaseIdleWorker();
    m_development.releaseIdleWorker();
    m_pass = Pass::Idle;
    QTimer::singleShot(0, this, &AppUpdateAgent::tick);
}

void AppUpdateAgent::notifyUpdates()
{
    m_notificationCandidates.clear();
    for (auto it = m_nativeUpdates.cbegin(); it != m_nativeUpdates.cend(); ++it)
        if (m_notified.value(it.key()) != it.value()) m_notificationCandidates.insert(it.key(), it.value());
    const bool flatpakKnown = m_client.inventorySnapshot().value("known").toBool();
    for (const auto& item : AppCatalog::apps()) {
        const auto app = item.toMap();
        if (!flatpakKnown || app.value("format") != "flatpak") continue;
        const auto id = app.value("appId").toString();
        const auto update = m_client.state(id).value("update").toMap();
        if (!app.value("active").toBool() || !update.value("available").toBool()) continue;
        const auto candidate = update.value("version").toString() + ':' + update.value("commit").toString();
        if (m_notified.value(id).toString() != candidate) m_notificationCandidates[id] = candidate;
    }
    if (!m_notificationCandidates.isEmpty() && AppCatalog::readState("preferences").value("updateNotifications", true).toBool())
        m_notifications.sendUpdates(m_notificationCandidates.size());
    else m_notificationCandidates.clear();
}
