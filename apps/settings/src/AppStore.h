#pragma once

#include <QUrl>
#include <QVariantMap>
#include "IndependentApps.h"
#include "WidgetPackages.h"
#include "AppCatalog.h"
#include <QFileSystemWatcher>

// One process owns each operation, independently of the lifetime of its QML page.
class AppStore final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool developmentEnabled READ developmentEnabled NOTIFY changed)
    Q_PROPERTY(QVariantList developmentApps READ developmentApps NOTIFY changed)
    Q_PROPERTY(QString catalogError READ catalogError NOTIFY changed)
    Q_PROPERTY(QString widgetCatalogError READ widgetCatalogError NOTIFY changed)
    Q_PROPERTY(bool checkingWidgetUpdates READ checkingWidgetUpdates NOTIFY changed)
    Q_PROPERTY(bool catalogBusy READ catalogBusy NOTIFY changed)
    Q_PROPERTY(bool catalogFetching READ catalogFetching NOTIFY catalogFetchingChanged)
    Q_PROPERTY(bool automaticUpdates READ automaticUpdates WRITE setAutomaticUpdates NOTIFY changed)
    Q_PROPERTY(bool updateNotifications READ updateNotifications WRITE setUpdateNotifications NOTIFY changed)
    Q_PROPERTY(QVariantMap updateStatus READ updateStatus NOTIFY changed)
    Q_PROPERTY(int updateCount READ updateCount NOTIFY changed)
    Q_PROPERTY(int widgetUpdateCount READ widgetUpdateCount NOTIFY changed)
    Q_PROPERTY(QVariantMap music READ music NOTIFY changed)
    Q_PROPERTY(QVariantList apps READ apps NOTIFY changed)
    Q_PROPERTY(bool flatpakMissing READ flatpakMissing NOTIFY changed)
    Q_PROPERTY(QVariantList widgets READ widgets NOTIFY changed)
    Q_PROPERTY(bool anyBusy READ anyBusy NOTIFY changed)
    Q_PROPERTY(bool hasActiveMutation READ hasActiveMutation NOTIFY changed)
public:
    explicit AppStore(QObject* parent = nullptr);
    ~AppStore() override;
    bool startUpdateAgent();
    bool developmentEnabled() const;
    QVariantList developmentApps() const;
    Q_INVOKABLE QString setDevelopmentEnabled(bool enabled);
    Q_INVOKABLE QString saveDevelopmentApp(const QVariantMap& configuration);
    QString catalogError() const { return m_catalogError; }
    QString widgetCatalogError() const { return m_widgetCatalogError; }
    bool checkingWidgetUpdates() const { return m_widgetRequest != 0; }
    bool catalogBusy() const { return m_appRequest != 0 || m_widgetRequest != 0 || !m_joinedCheck.isEmpty(); }
    bool catalogFetching() const;
    bool automaticUpdates() const;
    void setAutomaticUpdates(bool enabled);
    bool updateNotifications() const;
    void setUpdateNotifications(bool enabled);
    QVariantMap updateStatus() const;
    int updateCount() const;
    int widgetUpdateCount() const;
    Q_INVOKABLE void checkAllUpdates();
    Q_INVOKABLE void checkWidgetUpdates();
    QVariantMap music() const;
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void install();
    Q_INVOKABLE void uninstall();
    Q_INVOKABLE void cancel();
    Q_INVOKABLE void open();
    Q_INVOKABLE void openLog();
    Q_INVOKABLE void openRepository();
    QVariantList apps() const;
    bool flatpakMissing() const { return m_independent.flatpakMissing(); }
    QVariantList widgets() const;
    bool anyBusy() const;
    bool hasActiveMutation() const;
    Q_INVOKABLE void install(const QString& id);
    Q_INVOKABLE void uninstall(const QString& id);
    Q_INVOKABLE void update(const QString& id);
    Q_INVOKABLE void confirmPlan(const QString& id, const QString& planId);
    Q_INVOKABLE void cancel(const QString& id);
    Q_INVOKABLE void open(const QString& id);
    Q_INVOKABLE void openLog(const QString& id);
    Q_INVOKABLE void openRepository(const QString& id);
    Q_INVOKABLE void refreshApps();
    Q_INVOKABLE void refreshWidgets();
    Q_INVOKABLE void installWidget(const QString& id);
    Q_INVOKABLE void updateWidget(const QString& id);
    Q_INVOKABLE void uninstallWidget(const QString& id);
    Q_INVOKABLE void cancelWidget(const QString& id);
    Q_INVOKABLE void openWidgetRepository(const QString& id);
    Q_INVOKABLE bool prepareWidgetImport(const QUrl& file);
    Q_INVOKABLE bool confirmWidgetImport(bool replace);
    Q_INVOKABLE void discardWidgetImport();
    Q_INVOKABLE QStringList importedWidgetIds(const QString& id) const;
signals:
    void changed();
    void catalogFetchingChanged();
    void taskFinished(const QString& name, const QString& code);
    void widgetImportPrepared(const QVariantMap& info);
    void widgetImportFinished(const QString& code, const QString& detail);
private:
    void requestInventory();
    void agentStateChanged();
    IndependentApps& appsFor(const QString& id);
    IndependentApps m_independent, m_development;
    WidgetPackages m_widgets;
    QFileSystemWatcher m_updateFiles;
    qint64 m_appRequest = 0, m_widgetRequest = 0;
    QVariantMap m_agentStatus;
    QString m_joinedCheck, m_catalogError, m_widgetCatalogError;
};
