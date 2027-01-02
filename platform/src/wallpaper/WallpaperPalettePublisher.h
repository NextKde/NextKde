#pragma once

#include <QDBusAbstractAdaptor>
#include <QJsonObject>
#include <QPointer>
#include <QLocalSocket>

namespace KosPlatform {

// This adaptor is the entire public API. Never export the platform object's
// slots or share its normal bus connection with a sandboxed client.
class PublishedColors final : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.nextkde.WallpaperPalette1")
public:
    explicit PublishedColors(QObject *parent) : QDBusAbstractAdaptor(parent) {}
    QByteArray bytes;
public slots:
    QByteArray Read() const { return bytes; }
signals:
    void Changed(const QByteArray &rgb);
};

class WallpaperPalettePublisher final
{
public:
    ~WallpaperPalettePublisher();
    quint64 beginHandoff();
    void confirm(quint64 generation, QLocalSocket *sender);
    bool update(QLocalSocket *sender, const QJsonObject &payload);
    void disconnected(QLocalSocket *sender);

private:
    bool start();
    void stop();
    QObject m_target;
    PublishedColors m_published{&m_target};
    QPointer<QLocalSocket> m_owner;
    QString m_connection;
    quint64 m_generation = 0;
};

} // namespace KosPlatform
