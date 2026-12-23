#pragma once

#include "../src/daemon/PlatformNetworkBackend.h"

#include <QCoreApplication>
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusVirtualObject>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QStringList>

// A NetworkManager with one Wi-Fi device, enough for networkConnectWorker().
// The password of the activated profile decides how the activation goes.
class FakeNetworkManager : public QDBusVirtualObject {
public:
    using Settings = KosPlatform::NmSettings;
    using AddressData = QList<QVariantMap>;

    static constexpr auto Root = "/org/freedesktop/NetworkManager";
    static constexpr auto Device = "/org/freedesktop/NetworkManager/Devices/1";
    static constexpr auto SavedUuid = "11111111-2222-3333-4444-555555555555";

    static int serve()
    {
        qDBusRegisterMetaType<Settings>();
        qDBusRegisterMetaType<AddressData>();
        QDBusConnection bus = QDBusConnection::systemBus();
        FakeNetworkManager manager;
        manager.add({{QStringLiteral("connection"),
                      {{QStringLiteral("id"), QStringLiteral("Home")},
                       {QStringLiteral("uuid"), QString::fromLatin1(SavedUuid)},
                       {QStringLiteral("type"), QStringLiteral("802-11-wireless")},
                       {QStringLiteral("autoconnect-priority"), 7}}},
                     {QStringLiteral("802-11-wireless"),
                      {{QStringLiteral("ssid"), QByteArray("Home")}}},
                     {QStringLiteral("802-11-wireless-security"),
                      {{QStringLiteral("key-mgmt"), QStringLiteral("sae")},
                       {QStringLiteral("psk"), QStringLiteral("old-password")}}},
                     {QStringLiteral("ipv4"),
                      {{QStringLiteral("method"), QStringLiteral("manual")},
                       {QStringLiteral("address-data"), QVariant::fromValue(AddressData{
                            {{QStringLiteral("address"), QStringLiteral("192.0.2.7")},
                             {QStringLiteral("prefix"), 24U}}})}}}});
        if (!bus.registerVirtualObject(QString::fromLatin1(Root), &manager,
                                       QDBusConnection::SubPath)
            || !bus.registerService(QStringLiteral("org.freedesktop.NetworkManager")))
            return 1;
        return QCoreApplication::exec();
    }

    QString introspect(const QString &) const override { return {}; }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &bus) override
    {
        const QString path = message.path();
        const QString method = message.member();
        const QVariantList arguments = message.arguments();
        if (method == QLatin1String("GetAll"))
            return properties(message, bus);
        if (method == QLatin1String("GetDevices"))
            return bus.send(message.createReply(QVariant::fromValue(
                QList<QDBusObjectPath>{QDBusObjectPath(QString::fromLatin1(Device))})));
        if (method == QLatin1String("Dump"))
            return bus.send(message.createReply(dump()));
        if (method == QLatin1String("AddConnection"))
            return bus.send(message.createReply(QVariant::fromValue(
                QDBusObjectPath(add(qdbus_cast<Settings>(arguments.constFirst()))))));
        if (method == QLatin1String("ListConnections")) {
            QList<QDBusObjectPath> paths;
            for (auto it = m_profiles.cbegin(); it != m_profiles.cend(); ++it)
                paths.append(QDBusObjectPath(it.key()));
            return bus.send(message.createReply(QVariant::fromValue(paths)));
        }
        if (method == QLatin1String("GetConnectionByUuid")) {
            for (auto it = m_profiles.cbegin(); it != m_profiles.cend(); ++it) {
                if (value(it.value(), "connection", "uuid") == arguments.constFirst())
                    return bus.send(message.createReply(
                        QVariant::fromValue(QDBusObjectPath(it.key()))));
            }
        }
        if (method == QLatin1String("ActivateConnection")) {
            const QString profile = qvariant_cast<QDBusObjectPath>(arguments.constFirst()).path();
            m_outcome = value(m_profiles.value(profile), "802-11-wireless-security", "psk").toString();
            m_reads = 0;
            if (m_outcome != QLatin1String("not-accepted"))
                return bus.send(message.createReply(QVariant::fromValue(QDBusObjectPath(active()))));
        }
        if (m_profiles.contains(path)) {
            if (method == QLatin1String("GetSettings")) {
                Settings settings = m_profiles.value(path);
                settings[QStringLiteral("802-11-wireless-security")].remove(QStringLiteral("psk"));
                return bus.send(message.createReply(QVariant::fromValue(settings)));
            }
            if (method == QLatin1String("Update")) {
                m_profiles[path] = qdbus_cast<Settings>(arguments.constFirst());
                return bus.send(message.createReply());
            }
            if (method == QLatin1String("Delete")) {
                m_profiles.remove(path);
                return bus.send(message.createReply());
            }
        }
        return bus.send(message.createErrorReply(QStringLiteral("org.kos.Test.Failed"), method));
    }

private:
    static QString active() { return QString::fromLatin1(Root) + QStringLiteral("/ActiveConnection/1"); }

    static QVariant value(const Settings &settings, const char *section, const char *key)
    {
        return settings.value(QString::fromLatin1(section)).value(QString::fromLatin1(key));
    }

    QString add(const Settings &settings)
    {
        const QString path = QString::fromLatin1(Root) + QStringLiteral("/Settings/%1").arg(++m_serial);
        m_profiles.insert(path, settings);
        return path;
    }

    bool properties(const QDBusMessage &message, const QDBusConnection &bus)
    {
        const bool gone = m_outcome == QLatin1String("wrong-password") && m_reads > 1;
        if (message.path() == QLatin1String(Root)) {
            QList<QDBusObjectPath> connections;
            if (!gone)
                connections.append(QDBusObjectPath(active()));
            return bus.send(message.createReply(QVariantMap{
                {QStringLiteral("ActiveConnections"), QVariant::fromValue(connections)}}));
        }
        if (message.path() == QLatin1String(Device)) {
            const uint state = m_outcome == QLatin1String("asks-again") ? 60U : 70U;
            return bus.send(message.createReply(QVariantMap{
                {QStringLiteral("Interface"), QStringLiteral("wlan0")},
                {QStringLiteral("DeviceType"), 2U}, {QStringLiteral("State"), state}}));
        }
        ++m_reads;
        // The object of an ended activation disappears.
        if (gone || m_outcome == QLatin1String("unreadable"))
            return bus.send(message.createErrorReply(QStringLiteral("org.kos.Test.Gone"),
                                                     message.path()));
        const bool done = m_reads > 1;
        const uint state = done && m_outcome == QLatin1String("right-password") ? 2U
            : done && m_outcome == QLatin1String("deactivated") ? 4U : 1U;
        return bus.send(message.createReply(QVariantMap{{QStringLiteral("State"), state}}));
    }

    QString dump() const
    {
        QJsonArray profiles;
        for (const Settings &settings : m_profiles) {
            const AddressData addresses =
                qdbus_cast<AddressData>(value(settings, "ipv4", "address-data"));
            profiles.append(QJsonObject{
                {QStringLiteral("id"), value(settings, "connection", "id").toString()},
                {QStringLiteral("uuid"), value(settings, "connection", "uuid").toString()},
                {QStringLiteral("priority"),
                 value(settings, "connection", "autoconnect-priority").toInt()},
                {QStringLiteral("keyManagement"),
                 value(settings, "802-11-wireless-security", "key-mgmt").toString()},
                {QStringLiteral("password"),
                 value(settings, "802-11-wireless-security", "psk").toString()},
                {QStringLiteral("address"), addresses.isEmpty() ? QString()
                    : addresses.constFirst().value(QStringLiteral("address")).toString()}});
        }
        return QString::fromUtf8(QJsonDocument(profiles).toJson(QJsonDocument::Compact));
    }

    QMap<QString, Settings> m_profiles;
    QString m_outcome;
    int m_serial = 0;
    int m_reads = 0;
};
