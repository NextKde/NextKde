#pragma once

#include <QByteArray>
#include <QDBusConnection>
#include <QDeadlineTimer>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QObject>
#include <functional>

namespace KosPlatform {

// powerprofilesctl remains the transport when it is installed. These helpers
// are the fallback for daemons that implement the same API on D-Bus only,
// notably Fedora's tuned-ppd.
bool powerProfilesCommandAvailable();

constexpr int powerProfileTimeoutMs(bool writing) { return writing ? 12000 : 2000; }

// The helper is a Python script started through "env python3". With a virtual
// environment, conda or pyenv first in PATH it stops at its imports and never
// reaches the service, which is the same as not starting at all. Every other
// failure (no service, denied request) is an answer and must not be retried.
bool powerProfilesCommandNeverRan(int exitCode, const QByteArray &errorOutput);

struct PowerProfileSnapshot {
    bool ok = false;
    bool timedOut = false;
    QString service;
    QString path;
    QString interface;
    QStringList profiles;
    QString activeProfile;
    QString degraded;
};

// Accepts the Profiles property as a QDBusArgument array of dicts or as a
// QVariantList of maps. Unknown names are dropped. Returns false when the
// value is not an array.
bool decodePowerProfileList(const QVariant &value, QStringList *profiles);

// powerprofilesctl prints "Degraded: no" when performance is not limited.
QString normalizePowerDegradation(const QString &value);

QJsonObject powerProfileObject(const PowerProfileSnapshot &snapshot);

// Completion is delivered on context's thread. Destroying context cancels delivery.
// The deadline bounds the whole operation, including endpoint fallback and Set.
using PowerProfileCompletion = std::function<void(PowerProfileSnapshot)>;
void requestPowerProfiles(const QDBusConnection &bus, QObject *context,
                          PowerProfileCompletion completion, const QString &profile = {},
                          QDeadlineTimer deadline = QDeadlineTimer::Forever);

} // namespace KosPlatform
