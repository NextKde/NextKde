#include "PlatformDbus.h"
#include "PlatformNetworkBackend.h"

#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDateTime>
#include <QList>
#include <QStringList>
#include <QThread>
#include <QUuid>
#include <QVariant>

namespace KosPlatform {
using namespace Detail;

namespace {

constexpr auto kNmSettingsPath = "/org/freedesktop/NetworkManager/Settings";

constexpr auto kNmSettingsInterface = "org.freedesktop.NetworkManager.Settings";

constexpr auto kNmConnectionInterface =
    "org.freedesktop.NetworkManager.Settings.Connection";

constexpr auto kNmDeviceInterface = "org.freedesktop.NetworkManager.Device";

constexpr auto kNmSecuritySection = "802-11-wireless-security";

enum class NmActivation { Activated, Failed, Pending };

struct NmConnectionTarget {
    QString settingsPath;
    QString uuid;
    QString error;
};

// NMDeviceState: 30 = disconnected, 100 = activated, 120 = failed, 40-110 =
// the transition states in between.

QString nmDevicePathByInterface(const QDBusConnection &bus, const QString &device)
{
    const QList<QDBusObjectPath> devicePaths = nmGetDevices(bus);
    for (const QDBusObjectPath &devicePath : devicePaths) {
        const QVariantMap props = nmGetAll(bus, devicePath.path(),
                                           QString::fromLatin1(kNmDeviceInterface));
        if (props.value(QStringLiteral("Interface")).toString() == device)
            return devicePath.path();
    }
    return {};
}

// The generic 2 s bound applies to cheap reads; AddConnection + ActivateConnection
// are control-plane calls that must outlive an activation handshake, so they get
// the connect budget instead.
QDBusMessage nmCallBounded(const QDBusConnection &bus, const QString &path,
                           const QString &interface, const QString &method,
                           const QVariantList &arguments, int timeoutMs)
{
    QDBusInterface iface(QString::fromLatin1(kNmService), path,
                         interface, bus);
    iface.setTimeout(timeoutMs);
    return iface.callWithArgumentList(QDBus::BlockWithGui, method, arguments);
}

// The outer map must carry maps as values, not variants: AddConnection
// expects a{sa{sv}}. QVariantMap supplies the variants in each inner map.
NmSettings nmConnectionSettings(const QString &id, const QString &type,
                                 const QVariantMap &section)
{
    QVariantMap connection{{QStringLiteral("id"), id},
                           {QStringLiteral("type"), type},
                           {QStringLiteral("uuid"),
                            QUuid::createUuid().toString(QUuid::WithoutBraces)}};
    NmSettings settings{{QStringLiteral("connection"), connection}};
    for (auto it = section.constBegin(); it != section.constEnd(); ++it) {
        settings.insert(it.key(), it.value().toMap());
    }
    return settings;
}

// NetworkManager drops the active connection object once an activation ends.
// An unanswered read looks the same, so ask the manager which one it is.
bool nmActivationEnded(const QDBusConnection &bus, const QString &activePath)
{
    const QVariantMap manager = nmGetAll(bus, QString::fromLatin1(kNmRootPath),
                                         QString::fromLatin1(kNmService));
    return !manager.isEmpty()
        && !qdbus_cast<QList<QDBusObjectPath>>(
                manager.value(QStringLiteral("ActiveConnections")))
                .contains(QDBusObjectPath(activePath));
}

// Poll the specific activation returned by ActivateConnection. Device.State
// can still describe the previous connection while switching networks.
NmActivation nmWaitConnectionActivated(const QDBusConnection &bus,
                                       const QString &activePath,
                                       const QString &devicePath, int timeoutMs)
{
    const qint64 deadline = QDateTime::currentMSecsSinceEpoch() + timeoutMs;
    while (QDateTime::currentMSecsSinceEpoch() < deadline) {
        const QVariantMap props = nmGetAll(bus, activePath,
            QStringLiteral("org.freedesktop.NetworkManager.Connection.Active"));
        if (props.isEmpty())
            return nmActivationEnded(bus, activePath) ? NmActivation::Failed
                                                      : NmActivation::Pending;
        const uint state = props.value(QStringLiteral("State")).toUInt();
        if (state == 2)
            return NmActivation::Activated;
        if (state >= 3)
            return NmActivation::Failed;
        QThread::msleep(250);
    }
    // NM rejects a wrong password by going back to NEED_AUTH (60), where a
    // desktop secret agent can keep it waiting for minutes. Any other state is
    // still making progress, for example on a slow DHCP server.
    const uint deviceState = nmGetAll(bus, devicePath, QString::fromLatin1(kNmDeviceInterface))
        .value(QStringLiteral("State")).toUInt();
    return deviceState == 60 ? NmActivation::Failed : NmActivation::Pending;
}

// Find a saved profile by UUID (savedProfileUuid flow) or by the profile id
// the enterprise op owns. Returns a target with error set when the lookup
// itself failed (as opposed to "not found", which is a valid answer).
NmConnectionTarget nmFindConnection(const QDBusConnection &bus,
                                    const QString &uuid, const QString &id)
{
    if (!uuid.isEmpty()) {
        const QDBusMessage reply = nmCallBounded(bus, QString::fromLatin1(kNmSettingsPath),
            QString::fromLatin1(kNmSettingsInterface), QStringLiteral("GetConnectionByUuid"),
            {uuid}, kDbusCallTimeoutMs);
        if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
            return {{}, {}, QStringLiteral("lookup")};
        return {qvariant_cast<QDBusObjectPath>(reply.arguments().first()).path(), uuid, {}};
    }
    const QDBusMessage reply = nmCallBounded(bus, QString::fromLatin1(kNmSettingsPath),
        QString::fromLatin1(kNmSettingsInterface), QStringLiteral("ListConnections"),
        {}, kDbusCallTimeoutMs);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return {QString(), QString(), QStringLiteral("list")};
    const QList<QDBusObjectPath> paths =
        qdbus_cast<QList<QDBusObjectPath>>(reply.arguments().constFirst());
    for (const QDBusObjectPath &path : paths) {
        const QDBusMessage settings = nmCallBounded(bus, path.path(),
            QString::fromLatin1(kNmConnectionInterface), QStringLiteral("GetSettings"),
            {}, kDbusCallTimeoutMs);
        if (settings.type() != QDBusMessage::ReplyMessage || settings.arguments().isEmpty())
            return {{}, {}, QStringLiteral("settings")};
        const QVariantMap connection = qdbus_cast<NmSettings>(settings.arguments().first())
            .value(QStringLiteral("connection"));
        const QString foundUuid = connection.value(QStringLiteral("uuid")).toString();
        const QString foundId = connection.value(QStringLiteral("id")).toString();
        if (!id.isEmpty() && foundId == id)
            return {path.path(), foundUuid, {}};
    }
    return {};
}

bool nmDeleteConnection(const QDBusConnection &bus, const QString &settingsPath)
{
    const QDBusMessage reply = nmCallBounded(bus, settingsPath,
        QString::fromLatin1(kNmConnectionInterface), QStringLiteral("Delete"),
        {}, kDbusCallTimeoutMs);
    return reply.type() == QDBusMessage::ReplyMessage;
}

// Store a new password in a saved profile and keep every other setting.
// Update() replaces the whole profile, so it starts from the current one.
// GetSettings() leaves secrets out; for a personal network that is only the
// password being replaced.
bool nmReplacePassword(const QDBusConnection &bus, const QString &settingsPath,
                       const QVariantMap &security)
{
    const QDBusMessage current = nmCallBounded(bus, settingsPath,
        QString::fromLatin1(kNmConnectionInterface), QStringLiteral("GetSettings"),
        {}, kDbusCallTimeoutMs);
    if (current.type() != QDBusMessage::ReplyMessage || current.arguments().isEmpty())
        return false;
    NmSettings settings = qdbus_cast<NmSettings>(current.arguments().constFirst());
    QVariantMap &stored = settings[QString::fromLatin1(kNmSecuritySection)];
    const QString keyManagement = stored.value(QStringLiteral("key-mgmt")).toString();
    if (keyManagement == QStringLiteral("wpa-psk") || keyManagement == QStringLiteral("sae"))
        stored.insert(QStringLiteral("psk"), security.value(QStringLiteral("psk")));
    else
        stored = security;
    const QDBusMessage updated = nmCallBounded(bus, settingsPath,
        QString::fromLatin1(kNmConnectionInterface), QStringLiteral("Update"),
        {QVariant::fromValue(settings)}, kDbusCallTimeoutMs);
    return updated.type() == QDBusMessage::ReplyMessage;
}

} // namespace

namespace Detail {

// The settings dict for a WPA-PSK / open join. `key-mgmt` is omitted for open
// networks -- NM treats a missing wireless-security section as open.
NmSettings nmWifiSettings(const QString &ssid, const QString &password)
{
    QVariantMap wireless{{QStringLiteral("ssid"), ssid.toUtf8()},
                         {QStringLiteral("mode"), QStringLiteral("infrastructure")}};
    QVariantMap sections{{QStringLiteral("802-11-wireless"), wireless},
                         {QStringLiteral("ipv4"),
                          QVariantMap{{QStringLiteral("method"), QStringLiteral("auto")}}},
                         {QStringLiteral("ipv6"),
                          QVariantMap{{QStringLiteral("method"), QStringLiteral("auto")}}}};
    if (!password.isEmpty()) {
        sections.insert(QStringLiteral("802-11-wireless-security"),
                        QVariantMap{{QStringLiteral("key-mgmt"), QStringLiteral("wpa-psk")},
                                    {QStringLiteral("psk"), password}});
    }
    return nmConnectionSettings(ssid, QStringLiteral("802-11-wireless"), sections);
}

// The settings dict for a WPA-Enterprise join. `eap` is a string list (as), so
// it stays a QStringList; the anonymous identity is optional.
NmSettings nmEnterpriseSettings(const QString &profile, const QString &ssid,
                                 const QString &identity, const QString &password,
                                 const QString &eapMethod, const QString &phase2,
                                 const QString &anonymous)
{
    QVariantMap wireless{{QStringLiteral("ssid"), ssid.toUtf8()},
                         {QStringLiteral("mode"), QStringLiteral("infrastructure")}};
    QVariantMap eap{{QStringLiteral("eap"), QStringList{eapMethod}},
                    {QStringLiteral("identity"), identity},
                    {QStringLiteral("password"), password},
                    {QStringLiteral("phase2-auth"), phase2}};
    if (!anonymous.isEmpty())
        eap.insert(QStringLiteral("anonymous-identity"), anonymous);
    QVariantMap sections{{QStringLiteral("802-11-wireless"), wireless},
        {QStringLiteral("802-11-wireless-security"),
         QVariantMap{{QStringLiteral("key-mgmt"), QStringLiteral("wpa-eap")}}},
        {QStringLiteral("802-1x"), eap},
        {QStringLiteral("ipv4"),
         QVariantMap{{QStringLiteral("method"), QStringLiteral("auto")}}},
        {QStringLiteral("ipv6"),
         QVariantMap{{QStringLiteral("method"), QStringLiteral("auto")}}}};
    return nmConnectionSettings(profile, QStringLiteral("802-11-wireless"), sections);
}

// Runs the whole connect on m_dbusPool: resolve the device, optionally drop a
// same-named stale profile, add the connection, activate it, and poll the
// device to the settled state nmcli --wait used to report.
NetworkWorkerResult networkConnectWorker(const QString &device,
                                         const QString &savedProfileUuid,
                                         const NmSettings &settings,
                                         const QString &replaceProfileId,
                                         int waitMs)
{
    const ScopedBusConnection guard(workerBusName(QStringLiteral("net")));
    const QDBusConnection bus = QDBusConnection::connectToBus(
        QDBusConnection::SystemBus, guard.name);

    NetworkWorkerResult out;
    out.code = QStringLiteral("network-failed");
    out.message = QStringLiteral("网络连接失败");

    if (!dbusServiceRegistered(bus, QString::fromLatin1(kNmService))) {
        out.code = QStringLiteral("network-unavailable");
        out.message = QStringLiteral("网络服务不可用");
        return out;
    }
    const QString devicePath = nmDevicePathByInterface(bus, device);
    if (devicePath.isEmpty()) {
        out.code = QStringLiteral("network-device-unavailable");
        out.message = QStringLiteral("网络设备不可用");
        return out;
    }

    QString connectionPath;
    if (!savedProfileUuid.isEmpty()) {
        const NmConnectionTarget saved = nmFindConnection(bus, savedProfileUuid, {});
        if (saved.settingsPath.isEmpty()) {
            out.code = saved.error.isEmpty() ? QStringLiteral("network-failed")
                                           : QStringLiteral("network-unavailable");
            out.message = QStringLiteral("网络配置不存在");
            return out;
        }
        connectionPath = saved.settingsPath;
        // The panel can send a new password for a saved network. Without one
        // the settings have no security section and the profile stays as is.
        const QVariantMap security = settings.value(QString::fromLatin1(kNmSecuritySection));
        if (!security.isEmpty() && !nmReplacePassword(bus, connectionPath, security))
            return out;
    } else {
        // The enterprise flow replaces its own profile so a retry always
        // starts from a clean settings dict instead of stacking updates.
        if (!replaceProfileId.isEmpty()) {
            const NmConnectionTarget stale = nmFindConnection(bus, {}, replaceProfileId);
            if (!stale.error.isEmpty())
                return out; // the list call itself failed
            if (!stale.settingsPath.isEmpty() && !nmDeleteConnection(bus, stale.settingsPath))
                return out;
        }
        const QDBusMessage added = nmCallBounded(bus,
            QString::fromLatin1(kNmSettingsPath),
            QString::fromLatin1(kNmSettingsInterface),
            QStringLiteral("AddConnection"),
            {QVariant::fromValue(settings)},
            waitMs);
        if (added.type() != QDBusMessage::ReplyMessage || added.arguments().isEmpty())
            return out;
        connectionPath = qvariant_cast<QDBusObjectPath>(
            added.arguments().constFirst()).path();
        if (connectionPath.isEmpty())
            return out;
    }

    // A profile added above must not outlive a failed attempt: it would be
    // offered as a saved network, and used again without asking for a password.
    const auto fail = [&] {
        if (savedProfileUuid.isEmpty())
            nmDeleteConnection(bus, connectionPath);
        return out;
    };

    const QDBusMessage activated = nmCallBounded(bus,
        QString::fromLatin1(kNmRootPath), QString::fromLatin1(kNmService),
        QStringLiteral("ActivateConnection"),
        {QVariant::fromValue(QDBusObjectPath(connectionPath)),
         QVariant::fromValue(QDBusObjectPath(devicePath)),
         QVariant::fromValue(QDBusObjectPath(QStringLiteral("/")))},
        waitMs);
    if (activated.type() != QDBusMessage::ReplyMessage || activated.arguments().isEmpty())
        return fail();

    // --wait parity: ActivateConnection only means NM accepted the request.
    const QString activePath = qvariant_cast<QDBusObjectPath>(activated.arguments().first()).path();
    if (activePath.isEmpty() || activePath == QStringLiteral("/"))
        return fail();
    switch (nmWaitConnectionActivated(bus, activePath, devicePath, waitMs)) {
    case NmActivation::Activated: break;
    case NmActivation::Failed: return fail();
    // Still connecting. Deleting the profile would cut the attempt off.
    case NmActivation::Pending: return out;
    }

    out.ok = true;
    out.result = QJsonObject{{QStringLiteral("connected"), true}};
    out.watchPaths = {devicePath};
    return out;
}

} // namespace Detail

} // namespace KosPlatform
