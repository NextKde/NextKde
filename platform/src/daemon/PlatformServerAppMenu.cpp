#include "PlatformServer.h"
#include "PlatformDbus.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusVariant>
#include <QDateTime>
#include <QJsonArray>
#include <QStringList>
#include <QTimer>
#include <QVariant>

#include <memory>

namespace KosPlatform {
using namespace Detail;

namespace {

// "__" stands for an underscore and "_" marks the access key. Qt programs do not
// double the underscores of a file name, so only the first mark is taken out.
QString withoutAccessKey(const QString &label)
{
    if (!label.contains(QLatin1Char('_')))
        return label;
    QString text;
    text.reserve(label.size());
    bool marked = false;
    for (qsizetype i = 0; i < label.size(); ++i) {
        if (label.at(i) == QLatin1Char('_') && i + 1 < label.size()) {
            if (label.at(i + 1) == QLatin1Char('_')) {
                ++i;
            } else if (!marked) {
                marked = true;
                continue;
            }
        }
        text += label.at(i);
    }
    return text;
}

QJsonObject menuItemFromArgument(const QDBusArgument &argument)
{
    qint32 id = 0;
    QVariantMap properties;
    argument.beginStructure();
    argument >> id >> properties;
    const QVariant type = unwrapDbusValue(properties.value(QStringLiteral("type")));
    const QVariant label = unwrapDbusValue(properties.value(QStringLiteral("label")));
    const QVariant visible = unwrapDbusValue(properties.value(QStringLiteral("visible")));
    const QVariant enabled = unwrapDbusValue(properties.value(QStringLiteral("enabled")));
    const QVariant childrenDisplay = unwrapDbusValue(properties.value(QStringLiteral("children-display")));
    const QVariant toggleType = unwrapDbusValue(properties.value(QStringLiteral("toggle-type")));
    const QVariant toggleState = unwrapDbusValue(properties.value(QStringLiteral("toggle-state")));
    QJsonArray children;
    argument.beginArray();
    while (!argument.atEnd()) {
        // DBusMenuLayoutItem encodes children as `av`: each child structure is
        // wrapped in a D-Bus variant. Reading it as a structure directly
        // corrupts QDBusArgument's iterator and aborts the daemon.
        QVariant child;
        argument >> child;
        const QDBusArgument childArgument = qvariant_cast<QDBusArgument>(unwrapDbusValue(child));
        children.append(menuItemFromArgument(childArgument));
    }
    argument.endArray();
    argument.endStructure();
    const bool hasChildren = !children.isEmpty()
        || childrenDisplay.toString() == QStringLiteral("submenu");
    const bool checkable = toggleType.isValid() && !toggleType.toString().isEmpty();
    const bool checked = toggleState.isValid() && toggleState.toInt() == 1;
    return QJsonObject{{QStringLiteral("id"), id},
                       {QStringLiteral("label"), withoutAccessKey(label.toString())},
                       {QStringLiteral("icon"), QString()},
                       {QStringLiteral("separator"), type.toString() == QStringLiteral("separator")},
                       {QStringLiteral("visible"), !visible.isValid() || visible.toBool()},
                       {QStringLiteral("enabled"), !enabled.isValid() || enabled.toBool()},
                       {QStringLiteral("hasChildren"), hasChildren},
                       {QStringLiteral("checkable"), checkable},
                       {QStringLiteral("checked"), checked},
                       {QStringLiteral("children"), children}};
}

bool validAppMenuAddress(const QString &service, const QString &path)
{
    return !service.isEmpty() && service.size() <= 255
        && !path.isEmpty() && path.startsWith(QLatin1Char('/')) && path.size() <= 1024;
}

void clearToggles(QJsonObject &item)
{
    item.insert(QStringLiteral("checkable"), false);
    item.insert(QStringLiteral("checked"), false);
    QJsonArray children = item.value(QStringLiteral("children")).toArray();
    for (qsizetype i = 0; i < children.size(); ++i) {
        QJsonObject child = children.at(i).toObject();
        clearToggles(child);
        children.replace(i, child);
    }
    item.insert(QStringLiteral("children"), children);
}

const QStringList kDbusMenuChangeSignals{QStringLiteral("ItemsPropertiesUpdated"),
                                         QStringLiteral("LayoutUpdated")};

} // namespace

// Owners report changes to an open menu only through these signals, as
// libdbusmenu-qt's importer expects; the Shell re-reads the menu on them.
void PlatformServer::watchAppMenu(QLocalSocket *socket, const QString &service, const QString &path)
{
    if (m_appMenuWatcher == socket && m_appMenuWatchService == service
        && m_appMenuWatchPath == path)
        return;
    unwatchAppMenu();
    // A slot taking only QDBusMessage accepts any argument signature.
    QDBusConnection bus = QDBusConnection::sessionBus();
    for (const QString &name : kDbusMenuChangeSignals)
        bus.connect(service, path, QStringLiteral("com.canonical.dbusmenu"), name, this,
                    SLOT(appMenuChanged(QDBusMessage)));
    m_appMenuWatcher = socket;
    m_appMenuWatchService = service;
    m_appMenuWatchPath = path;
}

void PlatformServer::unwatchAppMenu()
{
    if (!m_appMenuWatchService.isEmpty()) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        for (const QString &name : kDbusMenuChangeSignals)
            bus.disconnect(m_appMenuWatchService, m_appMenuWatchPath,
                           QStringLiteral("com.canonical.dbusmenu"), name,
                           this, SLOT(appMenuChanged(QDBusMessage)));
    }
    m_appMenuWatcher = nullptr;
    m_appMenuWatchService.clear();
    m_appMenuWatchPath.clear();
    m_appMenuGtk.reset();
    m_appMenuGtkOpen.clear();
}

// A GTK app may replace an open submenu (Unity Editor does on first show).
// Like GTK's own menus, report the replacement open again.
void PlatformServer::reopenRebuiltGtkMenus(const QDBusMessage &change)
{
    if (!m_appMenuGtk || m_appMenuGtkOpen.isEmpty())
        return;
    QList<int> rebuilt;
    if (change.member() == QLatin1String("LayoutUpdated")) {
        rebuilt = m_appMenuGtkOpen.keys();
    } else if (change.member() == QLatin1String("ItemsPropertiesUpdated")
               && !change.arguments().isEmpty()) {
        const QDBusArgument updated = qvariant_cast<QDBusArgument>(change.arguments().constFirst());
        if (updated.currentSignature() == QLatin1String("a(ia{sv})")) {
            updated.beginArray();
            while (!updated.atEnd()) {
                int id = 0;
                QVariantMap properties;
                updated.beginStructure();
                updated >> id >> properties;
                updated.endStructure();
                if (m_appMenuGtkOpen.contains(id))
                    rebuilt.append(id);
            }
            updated.endArray();
        }
    }
    for (const int id : std::as_const(rebuilt)) {
        // Bounded, for an application that rebuilds on every show.
        int &reports = m_appMenuGtkOpen[id];
        if (reports >= 3)
            continue;
        ++reports;
        GtkMenuBridge::setSubmenuShown(*m_appMenuGtk, id, true);
    }
}

void PlatformServer::appMenuChanged(const QDBusMessage &message)
{
    reopenRebuiltGtkMenus(message);
    // Coalesce a burst of signals into one re-read.
    if (m_appMenuChangePending || !m_appMenuWatcher)
        return;
    m_appMenuChangePending = true;
    QTimer::singleShot(40, this, [this] {
        m_appMenuChangePending = false;
        if (!m_appMenuWatcher)
            return;
        sendEvent(m_appMenuWatcher.data(),
                  QJsonObject{{QStringLiteral("event"), QStringLiteral("appmenu.changed")},
                              {QStringLiteral("payload"),
                               QJsonObject{{QStringLiteral("service"), m_appMenuWatchService},
                                           {QStringLiteral("path"), m_appMenuWatchPath}}}});
    });
}

bool PlatformServer::handleAppMenu(QLocalSocket *socket, const QJsonObject &request)
{
    const QString op = operation(request);
    if (!op.startsWith(QStringLiteral("appmenu.")))
        return false;

    if (op == QStringLiteral("appmenu.active")) {
        QDBusInterface bridge(QStringLiteral("org.kde.KWin"),
                              QStringLiteral("/KOSContextMenuInput"),
                              QStringLiteral("org.kos.KWin.ContextMenuInput"));
        bridge.setTimeout(kDbusCallTimeoutMs);
        if (!bridge.isValid()) {
            respond(socket, request, false, {}, QStringLiteral("appmenu-bridge-unavailable"),
                    QStringLiteral("全局菜单桥接尚未加载"), true);
            return true;
        }
        // Async: a wedged KWin bridge must not stall every other socket
        // client; the pending call is still bounded by the interface timeout.
        const QDBusPendingCall pending = bridge.asyncCall(
            QStringLiteral("activeApplicationMenu"));
        auto *watcher = new QDBusPendingCallWatcher(pending, this);
        connect(watcher, &QDBusPendingCallWatcher::finished, this,
                [this, guardedSocket = QPointer<QLocalSocket>(socket),
                 request, watcher] {
            const QDBusMessage reply = watcher->reply();
            watcher->deleteLater();
            if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().isEmpty()) {
                respond(guardedSocket.data(), request, false, {}, QStringLiteral("appmenu-bridge-failed"),
                        QStringLiteral("无法读取活动窗口菜单"), true);
                return;
            }
            const QVariantMap address = variantMapFromDbusValue(reply.arguments().first());
            respond(guardedSocket.data(), request, true,
                    QJsonObject{{QStringLiteral("available"),
                                 address.value(QStringLiteral("available")).toBool()},
                                {QStringLiteral("service"),
                                 address.value(QStringLiteral("service")).toString()},
                                {QStringLiteral("path"),
                                 address.value(QStringLiteral("path")).toString()}});
        });
        return true;
    }

    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    const QString service = payload.value(QStringLiteral("service")).toString();
    const QString path = payload.value(QStringLiteral("path")).toString();
    if (!validAppMenuAddress(service, path)) {
        respond(socket, request, false, {}, QStringLiteral("invalid-appmenu-address"),
                QStringLiteral("应用菜单地址无效"), false);
        return true;
    }

    QDBusInterface menu(service, path, QStringLiteral("com.canonical.dbusmenu"));
    // Third-party apps own this dbusmenu service and can hang; bound every
    // call on it.
    menu.setTimeout(kDbusCallTimeoutMs);
    if (!menu.isValid()) {
        respond(socket, request, false, {}, QStringLiteral("appmenu-unavailable"),
                QStringLiteral("应用未提供全局菜单"), true);
        return true;
    }
    const int id = payload.value(QStringLiteral("id")).toInt();
    if (op == QStringLiteral("appmenu.layout")) {
        // The root needs one additional level so top-level labels such as
        // File and Edit are identified as submenus rather than actions.
        const int depth = qBound(1, payload.value(QStringLiteral("depth")).toInt(1), 5);
        const QStringList properties{
            QStringLiteral("label"), QStringLiteral("visible"),
            QStringLiteral("enabled"), QStringLiteral("type"),
            QStringLiteral("children-display"), QStringLiteral("toggle-type"),
            QStringLiteral("toggle-state"), QStringLiteral("icon-name")};
        // A hung third-party app must not stall the daemon's event loop, so
        // both calls stay async; the interface timeout still bounds them.
        const QPointer<QLocalSocket> guardedSocket(socket);
        const auto fetchLayout = [this, guardedSocket, request,
                                  service, path, id, depth, properties] {
            // KDE's GTK proxy never answers a GetLayout that subscribed a group
            // the app had just replaced (Menu::start drops an empty reply). Ask
            // once more after 300 ms; the first successful answer wins.
            struct Attempts {
                int pending = 0;
                bool answered = false;
            };
            const auto attempts = std::make_shared<Attempts>();
            const auto attempt = [this, guardedSocket, request, service, path, id, depth,
                                  properties, attempts] {
                QDBusMessage call = QDBusMessage::createMethodCall(
                    service, path, QStringLiteral("com.canonical.dbusmenu"),
                    QStringLiteral("GetLayout"));
                call << id << depth << properties;
                const QDBusPendingCall pending =
                    QDBusConnection::sessionBus().asyncCall(call, kDbusCallTimeoutMs);
                ++attempts->pending;
                auto *watcher = new QDBusPendingCallWatcher(pending, this);
                connect(watcher, &QDBusPendingCallWatcher::finished, this,
                        [this, guardedSocket, request, watcher, service, path, attempts] {
                    const QDBusMessage reply = watcher->reply();
                    watcher->deleteLater();
                    --attempts->pending;
                    if (attempts->answered)
                        return;
                    if (reply.type() == QDBusMessage::ErrorMessage || reply.arguments().size() < 2) {
                        if (attempts->pending > 0)
                            return;
                        attempts->answered = true;
                        respond(guardedSocket.data(), request, false, {},
                                QStringLiteral("appmenu-layout-failed"),
                                QStringLiteral("无法读取应用菜单"), true);
                        return;
                    }
                    attempts->answered = true;
                    const QDBusArgument node = qvariant_cast<QDBusArgument>(reply.arguments().at(1));
                    QJsonObject parent = menuItemFromArgument(node);
                    if (m_appMenuGtk && m_appMenuWatchPath == path
                        && GtkMenuBridge::togglesAreMeaningless(*m_appMenuGtk))
                        clearToggles(parent);
                    const QJsonArray items = parent.value(QStringLiteral("children")).toArray();
                    respond(guardedSocket.data(), request, true,
                            QJsonObject{{QStringLiteral("parent"), parent},
                                        {QStringLiteral("items"), items}});
                });
            };
            attempt();
            if (service == QLatin1String(GtkMenuBridge::kProxyService)) {
                QTimer::singleShot(300, this, [attempts, attempt] {
                    if (!attempts->answered && attempts->pending > 0)
                        attempt();
                });
            }
        };
        // Electron/Chromium build a submenu only once AboutToShow(id) has been
        // sent; GetLayout alone can answer an empty children array. Layout
        // owns preparation for all callers; open only sends the opened event.
        // The root (id 0) needs no preparation, nor do re-reads after a change
        // signal (`prepare: false`), as in libdbusmenu-qt: an owner that rebuilds
        // on AboutToShow would signal again.
        if (id == 0 || !payload.value(QStringLiteral("prepare")).toBool(true)) {
            fetchLayout();
            return true;
        }
        QDBusMessage aboutToShow = QDBusMessage::createMethodCall(
            service, path, QStringLiteral("com.canonical.dbusmenu"),
            QStringLiteral("AboutToShow"));
        aboutToShow << id;
        const QDBusPendingCall pending =
            QDBusConnection::sessionBus().asyncCall(aboutToShow, kDbusCallTimeoutMs);
        auto *watcher = new QDBusPendingCallWatcher(pending, this);
        connect(watcher, &QDBusPendingCallWatcher::finished, this,
                [fetchLayout, watcher] {
            watcher->deleteLater();
            fetchLayout();
        });
        return true;
    }
    if (op == QStringLiteral("appmenu.open") || op == QStringLiteral("appmenu.close")
        || op == QStringLiteral("appmenu.trigger")) {
        // Watch before `opened` goes out so no change in response is missed.
        if (op == QStringLiteral("appmenu.open"))
            watchAppMenu(socket, service, path);
        else if (op == QStringLiteral("appmenu.close")
                 && payload.value(QStringLiteral("release")).toBool()
                 && m_appMenuWatcher == socket)
            unwatchAppMenu();
        // KDE's GTK proxy drops `opened`/`closed`: report submenus to the GTK
        // app as GTK's own menus do. Not awaited; Unity answers once per frame.
        if (op != QStringLiteral("appmenu.trigger")
            && service == QLatin1String(GtkMenuBridge::kProxyService)) {
            if (const auto gtk = GtkMenuBridge::findAddress(path)) {
                const bool shown = op == QStringLiteral("appmenu.open");
                if (m_appMenuWatcher == socket && m_appMenuWatchPath == path) {
                    m_appMenuGtk = *gtk;
                    if (shown)
                        m_appMenuGtkOpen.insert(id, 0);
                    else
                        m_appMenuGtkOpen.remove(id);
                }
                GtkMenuBridge::setSubmenuShown(*gtk, id, shown);
            }
        }
        const QString event = op == QStringLiteral("appmenu.open") ? QStringLiteral("opened")
            : op == QStringLiteral("appmenu.close") ? QStringLiteral("closed")
            : QStringLiteral("clicked");
        const quint32 timestamp = static_cast<quint32>(QDateTime::currentMSecsSinceEpoch());

        // com.canonical.dbusmenu Event signature is (isvu): the data argument
        // MUST be typed as a D-Bus variant. Sending a bare QVariantMap produces
        // (isa{sv}u), which Qt's QDBusMenuAdaptor rejects as an unknown method.
        const QDBusVariant dbusData(QVariantMap{{QStringLiteral("timestamp"), timestamp}});
        const QDBusPendingCall pending = menu.asyncCall(QStringLiteral("Event"), id, event,
            QVariant::fromValue(dbusData), timestamp);
        auto *watcher = new QDBusPendingCallWatcher(pending, this);
        connect(watcher, &QDBusPendingCallWatcher::finished, this,
                [this, guardedSocket = QPointer<QLocalSocket>(socket), request, watcher] {
            const QDBusMessage reply = watcher->reply();
            watcher->deleteLater();
            if (reply.type() == QDBusMessage::ErrorMessage) {
                respond(guardedSocket.data(), request, false, {}, QStringLiteral("appmenu-event-failed"),
                        QStringLiteral("应用菜单操作失败"), true);
                return;
            }
            respond(guardedSocket.data(), request, true);
        });
        return true;
    }
    respond(socket, request, false, {}, QStringLiteral("unknown-appmenu-operation"),
            QStringLiteral("未知的应用菜单操作"), false);
    return true;
}

} // namespace KosPlatform
