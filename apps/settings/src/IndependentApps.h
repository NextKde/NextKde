#pragma once

#include "FlatpakAppsClient.h"

#include <QHash>
#include <QVariantList>

// Signed catalog entries; executable installation behavior stays in compiled adapters.
class IndependentApps final : public QObject {
    Q_OBJECT
public:
    explicit IndependentApps(QObject* parent = nullptr, bool development = false);
    QVariantList apps() const;
    bool flatpakMissing() const { return m_flatpak.flatpakMissing(); }
    bool busy() const { return m_flatpak.busy(); }
    bool hasActiveMutation() const { return m_flatpak.hasActiveMutation(); }
    void refresh();
    void reloadCatalog();
    void checkInstalledUpdates();
    void perform(const QString& id, const QString& action);
    void confirmPlan(const QString& id, const QString& planId);
    void cancel(const QString& id);
    void open(const QString& id);
    void openLog(const QString& id);
    void openRepository(const QString& id);
signals:
    void changed();
    void installedUpdateCheckFinished(bool success);
    void taskFinished(const QString& name, const QString& code);
private:
    friend class IndependentAppsTest;
    void syncCatalog();
    void advanceInstalledUpdateCheck();
    int indexOf(const QString& id) const;
    const bool m_development;
    FlatpakAppsClient m_flatpak;
    QVariantList m_apps;
    QHash<QString, QVariantMap> m_catalogEntries;
    QVariantMap m_flatpakResults;
    QString m_catalogContext;
    QStringList m_pendingUpdateChecks;
    bool m_checkingInstalledUpdates = false;
    bool m_collectInstalledUpdates = false;
    bool m_installedUpdateCheckFailed = false;
};
