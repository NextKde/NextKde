#pragma once

#include "FlatpakAppsClient.h"

#include <QHash>
#include <atomic>
#include <memory>
#include <QVariantList>

// Signed catalog entries; executable installation behavior stays in compiled adapters.
class IndependentApps final : public QObject {
    Q_OBJECT
public:
    explicit IndependentApps(QObject* parent = nullptr, bool development = false);
    QVariantList apps() const;
    bool flatpakMissing() const { return m_flatpak.flatpakMissing(); }
    bool busy() const { return !m_nativeApp.isEmpty() || m_flatpak.busy(); }
    bool hasActiveMutation() const { return m_nativeMutation || m_flatpak.hasActiveMutation(); }
    void reloadCatalog();
    void perform(const QString& id, const QString& action);
    void confirmPlan(const QString& id, const QString& planId);
    void cancel(const QString& id);
    void open(const QString& id);
    void openLog(const QString& id);
    void openRepository(const QString& id);
signals:
    void changed();
    void taskFinished(const QString& name, const QString& code);
private:
    friend class IndependentAppsTest;
    void syncCatalog();
    void startNative(const QVariantMap &descriptor, const QString &action, const QString &token = {});
    int indexOf(const QString& id) const;
    const bool m_development;
    FlatpakAppsClient m_flatpak;
    QVariantList m_apps;
    QHash<QString, QVariantMap> m_catalogEntries;
    QVariantMap m_flatpakResults;
    QString m_catalogContext;
    QHash<QString, QVariantMap> m_nativeResults;
    QString m_nativeApp, m_nativeStage;
    std::shared_ptr<std::atomic_bool> m_nativeCancel;
    bool m_nativeMutation = false;
};
