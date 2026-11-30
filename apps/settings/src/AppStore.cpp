#include "AppStore.h"
#include "AppCatalog.h"
#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QProcess>
#include <QLockFile>

// All catalogue entries use the same Flatpak lifecycle. Native installations
// may coexist; they neither block Flatpak operations nor act as launch fallbacks.
AppStore::AppStore(QObject* parent)
    : QObject(parent), m_independent(this), m_development(this, true), m_widgets(this)
{
    connect(&m_independent, &IndependentApps::changed, this, &AppStore::changed);
    connect(&m_independent, &IndependentApps::taskFinished, this, &AppStore::taskFinished);
    connect(&m_development, &IndependentApps::changed, this, &AppStore::changed);
    connect(&m_development, &IndependentApps::taskFinished, this, &AppStore::taskFinished);
    connect(&m_development, &IndependentApps::taskFinished, this, &AppStore::requestInventory);
    connect(&m_independent, &IndependentApps::taskFinished, this, &AppStore::requestInventory);
    connect(&m_widgets, &WidgetPackages::changed, this, &AppStore::changed);
    connect(&m_widgets, &WidgetPackages::taskFinished, this, &AppStore::taskFinished);
    connect(&m_widgets, &WidgetPackages::importPrepared, this, &AppStore::widgetImportPrepared);
    connect(&m_widgets, &WidgetPackages::importFinished, this, &AppStore::widgetImportFinished);
    // The agent publishes update results in a separate process. Watch the directory
    // because the state file is replaced atomically after each check.
    const auto stateDir = AppCatalog::stateDirectory();
    if (QDir().mkpath(stateDir)) m_updateFiles.addPath(stateDir);
    m_agentStatus = AppCatalog::readState("update-status");
    connect(&m_updateFiles, &QFileSystemWatcher::directoryChanged, this, &AppStore::agentStateChanged);
}

void AppStore::agentStateChanged()
{
    const auto status = AppCatalog::readState("update-status");
    if (status == m_agentStatus) return;
    const bool wasFetching = catalogFetching();
    const bool finishedApps = status.value("finishedAt") != m_agentStatus.value("finishedAt");
    const bool finishedWidgets = status.value("completedWidgetCheck") != m_agentStatus.value("completedWidgetCheck");
    const bool updatedInventory = status.value("inventoryRevision") != m_agentStatus.value("inventoryRevision");
    m_agentStatus = status;
    if (m_appRequest && status.value("completedCheck").toLongLong() >= m_appRequest) {
        m_appRequest = 0;
        m_catalogError = status.value("error").toString();
    }
    if (!m_joinedCheck.isEmpty() && (!status.value("running").toBool() || status.value("startedAt") != m_joinedCheck)) {
        m_joinedCheck.clear();
        m_catalogError = status.value("error").toString();
    }
    if (m_widgetRequest && status.value("completedWidgetCheck").toLongLong() >= m_widgetRequest) {
        m_widgetRequest = 0;
        m_widgetCatalogError = status.value("widgetError").toString();
    }
    if (wasFetching != catalogFetching()) emit catalogFetchingChanged();
    if (updatedInventory || finishedApps) refreshApps();
    if (finishedApps || finishedWidgets) refreshWidgets();
    emit changed();
}

bool AppStore::catalogFetching() const
{
    return catalogBusy() && m_agentStatus.value("fetching").toBool()
        && (!(m_appRequest || !m_joinedCheck.isEmpty()) || !m_agentStatus.value("widgetsOnly").toBool());
}

AppStore::~AppStore() = default;
QVariantList AppStore::apps() const { return m_independent.apps(); }
QVariantList AppStore::widgets() const { return m_widgets.widgets(); }
QVariantMap AppStore::music() const
{
    for (const auto& app : apps())
        if (app.toMap().value("id").toString() == "kmusic") return app.toMap();
    return {};
}
bool AppStore::anyBusy() const { return m_independent.busy() || m_development.busy() || m_widgets.busy(); }
bool AppStore::hasActiveMutation() const { return m_independent.hasActiveMutation() || m_development.hasActiveMutation() || m_widgets.hasActiveMutation(); }
void AppStore::refresh()
{
    refreshApps();
    refreshWidgets();
}
void AppStore::refreshApps()
{
    m_independent.reloadCatalog();
    if (developmentEnabled()) m_development.reloadCatalog();
}
void AppStore::refreshWidgets() { if (!m_widgets.busy()) m_widgets.refresh(); }
void AppStore::install() { install("kmusic"); }
void AppStore::uninstall() { uninstall("kmusic"); }
void AppStore::cancel() { cancel("kmusic"); }
void AppStore::open() { open("kmusic"); }
void AppStore::openLog() { openLog("kmusic"); }
void AppStore::openRepository() { openRepository("kmusic"); }
void AppStore::install(const QString& id) { if (!anyBusy()) appsFor(id).perform(id, "install"); }
void AppStore::uninstall(const QString& id) { if (!anyBusy()) appsFor(id).perform(id, "uninstall"); }
void AppStore::update(const QString& id) { if (!anyBusy()) appsFor(id).perform(id, "update"); }
void AppStore::installWidget(const QString& id) { if (!anyBusy()) m_widgets.perform(id, "install"); }
void AppStore::updateWidget(const QString& id) { if (!anyBusy()) m_widgets.perform(id, "update"); }
void AppStore::uninstallWidget(const QString& id) { if (!anyBusy()) m_widgets.perform(id, "uninstall"); }
void AppStore::cancelWidget(const QString& id) { m_widgets.cancel(id); }
void AppStore::openWidgetRepository(const QString& id) { m_widgets.openRepository(id); }
bool AppStore::prepareWidgetImport(const QUrl& file)
{ return !catalogBusy() && !anyBusy() && m_widgets.prepareImport(file); }
bool AppStore::confirmWidgetImport(bool replace)
{ return !catalogBusy() && !anyBusy() && m_widgets.confirmImport(replace); }
void AppStore::discardWidgetImport() { m_widgets.discardImport(); }
QStringList AppStore::importedWidgetIds(const QString& id) const { return m_widgets.importedWidgetIds(id); }
void AppStore::confirmPlan(const QString& id, const QString& planId)
{ if (!anyBusy()) appsFor(id).confirmPlan(id, planId); }
void AppStore::cancel(const QString& id) { appsFor(id).cancel(id); }
void AppStore::open(const QString& id) { if (!anyBusy()) appsFor(id).open(id); }
void AppStore::openLog(const QString& id) { appsFor(id).openLog(id); }
void AppStore::openRepository(const QString& id) { appsFor(id).openRepository(id); }


IndependentApps& AppStore::appsFor(const QString& id)
{
    return id.startsWith("test:") ? m_development : m_independent;
}
bool AppStore::developmentEnabled() const { return AppCatalog::developmentEnabled(); }
QVariantList AppStore::developmentApps() const
{
    return developmentEnabled() ? m_development.apps() : QVariantList{};
}
QString AppStore::setDevelopmentEnabled(bool enabled)
{
    const auto error = hasActiveMutation() || m_development.busy()
        ? QStringLiteral("BUSY") : AppCatalog::setDevelopmentEnabled(enabled);
    if (error.isEmpty()) { m_development.reloadCatalog(); requestInventory(); }
    else qWarning() << "Local development mode:" << error;
    return error;
}
QString AppStore::saveDevelopmentApp(const QVariantMap& configuration)
{
    const auto error = hasActiveMutation() || m_development.busy()
        ? QStringLiteral("BUSY") : AppCatalog::saveTestPackage(configuration);
    if (error.isEmpty()) { m_development.reloadCatalog(); requestInventory(); }
    else qWarning() << "Developer app configuration:" << error;
    return error;
}
QVariantMap AppStore::updateStatus() const { return m_agentStatus; }
bool AppStore::automaticUpdates() const { return AppCatalog::readState("preferences").value("automaticUpdates", true).toBool(); }
bool AppStore::updateNotifications() const { return AppCatalog::readState("preferences").value("updateNotifications", true).toBool(); }
void AppStore::setAutomaticUpdates(bool enabled)
{
    auto preferences = AppCatalog::readState("preferences"); preferences["automaticUpdates"] = enabled;
    AppCatalog::writeState("preferences", preferences); emit changed();
}
void AppStore::setUpdateNotifications(bool enabled)
{
    auto preferences = AppCatalog::readState("preferences"); preferences["updateNotifications"] = enabled;
    AppCatalog::writeState("preferences", preferences); emit changed();
}
int AppStore::updateCount() const
{
    int count = 0;
    for (const auto& item : apps()) if (item.toMap().value("updateAvailable").toBool()) ++count;
    return count;
}
int AppStore::widgetUpdateCount() const
{
    int count = 0;
    for (const auto& item : widgets()) if (item.toMap().value("updateAvailable").toBool()) ++count;
    return count;
}
bool AppStore::startUpdateAgent()
{
    QLockFile running(AppCatalog::stateDirectory() + "/update-agent.lock");
    if (!running.tryLock(0) && running.error() == QLockFile::LockFailedError) return true;
    running.unlock();
    QProcess process;
    process.setProgram(QCoreApplication::applicationDirPath() + "/kos-app-update-agent");
    // A detached session service must not keep its launcher's capture pipes open.
    process.setStandardInputFile(QProcess::nullDevice());
    process.setStandardOutputFile(QProcess::nullDevice());
    process.setStandardErrorFile(QProcess::nullDevice());
    return process.startDetached();
}
void AppStore::requestInventory()
{
    if (!AppCatalog::requestRefresh("inventory-request") || !startUpdateAgent())
        qWarning() << "Could not request app inventory refresh";
}

void AppStore::checkAllUpdates()
{
    if (catalogBusy() || hasActiveMutation()) return;
    agentStateChanged();
    m_catalogError.clear();
    if (m_agentStatus.value("running").toBool() && !m_agentStatus.value("widgetsOnly").toBool())
        m_joinedCheck = m_agentStatus.value("startedAt").toString();
    if (m_joinedCheck.isEmpty()) {
        m_appRequest = AppCatalog::requestRefresh("check-request");
        if (!m_appRequest || !startUpdateAgent()) {
            m_appRequest = 0;
            m_catalogError = QStringLiteral("Could not start the background app check.");
        }
        agentStateChanged();
    }
    emit catalogFetchingChanged();
    emit changed();
}

void AppStore::checkWidgetUpdates()
{
    if (catalogBusy() || hasActiveMutation()) return;
    m_widgetCatalogError.clear();
    m_widgetRequest = AppCatalog::requestRefresh("widget-check-request");
    if (!m_widgetRequest || !startUpdateAgent()) {
        m_widgetRequest = 0;
        m_widgetCatalogError = QStringLiteral("Could not start the background app check.");
    }
    agentStateChanged();
    emit catalogFetchingChanged();
    emit changed();
}
