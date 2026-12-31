#include "PlatformDbus.h"
#include "PlatformNetworkBackend.h"

#include <QByteArray>
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QList>
#include <QMetaType>
#include <QSet>
#include <QVariant>

namespace KosPlatform {
using namespace Detail;

namespace {

struct NmWirelessInfo {
    QString ssid;
    int strength = -1;
    QString accessPointPath;
};

// NMConnectivity enum -> the strings nmcli printed, so the contract result
// keeps the same vocabulary.
QString nmConnectivityName(uint connectivity)
{
    switch (connectivity) {
    case 1: return QStringLiteral("none");
    case 2: return QStringLiteral("portal");
    case 3: return QStringLiteral("limited");
    case 4: return QStringLiteral("full");
    default: return QStringLiteral("unknown");
    }
}

// NMDeviceState -> the strings the old nmcli parser produced.
QString nmDeviceStateName(uint state)
{
    if (state == 100)
        return QStringLiteral("connected");
    if (state == 30)
        return QStringLiteral("disconnected");
    if (state == 110)
        return QStringLiteral("disconnecting");
    if (state >= 40 && state < 100)
        return QStringLiteral("connecting");
    return QStringLiteral("unknown");
}

// Every path read through here is appended to `watched` so the caller can
// subscribe PropertiesChanged and drop the reply cache as soon as any piece
QString nmReadActiveConnectionId(const QDBusConnection &bus,
                                 const QString &activeConnectionPath,
                                 QSet<QString> *watched)
{
    if (activeConnectionPath.isEmpty() || activeConnectionPath == QStringLiteral("/"))
        return {};
    if (watched)
        watched->insert(activeConnectionPath);
    return nmGetAll(bus, activeConnectionPath,
                    QStringLiteral("org.freedesktop.NetworkManager.Connection.Active"))
        .value(QStringLiteral("Id")).toString();
}

QString nmReadIpv4(const QDBusConnection &bus, const QString &ip4ConfigPath,
                   QSet<QString> *watched)
{
    if (ip4ConfigPath.isEmpty() || ip4ConfigPath == QStringLiteral("/"))
        return {};
    if (watched)
        watched->insert(ip4ConfigPath);
    const QVariantMap props = nmGetAll(bus, ip4ConfigPath,
        QStringLiteral("org.freedesktop.NetworkManager.IP4Config"));
    const QVariant addressData = props.value(QStringLiteral("AddressData"));
    if (addressData.metaType() != QMetaType::fromType<QDBusArgument>())
        return {};
    QDBusArgument argument = qvariant_cast<QDBusArgument>(addressData);
    argument.beginArray();
    QString address;
    while (!argument.atEnd()) {
        // aa{sv}: each a{sv} element demarshals straight into QVariantMap.
        // No endArray() -- the local argument is discarded anyway, and calling
        // it on a received message only prints a "read-only object" warning.
        QVariantMap fields;
        argument >> fields;
        const QString found = fields.value(QStringLiteral("address")).toString();
        if (!found.isEmpty() && address.isEmpty())
            address = found;
    }
    return address;
}

NmWirelessInfo nmReadWireless(const QDBusConnection &bus,
                              const QVariantMap &deviceProps,
                              QSet<QString> *watched)
{
    NmWirelessInfo info;
    info.accessPointPath = dbusPathOf(
        deviceProps.value(QStringLiteral("ActiveAccessPoint")));
    if (info.accessPointPath.isEmpty() || info.accessPointPath == QStringLiteral("/"))
        return info;
    if (watched)
        watched->insert(info.accessPointPath);
    const QVariantMap accessPoint = nmGetAll(bus, info.accessPointPath,
        QStringLiteral("org.freedesktop.NetworkManager.AccessPoint"));
    const QByteArray ssid = accessPoint.value(QStringLiteral("Ssid")).toByteArray();
    if (!ssid.isEmpty())
        info.ssid = QString::fromUtf8(ssid);
    info.strength = qBound(0,
        accessPoint.value(QStringLiteral("Strength")).toInt(), 100);
    return info;
}

} // namespace

namespace Detail {

QVariantMap nmGetAll(const QDBusConnection &bus, const QString &path,
                     const QString &interface)
{
    return dbusGetAll(bus, kNmService, path, interface);
}

// The GetDevices method call both network workers need; bounded like every
// other D-Bus round-trip.
QList<QDBusObjectPath> nmGetDevices(const QDBusConnection &bus)
{
    QDBusInterface networkManager(QString::fromLatin1(kNmService),
                                  QString::fromLatin1(kNmRootPath),
                                  QString::fromLatin1(kNmService), bus);
    networkManager.setTimeout(kDbusCallTimeoutMs);
    const QDBusMessage reply = networkManager.call(QStringLiteral("GetDevices"));
    if (reply.type() == QDBusMessage::ReplyMessage
        && !reply.arguments().isEmpty())
        return qdbus_cast<QList<QDBusObjectPath>>(reply.arguments().constFirst());
    return {};
}

// Runs on m_dbusPool: the whole N+1 NM walk (registration check, manager
// GetAll, GetDevices, per-device GetAll/AC/Ip4/Wireless reads) is synchronous
// D-Bus and used to stall the socket event loop for seconds on slow-NM
// systems. watchNmPath is deliberately NOT called here -- it mutates
// m_nmWatchedPaths and registers signal matches on the main bus, so the
// touched paths go home in watchPaths for the main thread to subscribe.
NetworkWorkerResult networkRefreshWorker()
{
    const ScopedBusConnection guard(workerBusName(QStringLiteral("net")));
    const QDBusConnection bus = QDBusConnection::connectToBus(
        QDBusConnection::SystemBus, guard.name);

    NetworkWorkerResult out;
    QSet<QString> watched{QString::fromLatin1(kNmRootPath)};

    if (!dbusServiceRegistered(bus, QString::fromLatin1(kNmService))) {
        out.code = QStringLiteral("network-unavailable");
        out.message = QStringLiteral("平台网络状态查询失败");
        return out;
    }

    const QVariantMap manager = nmGetAll(bus, QString::fromLatin1(kNmRootPath),
                                         QString::fromLatin1(kNmService));
    if (manager.isEmpty()) {
        // A transient GetAll failure would otherwise serialize as
        // wifiEnabled:false/"unknown" -- answer retryable instead of caching
        // fabricated state for the Shell to render.
        out.code = QStringLiteral("network-unavailable");
        out.message = QStringLiteral("平台网络状态查询失败");
        return out;
    }

    const QList<QDBusObjectPath> devicePaths = nmGetDevices(bus);

    // PrimaryConnection can also refer to a bridge or another unsupported
    // device. Keep the best physical link and one independent row per medium.
    const QString primary = dbusPathOf(manager.value(QStringLiteral("PrimaryConnection")));
    struct Link {
        QVariantMap props;
        QString path;
        int rank = 0;
    } selectedLink, wired, wireless;
    for (const QDBusObjectPath &devicePath : devicePaths) {
        const QString path = devicePath.path();
        watched.insert(path);
        const QVariantMap device = nmGetAll(bus, path,
            QStringLiteral("org.freedesktop.NetworkManager.Device"));
        const uint type = device.value(QStringLiteral("DeviceType")).toUInt();
        if ((type != 1 && type != 2) || device.value(QStringLiteral("Interface")).toString().isEmpty())
            continue;
        const uint state = device.value(QStringLiteral("State")).toUInt();
        const bool isPrimary = state == 100 && primary.size() > 1
            && dbusPathOf(device.value(QStringLiteral("ActiveConnection"))) == primary;
        // Keep the first device on a tie. A disabled radio still needs a
        // name so the shell can distinguish it from missing hardware.
        const int rank = isPrimary ? 5 : state == 100 ? 4 : state >= 40 && state < 100 ? 3
            : state == 30 ? 2 : 1;
        const Link link{device, path, rank};
        if (rank > selectedLink.rank)
            selectedLink = link;
        if (type == 2 && rank > wireless.rank)
            wireless = link;
        if (type == 1 && rank > wired.rank && state >= 30) {
            // State alone cannot tell an unplugged port from an idle one.
            if (state == 100 || nmGetAll(bus, path,
                    QStringLiteral("org.freedesktop.NetworkManager.Device.Wired"))
                    .value(QStringLiteral("Carrier")).toBool())
                wired = link;
        }
    }

    const QVariantMap &selected = selectedLink.props;
    const uint type = selected.value(QStringLiteral("DeviceType")).toUInt();
    const uint state = selected.value(QStringLiteral("State")).toUInt();
    const QString deviceState = nmDeviceStateName(state);
    QString connectionName;
    QString ssid;
    QString ipv4;
    int signalStrength = -1;
    if (!selected.isEmpty() && state == 100) {
        connectionName = nmReadActiveConnectionId(bus,
            dbusPathOf(selected.value(QStringLiteral("ActiveConnection"))),
            &watched);
        if (type == 2) {
            const NmWirelessInfo wifi = nmReadWireless(bus,
                nmGetAll(bus, selectedLink.path,
                         QStringLiteral("org.freedesktop.NetworkManager.Device.Wireless")),
                &watched);
            ssid = wifi.ssid;
            signalStrength = wifi.strength;
        }
        ipv4 = nmReadIpv4(bus,
            dbusPathOf(selected.value(QStringLiteral("Ip4Config"))), &watched);
        if (ssid.isEmpty() && type == 2)
            ssid = connectionName;
        // Older clients request details separately after every refresh.
        out.detailsKey = QStringLiteral("network.details:")
            + selected.value(QStringLiteral("Interface")).toString();
        if (!out.detailsKey.endsWith(QLatin1Char(':')))
            out.detailsPrefill = QJsonObject{
                {QStringLiteral("available"), true},
                {QStringLiteral("connectionName"), connectionName},
                {QStringLiteral("ssid"), ssid},
                {QStringLiteral("ipv4"), ipv4},
                {QStringLiteral("macAddress"), selected.value(QStringLiteral("HwAddress")).toString()},
                {QStringLiteral("signalStrength"), signalStrength}};
    }

    const bool wifiConnected = wireless.props.value(QStringLiteral("State")).toUInt() == 100;
    const QString wifiActive = wifiConnected
        ? dbusPathOf(wireless.props.value(QStringLiteral("ActiveConnection"))) : QString();
    QString wifiSsid = ssid;
    int wifiStrength = signalStrength;
    if (wifiConnected && wireless.path != selectedLink.path) {
        const NmWirelessInfo wifi = nmReadWireless(bus, nmGetAll(bus, wireless.path,
            QStringLiteral("org.freedesktop.NetworkManager.Device.Wireless")), &watched);
        wifiSsid = wifi.ssid.isEmpty() ? nmReadActiveConnectionId(bus, wifiActive, &watched) : wifi.ssid;
        wifiStrength = wifi.strength;
    }

    out.result = QJsonObject{
        {QStringLiteral("available"), true},
        {QStringLiteral("networkingEnabled"),
         manager.value(QStringLiteral("NetworkingEnabled")).toBool()},
        {QStringLiteral("connectivity"),
         nmConnectivityName(manager.value(QStringLiteral("Connectivity")).toUInt())},
        {QStringLiteral("wifiEnabled"),
         manager.value(QStringLiteral("WirelessEnabled")).toBool()},
        {QStringLiteral("connectionType"),
         type == 2 ? QStringLiteral("wifi")
                   : type == 1 ? QStringLiteral("ethernet") : QStringLiteral("none")},
        {QStringLiteral("deviceName"), selected.value(QStringLiteral("Interface")).toString()},
        {QStringLiteral("wifiDeviceName"), wireless.props.value(QStringLiteral("Interface")).toString()},
        {QStringLiteral("wifiHardwareEnabled"), manager.value(QStringLiteral("WirelessHardwareEnabled"), true).toBool()},
        {QStringLiteral("wifiConnected"), wifiConnected},
        {QStringLiteral("wifiActiveConnection"), wifiActive},
        {QStringLiteral("wifiSsid"), wifiSsid},
        {QStringLiteral("wifiSignalStrength"), wifiStrength},
        {QStringLiteral("macAddress"), selected.value(QStringLiteral("HwAddress")).toString()},
        {QStringLiteral("connectionName"), connectionName},
        {QStringLiteral("deviceState"), deviceState},
        {QStringLiteral("ssid"), ssid},
        {QStringLiteral("signalStrength"), signalStrength},
        {QStringLiteral("ipv4"), ipv4}};
    if (!wired.path.isEmpty()) {
        const uint wiredState = wired.props.value(QStringLiteral("State")).toUInt();
        QJsonObject row{
            {QStringLiteral("deviceName"), wired.props.value(QStringLiteral("Interface")).toString()},
            {QStringLiteral("deviceState"), nmDeviceStateName(wiredState)}};
        if (wiredState == 100) {
            const bool reuse = wired.path == selectedLink.path;
            row.insert(QStringLiteral("connectionName"), reuse ? connectionName : nmReadActiveConnectionId(
                bus, dbusPathOf(wired.props.value(QStringLiteral("ActiveConnection"))), &watched));
            row.insert(QStringLiteral("ipv4"), reuse ? ipv4 : nmReadIpv4(
                bus, dbusPathOf(wired.props.value(QStringLiteral("Ip4Config"))), &watched));
        }
        out.result.insert(QStringLiteral("wired"), row);
    }
    out.ok = true;
    out.watchPaths = watched.values();
    return out;
}

// Same worker-thread walk for network.details:<device>: find the device by
// Interface name, then read its ActiveConnection/Ip4Config/Wireless state.
NetworkWorkerResult networkDetailsWorker(const QString &device)
{
    const ScopedBusConnection guard(workerBusName(QStringLiteral("net")));
    const QDBusConnection bus = QDBusConnection::connectToBus(
        QDBusConnection::SystemBus, guard.name);

    NetworkWorkerResult out;
    QSet<QString> watched{QString::fromLatin1(kNmRootPath)};

    if (!dbusServiceRegistered(bus, QString::fromLatin1(kNmService))) {
        out.code = QStringLiteral("network-unavailable");
        out.message = QStringLiteral("平台命令不可用");
        return out;
    }

    QVariantMap found;
    QString foundPath;
    const QList<QDBusObjectPath> devicePaths = nmGetDevices(bus);
    for (const QDBusObjectPath &devicePath : devicePaths) {
        watched.insert(devicePath.path());
        const QVariantMap props = nmGetAll(bus, devicePath.path(),
            QStringLiteral("org.freedesktop.NetworkManager.Device"));
        if (props.value(QStringLiteral("Interface")).toString() == device) {
            found = props;
            foundPath = devicePath.path();
            break;
        }
    }
    if (found.isEmpty()) {
        out.code = QStringLiteral("network-device-unavailable");
        out.message = QStringLiteral("平台命令执行失败");
        return out;
    }

    const QString connectionName = nmReadActiveConnectionId(bus,
        dbusPathOf(found.value(QStringLiteral("ActiveConnection"))), &watched);
    const QString ipv4 = nmReadIpv4(bus,
        dbusPathOf(found.value(QStringLiteral("Ip4Config"))), &watched);
    QString ssid = connectionName;
    int signalStrength = -1;
    if (found.value(QStringLiteral("DeviceType")).toUInt() == 2) {
        const NmWirelessInfo wifi = nmReadWireless(bus,
            nmGetAll(bus, foundPath,
                     QStringLiteral("org.freedesktop.NetworkManager.Device.Wireless")),
            &watched);
        if (!wifi.ssid.isEmpty())
            ssid = wifi.ssid;
        signalStrength = wifi.strength;
    }

    out.result = QJsonObject{{QStringLiteral("available"), true},
                             {QStringLiteral("connectionName"), connectionName},
                             {QStringLiteral("ssid"), ssid},
                             {QStringLiteral("ipv4"), ipv4},
                             {QStringLiteral("macAddress"), found.value(QStringLiteral("HwAddress")).toString()},
                             {QStringLiteral("signalStrength"), signalStrength}};
    out.ok = true;
    out.watchPaths = watched.values();
    return out;
}

} // namespace Detail

} // namespace KosPlatform
