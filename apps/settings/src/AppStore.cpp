#include "AppStore.h"
#include "AppCatalog.h"
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QProcess>
#include <QPromise>
#include <QtConcurrentRun>

// All catalogue entries use the same Flatpak lifecycle. Native installations
// may coexist; they neither block Flatpak operations nor act as launch fallbacks.
AppStore::AppStore(QObject* parent)
    : QObject(parent), m_independent(this), m_development(this, true), m_widgets(this)
{
    connect(&m_independent, &IndependentApps::changed, this, &AppStore::changed);
    connect(&m_independent, &IndependentApps::taskFinished, this, &AppStore::taskFinished);
    connect(&m_development, &IndependentApps::changed, this, &AppStore::changed);
    connect(&m_development, &IndependentApps::taskFinished, this, &AppStore::taskFinished);
    connect(&m_development, &IndependentApps::taskFinished, this, [this] { m_independent.refresh(); });
    connect(&m_independent, &IndependentApps::taskFinished, this, [this] {
        if (developmentEnabled()) m_development.refresh();
    });
    connect(&m_widgets, &WidgetPackages::changed, this, &AppStore::changed);
    connect(&m_widgets, &WidgetPackages::taskFinished, this, &AppStore::taskFinished);
    connect(&m_widgets, &WidgetPackages::importPrepared, this, &AppStore::widgetImportPrepared);
    connect(&m_widgets, &WidgetPackages::importFinished, this, &AppStore::widgetImportFinished);
    // The agent publishes update results in a separate process. Watch the directory
    // because the state file is replaced atomically after each check.
    const auto stateDir = AppCatalog::stateDirectory();
    if (QDir().mkpath(stateDir)) m_updateFiles.addPath(stateDir);
    m_lastBackgroundCheck = updateStatus().value("finishedAt").toString();
    connect(&m_updateFiles, &QFileSystemWatcher::directoryChanged, this, [this] {
        const auto finishedAt = updateStatus().value("finishedAt").toString();
        if (finishedAt.isEmpty() || finishedAt == m_lastBackgroundCheck) return;
        m_lastBackgroundCheck = finishedAt;
        m_independent.reloadCatalog();
        refreshWidgets();
    });
    connect(&m_catalogRefresh, &QFutureWatcher<AppCatalog::RefreshResult>::progressValueChanged, this, [this](int value) {
        if (value == 1) emit catalogFetchingChanged();
    });
    connect(&m_independent, &IndependentApps::installedUpdateCheckFinished, this, [this](bool success) {
        m_catalogBusy = false;
        m_scanningInstalledUpdates = false;
        if (!success) m_catalogError = QStringLiteral("Could not check all installed applications.");
        emit changed();
    });
    connect(&m_catalogRefresh, &QFutureWatcher<AppCatalog::RefreshResult>::finished, this, [this] {
        const bool wasFetching = catalogFetching();
        const auto result = m_catalogRefresh.result();
        m_widgetCatalogError = result.widgetError;
        if (!result.appError.isEmpty()) qWarning() << "App catalog refresh:" << result.appError;
        if (!result.widgetError.isEmpty()) qWarning() << "Plugin catalog refresh:" << result.widgetError;
        m_widgets.refresh();
        if (m_checkingWidgetUpdates) {
            m_checkingWidgetUpdates = false;
        } else if (result.appError.isEmpty()) {
            m_scanningInstalledUpdates = true;
            if (wasFetching) emit catalogFetchingChanged();
            m_independent.checkInstalledUpdates();
            return;
        } else {
            m_catalogError = result.appError;
            m_independent.refresh();
        }
        m_catalogBusy = false;
        if (wasFetching) emit catalogFetchingChanged();
        emit changed();
    });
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
    if (!m_independent.busy()) m_independent.refresh();
    if (developmentEnabled() && !m_development.busy()) m_development.refresh();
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
    if (error.isEmpty()) { m_development.refresh(); emit changed(); }
    else qWarning() << "Local development mode:" << error;
    return error;
}
QString AppStore::saveDevelopmentApp(const QVariantMap& configuration)
{
    const auto error = hasActiveMutation() || m_development.busy()
        ? QStringLiteral("BUSY") : AppCatalog::saveTestPackage(configuration);
    if (error.isEmpty()) { m_development.refresh(); emit changed(); }
    else qWarning() << "Developer app configuration:" << error;
    return error;
}
QVariantMap AppStore::updateStatus() const { return AppCatalog::readState("update-status"); }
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
bool AppStore::startUpdateAgent(bool checkNow)
{
    QProcess process;
    process.setProgram(QCoreApplication::applicationDirPath() + "/kos-app-update-agent");
    if (checkNow) process.setArguments({"--check-now"});
    // A detached session service must not keep its launcher's capture pipes open.
    process.setStandardInputFile(QProcess::nullDevice());
    process.setStandardOutputFile(QProcess::nullDevice());
    process.setStandardErrorFile(QProcess::nullDevice());
    return process.startDetached();
}
void AppStore::checkAllUpdates()
{
    startCatalogCheck(false);
}

void AppStore::checkWidgetUpdates()
{
    startCatalogCheck(true);
}

void AppStore::startCatalogCheck(bool widgetsOnly)
{
    if (catalogBusy() || anyBusy() || hasActiveMutation()) return;
    if (!widgetsOnly) m_catalogError.clear();
    m_widgetCatalogError.clear();
    m_checkingWidgetUpdates = widgetsOnly;
    m_catalogBusy = true;
    m_catalogRefresh.setFuture(QtConcurrent::run([widgetsOnly](QPromise<AppCatalog::RefreshResult>& promise) {
        promise.setProgressRange(0, 1);
        promise.addResult(AppCatalog::refreshCatalog([] { return false; }, false, [&promise] {
            promise.setProgressValue(1);
        }, widgetsOnly));
    }));
    emit changed();
}
