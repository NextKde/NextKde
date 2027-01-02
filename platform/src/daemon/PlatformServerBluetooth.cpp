#include "PlatformServer.h"
#include "BluetoothData.h"
#include "PlatformDbus.h"
#include "PlatformProcess.h"

#include <QDBusPendingCallWatcher>
#include <QDBusVariant>
#include <QFile>
#include <QTimer>
#include <linux/rfkill.h>

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDir>
#include <QJsonArray>
#include <QMetaType>
#include <QRegularExpression>
#include <QVariant>

namespace KosPlatform {
using namespace Detail;

namespace {

constexpr int kBluetoothCacheTtlMs = 20000;

// The power request has no adapter id. Only lift a block when the controller
// and its own rfkill switch are unambiguous. Never change a platform-wide switch.
QString unblockSingleAdapter()
{
    const QDir devices(QStringLiteral("/sys/class/bluetooth"));
    const auto names = devices.entryList({QStringLiteral("hci*")}, QDir::Dirs);
    static const QRegularExpression controller(QStringLiteral("^hci[0-9]+$"));
    if (names.size() != 1 || !controller.match(names.first()).hasMatch())
        return {};
    const QDir adapter(devices.filePath(names.first()));
    const auto switches = adapter.entryList({QStringLiteral("rfkill*")}, QDir::Dirs);
    if (switches.size() != 1)
        return {};
    const QDir radio(adapter.filePath(switches.first()));
    const auto read = [&radio](const QString &attribute) {
        QFile file(radio.filePath(attribute));
        return file.open(QIODevice::ReadOnly) ? file.read(32).trimmed() : QByteArray();
    };
    if (read(QStringLiteral("type")) != "bluetooth" || read(QStringLiteral("soft")) != "1"
        || read(QStringLiteral("hard")) != "0")
        return {};
    bool valid = false;
    rfkill_event event{};
    event.idx = switches.first().sliced(6).toUInt(&valid); // rfkill<N>
    event.type = RFKILL_TYPE_BLUETOOTH;
    event.op = RFKILL_OP_CHANGE;
    QFile device(QStringLiteral("/dev/rfkill"));
    if (!valid || !device.open(QIODevice::WriteOnly | QIODevice::ExistingOnly | QIODevice::Unbuffered)
        || device.write(reinterpret_cast<const char *>(&event), sizeof(event)) != sizeof(event))
        return {};
    return QStringLiteral("/org/bluez/") + names.first();
}

} // namespace

void PlatformServer::powerUnblockedAdapter(QLocalSocket *socket, const QJsonObject &request,
                                           const QString &adapter, quint64 revision, int attempt)
{
    if (!socket)
        return;
    if (revision != m_bluetoothPowerRevision) {
        respond(socket, request, false, {}, QStringLiteral("cancelled"), QStringLiteral("蓝牙开关请求已被替代"));
        return;
    }
    auto call = QDBusMessage::createMethodCall(QString::fromLatin1(kBluezService), adapter,
        QStringLiteral("org.freedesktop.DBus.Properties"), QStringLiteral("Set"));
    call << QStringLiteral("org.bluez.Adapter1") << QStringLiteral("Powered")
         << QVariant::fromValue(QDBusVariant(true));
    auto *watcher = new QDBusPendingCallWatcher(
        QDBusConnection::systemBus().asyncCall(call, kDbusCallTimeoutMs), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this,
        [this, peer = QPointer<QLocalSocket>(socket), request, adapter, revision, attempt](QDBusPendingCallWatcher *done) {
            const auto reply = done->reply();
            done->deleteLater();
            invalidateReplies(QStringLiteral("bluetooth."));
            if (!peer)
                return;
            // BlueZ may still be processing the kernel notification. Retry only
            // a reported block, never a timeout, authorization error or new toggle.
            if (reply.errorName() == QStringLiteral("org.bluez.Error.Blocked")
                && revision == m_bluetoothPowerRevision && attempt < 4) {
                QTimer::singleShot(50 << attempt, this, [this, peer, request, adapter, revision, attempt] {
                    powerUnblockedAdapter(peer.data(), request, adapter, revision, attempt + 1);
                });
            } else if (reply.type() == QDBusMessage::ReplyMessage) {
                respond(peer.data(), request, true, parseOutput({}, 0));
            } else {
                respond(peer.data(), request, false, {}, QStringLiteral("command-failed"),
                        QStringLiteral("无法开启蓝牙"), true);
            }
        });
}

void PlatformServer::runBluetoothList(QLocalSocket *socket, const QJsonObject &request)
{
    const QString key = QStringLiteral("bluetooth.list");
    if (serveCachedReply(socket, request, key))
        return;

    // With no Bluetooth hardware at all there is nothing BlueZ could report;
    // answer without a D-Bus round-trip.
    const QDir bluetoothClass(QStringLiteral("/sys/class/bluetooth"));
    const bool hasHardware = bluetoothClass.exists()
        && !bluetoothClass.entryList(QDir::Dirs | QDir::NoDotAndDotDot).isEmpty();
    const QDBusConnection bus = QDBusConnection::systemBus();
    const bool serviceRegistered = hasHardware
        && dbusServiceRegistered(bus, QString::fromLatin1(kBluezService));
    // Arm the ObjectManager watch even while the service is down so BlueZ
    // appearing later invalidates the "unavailable" snapshot instead of
    // waiting out the TTL.
    if (hasHardware)
        watchBluezManager();
    if (!serviceRegistered) {
        const QJsonObject result{{QStringLiteral("available"), false},
                                 {QStringLiteral("powered"), false},
                                 {QStringLiteral("devices"), QJsonArray{}}};
        respond(socket, request, true, result);
        storeReply(key, kBluetoothCacheTtlMs, true, result);
        return;
    }

    // BlueZ exposes the full adapter/device tree through its ObjectManager;
    // one GetManagedObjects replaces the bluetoothctl show+devices chain.
    QDBusInterface objectManager(QString::fromLatin1(kBluezService),
                                 QStringLiteral("/"),
                                 QStringLiteral("org.freedesktop.DBus.ObjectManager"),
                                 bus);
    objectManager.setTimeout(kDbusCallTimeoutMs);
    const QDBusMessage reply = objectManager.call(QStringLiteral("GetManagedObjects"));
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty()
        || reply.arguments().constFirst().metaType()
            != QMetaType::fromType<QDBusArgument>()) {
        const QString code = QStringLiteral("command-failed");
        const QString message = QStringLiteral("无法读取蓝牙状态");
        respond(socket, request, false, {}, code, message, true);
        storeReply(key, kBluetoothCacheTtlMs, false, {}, code, message, true);
        return;
    }
    QDBusArgument argument = qvariant_cast<QDBusArgument>(reply.arguments().constFirst());
    // a{oa{sa{sv}}}: declare the nested map types so the template extractor
    // demarshals each level -- nested dicts landing in a bare QVariant end up
    // as unusable QDBusArgument/void* payloads.
    QMap<QDBusObjectPath, QMap<QString, QVariantMap>> objects;
    argument >> objects;

    bool adapterFound = false;
    bool powered = false;
    QJsonArray devices;
    for (auto it = objects.constBegin(); it != objects.constEnd(); ++it) {
        watchBluezPath(it.key().path());
        const QVariantMap adapter = it.value().value(QStringLiteral("org.bluez.Adapter1"));
        if (!adapter.isEmpty()) {
            adapterFound = true;
            powered = powered || adapter.value(QStringLiteral("Powered")).toBool();
        }
        const QVariantMap device = it.value().value(QStringLiteral("org.bluez.Device1"));
        if (device.isEmpty())
            continue;
        // The bluetoothctl `devices` list this replaces reported the paired
        // set; keep that scope (plus anything actually connected).
        if (!device.value(QStringLiteral("Paired")).toBool()
            && !device.value(QStringLiteral("Connected")).toBool())
            continue;
        const QVariantMap battery = it.value().value(QStringLiteral("org.bluez.Battery1"));
        devices.append(buildBluetoothDeviceObject(device, battery));
    }
    const QJsonObject result{{QStringLiteral("available"), adapterFound},
                             {QStringLiteral("powered"), powered},
                             {QStringLiteral("devices"), devices}};
    respond(socket, request, true, result);
    storeReply(key, kBluetoothCacheTtlMs, true, result);
}

bool PlatformServer::handleBluetoothOperation(QLocalSocket *socket, const QJsonObject &request)
{
    const QString op = operation(request);
    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    if (op == QStringLiteral("bluetooth.power")) {
        invalidateReplies(QStringLiteral("bluetooth."));
        ++m_bluetoothPowerRevision;
        const bool enabled = payload.value(QStringLiteral("enabled")).toBool();
        if (enabled) {
            const QString adapter = unblockSingleAdapter();
            if (!adapter.isEmpty()) {
                powerUnblockedAdapter(socket, request, adapter, m_bluetoothPowerRevision);
                return true;
            }
        }
        runCommand(socket, request, QStringLiteral("bluetoothctl"),
                   {QStringLiteral("power"), enabled ? QStringLiteral("on") : QStringLiteral("off")},
                   {}, 15000);
        return true;
    }
    if (op == QStringLiteral("bluetooth.list")) {
        runBluetoothList(socket, request);
        return true;
    }
    if (op == QStringLiteral("bluetooth.connect") || op == QStringLiteral("bluetooth.disconnect")) {
        invalidateReplies(QStringLiteral("bluetooth."));
        const QString address = payload.value(QStringLiteral("address")).toString().trimmed();
        static const QRegularExpression addressPattern(QStringLiteral("^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$"));
        if (!addressPattern.match(address).hasMatch()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-address"),
                    QStringLiteral("蓝牙地址无效"), false);
            return true;
        }
        runCommand(socket, request, QStringLiteral("bluetoothctl"),
                   {op == QStringLiteral("bluetooth.connect") ? QStringLiteral("connect") : QStringLiteral("disconnect"), address},
                   {}, 75000);
        return true;
    }
    return false;
}

} // namespace KosPlatform
