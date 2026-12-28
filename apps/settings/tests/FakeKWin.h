#pragma once

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusVirtualObject>

// Stands in for KWin on the session bus and counts the calls to reconfigure().
class FakeKWin : public QDBusVirtualObject
{
public:
    bool start()
    {
        QDBusConnection bus = QDBusConnection::sessionBus();
        return bus.registerVirtualObject(QStringLiteral("/KWin"), this)
            && bus.registerService(QStringLiteral("org.kde.KWin"));
    }

    QString introspect(const QString &) const override { return {}; }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &bus) override
    {
        if (message.member() != QStringLiteral("reconfigure"))
            return false;
        ++reconfigured;
        return bus.send(message.createReply());
    }

    int reconfigured = 0;
};
