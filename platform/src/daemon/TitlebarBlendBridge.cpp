#include "TitlebarBlendBridge.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QJsonDocument>
#include <QJsonParseError>

namespace KosPlatform {

namespace {
constexpr auto Service = "org.kos.TitlebarBlend";
constexpr auto Path = "/org/kos/TitlebarBlend";
constexpr auto Interface = "org.kos.TitlebarBlend";
}

TitlebarBlendBridge::TitlebarBlendBridge(QObject *parent)
    : QObject(parent)
{
    m_snapshot = QJsonObject{{QStringLiteral("available"), false}};
    auto bus = QDBusConnection::sessionBus();
    // The compositor plugin owns this name; before it starts (or when the
    // effect is disabled) the connection simply never fires.
    bus.connect(QString::fromLatin1(Service), QString::fromLatin1(Path),
        QString::fromLatin1(Interface), QStringLiteral("paletteChanged"), this,
        SLOT(onPaletteChanged(QString)));
}

void TitlebarBlendBridge::refresh()
{
    if (m_pending)
        return;
    m_pending = true;
    auto message = QDBusMessage::createMethodCall(QString::fromLatin1(Service),
        QString::fromLatin1(Path), QString::fromLatin1(Interface),
        QStringLiteral("snapshot"));
    auto *watcher = new QDBusPendingCallWatcher(
        QDBusConnection::sessionBus().asyncCall(message, 1000), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this,
        [this](QDBusPendingCallWatcher *finished) {
            finished->deleteLater();
            m_pending = false;
            const QDBusPendingReply<QString> reply = *finished;
            if (reply.isError())
                return;
            accept(reply.value());
        });
}

void TitlebarBlendBridge::onPaletteChanged(const QString &snapshot)
{
    accept(snapshot);
}

void TitlebarBlendBridge::accept(const QString &raw)
{
    QJsonParseError error;
    const auto document = QJsonDocument::fromJson(raw.toUtf8(), &error);
    if (error.error != QJsonParseError::NoError || !document.isObject())
        return;
    if (raw == m_raw)
        return;
    m_raw = raw;
    m_snapshot = document.object();
    emit snapshotChanged(m_snapshot);
}

} // namespace KosPlatform
