#include "../src/daemon/PlatformNetworkBackend.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusVirtualObject>
#include <QElapsedTimer>
#include <QJsonObject>
#include <QProcess>
#include <QStandardPaths>
#include <QThread>
#include <csignal>
#include <sys/prctl.h>
#undef NDEBUG
#include <cassert>

// network.refresh against a private bus: which device answers as the active
// one, and what the wired interface reports next to it.
namespace {

const QString Service = QStringLiteral("org.freedesktop.NetworkManager");
const QString Root = QStringLiteral("/org/freedesktop/NetworkManager");
using Properties = QVariantMap;
using AddressData = QList<QVariantMap>;

QVariant object(const QString &suffix)
{
    return QVariant::fromValue(QDBusObjectPath(suffix.isEmpty() ? QStringLiteral("/")
                                                                : Root + suffix));
}

class FakeManager : public QDBusVirtualObject {
public:
    QString introspect(const QString &) const override { return {}; }
    bool handleMessage(const QDBusMessage &message, const QDBusConnection &bus) override
    {
        if (message.member() == QLatin1String("Load")) {
            load(message.arguments().constFirst().toString());
            return bus.send(message.createReply());
        }
        if (message.member() == QLatin1String("GetDevices"))
            return bus.send(message.createReply(QVariant::fromValue(m_devices)));
        if (message.member() == QLatin1String("GetAll") && m_objects.contains(message.path()))
            return bus.send(message.createReply(m_objects.value(message.path())));
        return bus.send(message.createErrorReply(QStringLiteral("org.kos.Test.Failed"),
                                                 message.member()));
    }

private:
    // Device n owns connection n and address 192.0.2.n.
    void device(uint type, const QString &name, uint state)
    {
        const int n = m_devices.size() + 1;
        const QString id = QString::number(n);
        const bool active = state >= 40 && state <= 110;
        m_devices.append(QDBusObjectPath(Root + QStringLiteral("/Devices/") + id));
        m_objects.insert(m_devices.constLast().path(),
            Properties{{QStringLiteral("DeviceType"), type},
                       {QStringLiteral("Interface"), name},
                       {QStringLiteral("State"), state},
                       {QStringLiteral("ActiveConnection"),
                        object(active ? QStringLiteral("/Active/") + id : QString())},
                       {QStringLiteral("Ip4Config"),
                        object(active ? QStringLiteral("/Ip/") + id : QString())}});
        m_objects.insert(Root + QStringLiteral("/Active/") + id,
            Properties{{QStringLiteral("Id"), QStringLiteral("Profile ") + id}});
        m_objects.insert(Root + QStringLiteral("/Ip/") + id,
            Properties{{QStringLiteral("AddressData"), QVariant::fromValue(AddressData{
                {{QStringLiteral("address"), QStringLiteral("192.0.2.") + id}}})}});
    }

    void load(const QString &scenario)
    {
        constexpr uint wired = 1, wifi = 2;
        m_objects.clear();
        m_devices.clear();
        QString primary;
        device(wifi, QStringLiteral("wlan0"), 100);
        if (scenario == QLatin1String("both-wired-route")) {
            device(wired, QStringLiteral("enp1"), 100);
            primary = QStringLiteral("/Active/2");
        } else if (scenario == QLatin1String("both-wifi-route")) {
            device(wired, QStringLiteral("enp1"), 100);
            primary = QStringLiteral("/Active/1");
        } else if (scenario == QLatin1String("no-cable")) {
            device(wired, QStringLiteral("enp1"), 20);
            primary = QStringLiteral("/Active/1");
        } else if (scenario == QLatin1String("two-ports")) {
            device(wired, QStringLiteral("enp1"), 30);
            device(wired, QStringLiteral("enp2"), 70);
        }
        m_objects.insert(Root,
            Properties{{QStringLiteral("NetworkingEnabled"), true},
                       {QStringLiteral("WirelessEnabled"), true},
                       {QStringLiteral("Connectivity"), 4U},
                       {QStringLiteral("PrimaryConnection"), object(primary)}});
    }

    QHash<QString, Properties> m_objects;
    QList<QDBusObjectPath> m_devices;
};

int serve()
{
    qDBusRegisterMetaType<AddressData>();
    QDBusConnection bus = QDBusConnection::systemBus();
    FakeManager manager;
    if (!bus.registerVirtualObject(Root, &manager, QDBusConnection::SubPath)
        || !bus.registerService(Service))
        return 1;
    return QCoreApplication::exec();
}

// Neither child may outlive a failed assertion: it would hold CTest's pipe.
void startChild(QProcess &process, const QString &program, const QStringList &arguments)
{
    process.setChildProcessModifier([] { ::prctl(PR_SET_PDEATHSIG, SIGKILL); });
    process.start(program, arguments);
    assert(process.waitForStarted(3000));
}

QJsonObject refresh(const QString &scenario)
{
    auto load = QDBusMessage::createMethodCall(Service, Root, QStringLiteral("org.kos.Test"),
                                               QStringLiteral("Load"));
    load.setArguments({scenario});
    assert(QDBusConnection::systemBus().call(load, QDBus::Block, 3000).type()
           == QDBusMessage::ReplyMessage);
    const auto out = KosPlatform::Detail::networkRefreshWorker();
    assert(out.ok);
    return out.result;
}

} // namespace

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    if (app.arguments().value(1) == QLatin1String("--serve"))
        return serve();

    QProcess daemon;
    startChild(daemon, QStandardPaths::findExecutable(QStringLiteral("dbus-daemon")),
               {QStringLiteral("--session"), QStringLiteral("--nofork"),
                QStringLiteral("--nopidfile"), QStringLiteral("--print-address=1")});
    assert(daemon.waitForReadyRead(3000));
    qputenv("DBUS_SYSTEM_BUS_ADDRESS", daemon.readAllStandardOutput().trimmed());
    QProcess fake;
    startChild(fake, app.applicationFilePath(), {QStringLiteral("--serve")});
    QElapsedTimer timer;
    timer.start();
    while (!QDBusConnection::systemBus().interface()->isServiceRegistered(Service)) {
        assert(timer.elapsed() < 5000);
        QThread::msleep(20);
    }

    const auto text = [](const QJsonObject &value, const char *key) {
        return value.value(QLatin1String(key)).toString();
    };

    // Wi-Fi is listed first and is connected too, but the cable carries the
    // default route, so the cable is the active connection.
    QJsonObject result = refresh(QStringLiteral("both-wired-route"));
    assert(text(result, "connectionType") == QLatin1String("ethernet"));
    assert(text(result, "deviceName") == QLatin1String("enp1"));
    assert(text(result, "ipv4") == QLatin1String("192.0.2.2"));
    assert(text(result, "wifiDeviceName") == QLatin1String("wlan0"));

    // The cable is still reported while Wi-Fi is the active connection.
    result = refresh(QStringLiteral("both-wifi-route"));
    assert(text(result, "connectionType") == QLatin1String("wifi"));
    assert(text(result, "ipv4") == QLatin1String("192.0.2.1"));
    QJsonObject wired = result.value(QStringLiteral("wired")).toObject();
    assert(text(wired, "deviceName") == QLatin1String("enp1"));
    assert(text(wired, "deviceState") == QLatin1String("connected"));
    assert(text(wired, "connectionName") == QLatin1String("Profile 2"));
    assert(text(wired, "ipv4") == QLatin1String("192.0.2.2"));

    // A port without a cable is nothing to show.
    assert(!refresh(QStringLiteral("no-cable")).contains(QStringLiteral("wired")));

    // Of two ports the one that is connecting is the interesting one. It has
    // no usable name or address yet.
    result = refresh(QStringLiteral("two-ports"));
    assert(text(result, "connectionType") == QLatin1String("wifi"));
    wired = result.value(QStringLiteral("wired")).toObject();
    assert(text(wired, "deviceName") == QLatin1String("enp2"));
    assert(text(wired, "deviceState") == QLatin1String("connecting"));
    assert(text(wired, "ipv4").isEmpty());

    fake.kill();
    fake.waitForFinished(1000);
    daemon.kill();
    daemon.waitForFinished(1000);
    qInfo("network refresh: default route, wired interface and unplugged port passed");
    return 0;
}
