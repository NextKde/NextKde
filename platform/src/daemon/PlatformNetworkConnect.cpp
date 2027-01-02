#include "PlatformDbus.h"
#include "PlatformNetworkBackend.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QElapsedTimer>
#include <QList>
#include <QStringList>
#include <QThread>
#include <QUuid>
#include <QVariant>
#include <utility>

namespace KosPlatform {
using namespace Detail;

namespace {

constexpr int kNetworkConnectWaitMs = 30000;

constexpr auto kNmSettingsPath = "/org/freedesktop/NetworkManager/Settings";

constexpr auto kNmSettingsInterface = "org.freedesktop.NetworkManager.Settings";

constexpr auto kNmConnectionInterface =
    "org.freedesktop.NetworkManager.Settings.Connection";

constexpr auto kNmDeviceInterface = "org.freedesktop.NetworkManager.Device";

const QString wireless = QStringLiteral("802-11-wireless");
const QString security = QStringLiteral("802-11-wireless-security");
const QString connection = QStringLiteral("connection");
const QString eap = QStringLiteral("802-1x");

QString nmDevicePathByInterface(const QDBusConnection &bus, const QString &device)
{
    const QList<QDBusObjectPath> devicePaths = nmGetDevices(bus);
    for (const QDBusObjectPath &devicePath : devicePaths) {
        const QVariantMap props = nmGetAll(bus, devicePath.path(),
                                           QString::fromLatin1(kNmDeviceInterface));
        if (props.value(QStringLiteral("DeviceType")).toUInt() == 2
            && props.value(QStringLiteral("Interface")).toString() == device)
            return devicePath.path();
    }
    return {};
}

// The generic 2 s bound applies to cheap reads; activation and persistence
// are control-plane calls that must outlive an activation handshake, so they get
// the connect budget instead.
QDBusMessage nmCallBounded(const QDBusConnection &bus, const QString &path,
                           const QString &interface, const QString &method,
                           const QVariantList &arguments, int timeoutMs)
{
    auto call = QDBusMessage::createMethodCall(QString::fromLatin1(kNmService), path, interface, method);
    call.setArguments(arguments);
    return bus.call(call, QDBus::Block, timeoutMs);
}

// The outer map must carry maps as values, not variants: AddConnection
// expects a{sa{sv}}. QVariantMap supplies the variants in each inner map.
NmSettings nmConnectionSettings(const QString &id, const QString &type,
                                 const QVariantMap &section)
{
    QVariantMap info{{QStringLiteral("id"), id},
                           {QStringLiteral("type"), type},
                           {QStringLiteral("uuid"),
                            QUuid::createUuid().toString(QUuid::WithoutBraces)}};
    NmSettings settings{{connection, info}};
    for (auto it = section.constBegin(); it != section.constEnd(); ++it) {
        settings.insert(it.key(), it.value().toMap());
    }
    return settings;
}

struct WifiProfile {
    QString path;
    QString uuid;
    QString key;
    QByteArray ssid;
    NmSettings settings;
    qulonglong version = 0;
    uint flags = 0;

    bool temporary() const { return (flags & 0x04u) != 0; } // NM_SETTINGS_CONNECTION_FLAG_VOLATILE

    bool matches(const QByteArray &target, const QString &mode) const
    {
        return ssid == target && (mode == key || (mode == QStringLiteral("personal")
            && (key == QStringLiteral("wpa-psk") || key == QStringLiteral("sae"))));
    }
};

// GetSettings excludes secrets. Never use connection.id (a user-editable label)
// to identify the network. Capture VersionId before reading for guarded Update2.
bool readProfiles(const QDBusConnection &bus, const QString &device, QList<WifiProfile> &profiles)
{
    QElapsedTimer elapsed;
    elapsed.start();
    const auto list = nmCallBounded(bus, QString::fromLatin1(kNmSettingsPath),
        QString::fromLatin1(kNmSettingsInterface), QStringLiteral("ListConnections"), {}, kDbusCallTimeoutMs);
    if (list.type() != QDBusMessage::ReplyMessage || list.arguments().isEmpty())
        return false;
    const auto paths = qdbus_cast<QList<QDBusObjectPath>>(list.arguments().first());
    const auto iface = QString::fromLatin1(kNmConnectionInterface);
    for (const auto &path : paths) {
        if (elapsed.hasExpired(kDbusCallTimeoutMs))
            return false;
        const auto props = nmGetAll(bus, path.path(), iface);
        const auto reply = nmCallBounded(bus, path.path(), iface, QStringLiteral("GetSettings"), {}, kDbusCallTimeoutMs);
        if (!props.contains(QStringLiteral("Flags")) || reply.type() != QDBusMessage::ReplyMessage
            || reply.arguments().isEmpty())
            return false;
        const auto settings = qdbus_cast<NmSettings>(reply.arguments().first());
        const auto info = settings.value(connection);
        const auto bound = info.value(QStringLiteral("interface-name")).toString();
        if (info.value(QStringLiteral("type")).toString() != wireless || (!bound.isEmpty() && bound != device))
            continue;
        const auto key = settings.contains(security)
            ? settings.value(security).value(QStringLiteral("key-mgmt")).toString() : QStringLiteral("open");
        profiles.append(WifiProfile{path.path(), info.value(QStringLiteral("uuid")).toString(), key,
            settings.value(wireless).value(QStringLiteral("ssid")).toByteArray(), settings,
            props.value(QStringLiteral("VersionId")).toULongLong(),
            props.value(QStringLiteral("Flags")).toUInt()});
    }
    return true;
}

enum class Activation { Connected, Failed, Pending };

Activation waitForActivation(const QDBusConnection &bus, const QString &activePath)
{
    QElapsedTimer elapsed;
    elapsed.start();
    while (!elapsed.hasExpired(kNetworkConnectWaitMs)) {
        const auto props = nmGetAll(bus, activePath,
            QStringLiteral("org.freedesktop.NetworkManager.Connection.Active"));
        if (props.isEmpty()) {
            const auto active = nmGetAll(bus, QString::fromLatin1(kNmRootPath), QString::fromLatin1(kNmService))
                                    .value(QStringLiteral("ActiveConnections"));
            if (active.isValid() && !qdbus_cast<QList<QDBusObjectPath>>(active).contains(QDBusObjectPath(activePath)))
                return Activation::Failed;
            return Activation::Pending;
        }
        const uint state = props.value(QStringLiteral("State")).toUInt();
        if (state == 2)
            return Activation::Connected;
        if (state >= 3)
            return Activation::Failed;
        QThread::msleep(250);
    }
    return Activation::Pending;
}

} // namespace

namespace Detail {

QJsonArray matchWifiProfiles(const QString &device, QJsonArray networks)
{
    if (networks.isEmpty())
        return networks;
    const ScopedBusConnection guard(workerBusName(QStringLiteral("net")));
    const auto bus = QDBusConnection::connectToBus(QDBusConnection::SystemBus, guard.name);
    QList<WifiProfile> profiles;
    if (!readProfiles(bus, device, profiles))
        return networks;
    for (qsizetype i = 0; i < networks.size(); ++i) {
        auto row = networks.at(i).toObject();
        const auto ssid = row.value(QStringLiteral("ssid")).toString().toUtf8();
        const auto key = row.value(QStringLiteral("keyManagement")).toString();
        // A network can have several profiles: each mistyped password used to
        // leave one. Offer the one that connected last, which those never did.
        QString uuid;
        qulonglong lastUsed = 0;
        for (const auto &profile : std::as_const(profiles)) {
            if (profile.uuid.isEmpty() || profile.temporary() || !profile.matches(ssid, key))
                continue;
            const auto used = profile.settings.value(connection)
                                  .value(QStringLiteral("timestamp")).toULongLong();
            // NetworkManager does not guarantee ListConnections order.
            if (uuid.isEmpty() || used > lastUsed || (used == lastUsed && profile.uuid < uuid)) {
                uuid = profile.uuid;
                lastUsed = used;
            }
        }
        row.insert(QStringLiteral("savedProfileUuid"), uuid);
        networks[i] = row;
    }
    return networks;
}

NmSettings nmWifiSettings(const QString &ssid, const QString &password, const QString &keyManagement)
{
    QVariantMap wireless{{QStringLiteral("ssid"), ssid.toUtf8()},
                         {QStringLiteral("mode"), QStringLiteral("infrastructure")}};
    QVariantMap sections{{QStringLiteral("802-11-wireless"), wireless},
                         {QStringLiteral("ipv4"),
                          QVariantMap{{QStringLiteral("method"), QStringLiteral("auto")}}},
                         {QStringLiteral("ipv6"),
                          QVariantMap{{QStringLiteral("method"), QStringLiteral("auto")}}}};
    if (!password.isEmpty()) {
        const auto key = keyManagement == QStringLiteral("sae") ? keyManagement : QStringLiteral("wpa-psk");
        sections.insert(security, QVariantMap{{QStringLiteral("key-mgmt"), key}, {QStringLiteral("psk"), password}});
    } else if (keyManagement == QStringLiteral("owe")) {
        sections.insert(security, QVariantMap{{QStringLiteral("key-mgmt"), keyManagement}});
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

bool disconnectActiveWifi(const QString &device, const QString &activePath)
{
    const ScopedBusConnection guard(workerBusName(QStringLiteral("net")));
    const auto bus = QDBusConnection::connectToBus(QDBusConnection::SystemBus, guard.name);
    const QString path = nmDevicePathByInterface(bus, device);
    if (path.isEmpty())
        return false;
    const QVariantMap props = nmGetAll(bus, path, QString::fromLatin1(kNmDeviceInterface));
    if (props.value(QStringLiteral("DeviceType")).toUInt() != 2
        || props.value(QStringLiteral("State")).toUInt() != 100
        || dbusPathOf(props.value(QStringLiteral("ActiveConnection"))) != activePath)
        return false;
    // Target this activation, so a subsequent switch on the same device
    // cannot cause the replacement connection to be disconnected.
    return nmCallBounded(bus, QString::fromLatin1(kNmRootPath), QString::fromLatin1(kNmService),
                         QStringLiteral("DeactivateConnection"),
                         {QVariant::fromValue(QDBusObjectPath(activePath))}, 15000)
        .type() == QDBusMessage::ReplyMessage;
}

NetworkWorkerResult networkConnectWorker(const NmConnectRequest &request)
{
    const auto &device = request.device;
    const auto &settings = request.settings;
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

    const auto ssid = settings.value(wireless).value(QStringLiteral("ssid")).toByteArray();
    const auto password = settings.value(security).value(QStringLiteral("psk")).toString();
    const bool enterprise = settings.contains(eap);
    const bool reuse = !request.savedProfileUuid.isEmpty() && password.isEmpty() && !enterprise;
    // Older clients omit the mode. A supplied password can only edit a personal profile.
    const auto mode = !request.keyManagement.isEmpty() ? request.keyManagement
        : !password.isEmpty() ? QStringLiteral("personal") : reuse ? QString() : QStringLiteral("open");
    QList<WifiProfile> profiles;
    if (!readProfiles(bus, device, profiles)) {
        out.code = QStringLiteral("network-unavailable");
        return out;
    }
    const WifiProfile *saved = nullptr;
    for (const auto &profile : std::as_const(profiles)) {
        if (profile.ssid != ssid || (!mode.isEmpty() && !profile.matches(ssid, mode)))
            continue;
        if (profile.temporary()) {
            if (!reuse) {
                out.code = QStringLiteral("network-pending");
                return out;
            }
            continue;
        }
        if (!request.savedProfileUuid.isEmpty() && profile.uuid != request.savedProfileUuid)
            continue;
        if (saved || (request.savedProfileUuid.isEmpty() && !enterprise)) {
            out.code = QStringLiteral("network-profile-changed");
            return out;
        }
        saved = &profile;
    }
    if (!saved && !request.savedProfileUuid.isEmpty()) {
        out.code = QStringLiteral("network-profile-changed");
        return out;
    }

    const auto deviceArg = QVariant::fromValue(QDBusObjectPath(devicePath));
    const auto anyAp = QVariant::fromValue(QDBusObjectPath(QStringLiteral("/")));
    NmSettings updated;
    QVariantList args;
    QString method;
    if (reuse) {
        method = QStringLiteral("ActivateConnection");
        args = {QVariant::fromValue(QDBusObjectPath(saved->path)), deviceArg, anyAp};
    } else {
        // NetworkManager owns the trial lifetime, including cancellation, lost
        // replies and slow DHCP. Never delete a profile on a worker timeout.
        NmSettings trial = settings;
        if (saved) {
            // Never promote somebody else's in-memory configuration to disk.
            const bool ownedEnterprise = saved->settings.value(connection).value(QStringLiteral("id"))
                == settings.value(connection).value(QStringLiteral("id"));
            if (!saved->version || saved->flags != 0 || (enterprise && !ownedEnterprise)) {
                out.code = QStringLiteral("network-profile-protected");
                out.message = QStringLiteral("请在网络设置中修改此配置");
                return out;
            }
            updated = saved->settings;
            if (enterprise) {
                const auto fields = settings.value(eap);
                updated[eap].remove(QStringLiteral("anonymous-identity"));
                for (auto it = fields.cbegin(); it != fields.cend(); ++it)
                    updated[eap].insert(it.key(), it.value());
            } else {
                if (password.isEmpty() || !saved->matches(ssid, QStringLiteral("personal")))
                    return out;
                updated[security].insert(QStringLiteral("psk"), password);
            }
            trial = updated;
            trial[connection].insert(QStringLiteral("uuid"), settings.value(connection).value(QStringLiteral("uuid")));
            trial[connection].insert(QStringLiteral("autoconnect"), false);
        }
        method = QStringLiteral("AddAndActivateConnection2");
        args = {QVariant::fromValue(trial), deviceArg, anyAp,
                QVariantMap{{QStringLiteral("persist"), QStringLiteral("volatile")}}};
    }
    const auto reply = nmCallBounded(bus, QString::fromLatin1(kNmRootPath), QString::fromLatin1(kNmService),
                                     method, args, kNetworkConnectWaitMs);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().size() < (reuse ? 1 : 2)) {
        if (reply.errorName() == QStringLiteral("org.freedesktop.DBus.Error.NoReply"))
            out.code = QStringLiteral("network-pending");
        return out;
    }
    const auto activePath = qvariant_cast<QDBusObjectPath>(reply.arguments().at(reuse ? 0 : 1)).path();
    if (activePath.size() < 2)
        return out;
    const auto state = waitForActivation(bus, activePath);
    if (state != Activation::Connected) {
        if (state == Activation::Pending)
            out.code = QStringLiteral("network-pending");
        return out;
    }
    if (!reuse) {
        const auto path = saved ? saved->path : qvariant_cast<QDBusObjectPath>(reply.arguments().first()).path();
        const auto persist = saved ? QStringLiteral("Update2") : QStringLiteral("Save");
        QVariantList changes;
        if (saved) {
            // TO_DISK with optimistic concurrency. The active clone stays
            // volatile until disconnect, while the original keeps its UUID.
            changes = {QVariant::fromValue(updated), 1u, QVariantMap{{QStringLiteral("version-id"), saved->version}}};
        }
        if (nmCallBounded(bus, path, QString::fromLatin1(kNmConnectionInterface), persist, changes,
                          15000).type() != QDBusMessage::ReplyMessage) {
            out.code = QStringLiteral("network-save-failed");
            out.message = QStringLiteral("连接已建立，但未能保存网络配置");
            return out;
        }
    }
    out.ok = true;
    out.result = QJsonObject{{QStringLiteral("connected"), true}};
    out.watchPaths = {devicePath};
    return out;
}

} // namespace Detail

} // namespace KosPlatform
