#pragma once

#include <QByteArray>
#include <QVariantMap>
#include <QVariantList>
#include <QString>
#include <QUrl>
#include <QDateTime>
#include <functional>

// Format-independent directory and trust layer. Only the Flatpak adapter knows
// about installation plans, runtime dependencies and OSTree commits.
namespace AppCatalog {
using Cancelled = std::function<bool()>;
bool testMode();
inline constexpr auto developmentEnvironment = "KOS_FLATPAK_DEVELOPMENT";
bool developmentEnabled();
QString contextToken(bool development = testMode());
QString contextLockPath(bool development = testMode());
QString setDevelopmentEnabled(bool enabled);
QString saveTestPackage(const QVariantMap& fields);
bool releaseTag(const QString& tag);
QString validateUpdate(const QVariantMap& candidate, const QVariantMap& previous, const QString& sourceId);
QString validateWidgetUpdate(const QVariantMap& candidate, const QVariantMap& previous, const QString& sourceId);
QVariantList apps(bool development = testMode());
QVariantMap find(const QString& id, bool development = testMode());
QVariantList widgets();
QVariantMap findWidget(const QString& id);
bool needsRefresh(const QVariantMap& catalog, const QVariantMap& state, const QDateTime& now);
struct RefreshResult {
    QString appError;
    QString widgetError;
};
RefreshResult refreshCatalog(const Cancelled& cancelled, bool ifNeeded,
                             const std::function<void()>& onCatalogFetch, bool widgetsOnly = false);
QString refresh(const Cancelled& cancelled = [] { return false; }, bool ifNeeded = false,
                const std::function<void()>& onCatalogFetch = {});
bool verify(const QByteArray& bytes, const QByteArray& signature,
            const QByteArray& keys, const QString& fingerprint);
// The catalog and manifest limits stay unchanged. Only the application payload is larger.
bool verifyNativeArchive(const QByteArray& bytes, const QByteArray& signature,
                         const QByteArray& keys, const QString& fingerprint);
bool githubRepository(const QString& repository);
bool githubUrl(const QUrl& url, const QString& repository, bool redirected);
QByteArray fetch(const QUrl& url, const QString& repository, qint64 limit,
                 QString* error, const Cancelled& cancelled = [] { return false; });
QVariantMap readState(const QString& name);
qint64 requestRefresh(const QString& name);
bool writeState(const QString& name, const QVariantMap& value);
QVariantMap receipt(const QString& appId);
bool recordInstallation(const QString& appId, const QVariantMap& installation);
bool forgetInstallation(const QString& appId);
QVariantMap widgetReceipt(const QString& widgetId);
bool recordWidgetInstallation(const QString& widgetId, const QVariantMap& installation);
bool forgetWidgetInstallation(const QString& widgetId);
QString stateDirectory();
// Presentation only: current verified image, or this app/source's retained image
// until its replacement is ready. Does not affect catalog or package authority.
QString iconFile(const QVariantMap& app);
QString entryDigest(const QVariantMap& app);
}
