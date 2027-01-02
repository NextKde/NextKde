#include "WallpaperPalettePublisher.h"

#include <QDBusConnection>
#include <QRegularExpression>
#include <QUuid>

namespace KosPlatform {
namespace {
const auto service = QStringLiteral("org.nextkde.WallpaperPalette1");
const auto path = QStringLiteral("/org/nextkde/WallpaperPalette1");
}

WallpaperPalettePublisher::~WallpaperPalettePublisher()
{
    stop();
}

bool WallpaperPalettePublisher::start()
{
    if (!m_connection.isEmpty())
        return true;
    const auto id = QUuid::createUuid().toString();
    auto bus = QDBusConnection::connectToBus(QDBusConnection::SessionBus, id);
    if (!bus.isConnected()
            || !bus.registerObject(path, &m_target, QDBusConnection::ExportAdaptors)
            || !bus.registerService(service)) {
        bus.unregisterObject(path);
        QDBusConnection::disconnectFromBus(id);
        return false;
    }
    m_connection = id;
    return true;
}

void WallpaperPalettePublisher::stop()
{
    m_owner.clear();
    if (m_connection.isEmpty())
        return;
    QDBusConnection bus(m_connection);
    bus.unregisterService(service);
    bus.unregisterObject(path);
    QDBusConnection::disconnectFromBus(m_connection);
    m_connection.clear();
    m_published.bytes.clear();
}

quint64 WallpaperPalettePublisher::beginHandoff()
{
    stop();
    return ++m_generation;
}

void WallpaperPalettePublisher::confirm(quint64 generation, QLocalSocket *sender)
{
    // A late proxy reply cannot revive a restored or superseded wallpaper.
    if (generation == m_generation && sender && sender->state() == QLocalSocket::ConnectedState)
        m_owner = sender;
}

void WallpaperPalettePublisher::disconnected(QLocalSocket *sender)
{
    if (sender == m_owner)
        stop();
}

bool WallpaperPalettePublisher::update(QLocalSocket *sender, const QJsonObject &payload)
{
    const auto value = payload.value(QStringLiteral("rgb"));
    if (!sender || m_owner != sender || payload.size() != 1 || !value.isString())
        return false;
    const auto hex = value.toString();
    static const QRegularExpression pair(QStringLiteral("^[0-9a-fA-F]{12}$"));
    if (!hex.isEmpty() && (hex.size() != 12 || !pair.match(hex).hasMatch()))
        return false;
    const auto bytes = QByteArray::fromHex(hex.toLatin1());
    if (bytes == m_published.bytes)
        return true;
    if (!start())
        return false;
    m_published.bytes = bytes;
    emit m_published.Changed(bytes);
    return true;
}

} // namespace KosPlatform
