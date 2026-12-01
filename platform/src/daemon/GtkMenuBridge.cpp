#include "GtkMenuBridge.h"
#include "PlatformDbus.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusVariant>
#include <QRegularExpression>

#include <xcb/xcb.h>

#include <cstdlib>
#include <cstring>
#include <memory>

namespace KosPlatform::GtkMenuBridge {
namespace {

struct FreeReply {
    void operator()(void *reply) const { std::free(reply); }
};
template <typename T>
using XcbReply = std::unique_ptr<T, FreeReply>;

struct Disconnect {
    void operator()(xcb_connection_t *connection) const { xcb_disconnect(connection); }
};

bool validService(const QString &service)
{
    return !service.isEmpty() && service.size() <= 255;
}

bool validPath(const QString &path)
{
    return path.startsWith(QLatin1Char('/')) && path.size() <= 1024;
}

// Only atoms that already exist: a missing one means no window carries it.
xcb_atom_t existingAtom(xcb_connection_t *connection, const char *name)
{
    const XcbReply<xcb_intern_atom_reply_t> reply(
        xcb_intern_atom_reply(connection,
                              xcb_intern_atom(connection, 1,
                                              static_cast<uint16_t>(std::strlen(name)), name),
                              nullptr));
    return reply ? reply->atom : static_cast<xcb_atom_t>(XCB_ATOM_NONE);
}

QByteArray stringProperty(xcb_connection_t *connection, xcb_window_t window, xcb_atom_t atom)
{
    if (atom == XCB_ATOM_NONE)
        return {};
    const XcbReply<xcb_get_property_reply_t> reply(
        xcb_get_property_reply(connection,
                               xcb_get_property(connection, 0, window, atom,
                                                XCB_GET_PROPERTY_TYPE_ANY, 0, 1024),
                               nullptr));
    if (!reply || reply->format != 8)
        return {};
    QByteArray value(static_cast<const char *>(xcb_get_property_value(reply.get())),
                     xcb_get_property_value_length(reply.get()));
    while (value.endsWith('\0'))
        value.chop(1);
    return value;
}

QList<Section> sectionsFromStartReply(const QDBusMessage &reply)
{
    QList<Section> sections;
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return sections;
    const QDBusArgument argument = qvariant_cast<QDBusArgument>(reply.arguments().constFirst());
    if (argument.currentSignature() != QLatin1String("a(uuaa{sv})"))
        return sections;
    argument.beginArray();
    while (!argument.atEnd()) {
        Section section;
        argument.beginStructure();
        argument >> section.subscription >> section.section;
        argument.beginArray();
        while (!argument.atEnd()) {
            QVariantMap item;
            argument >> item;
            section.items.append(item);
        }
        argument.endArray();
        argument.endStructure();
        sections.append(section);
    }
    argument.endArray();
    return sections;
}

QDBusMessage menusCall(const Address &address, const QString &method, uint subscription)
{
    QDBusMessage call = QDBusMessage::createMethodCall(address.service, address.menuPath,
                                                       QStringLiteral("org.gtk.Menus"), method);
    call << QVariant::fromValue(QList<uint>{subscription});
    return call;
}

} // namespace

std::optional<Position> positionForId(int id)
{
    if (id <= 0)
        return std::nullopt;
    const Position position{static_cast<uint>(id / 1000000),
                            static_cast<uint>((id / 1000) % 1000), id % 1000};
    if (position.index == 0)
        return std::nullopt;
    return position;
}

QString submenuActionAt(const QList<Section> &sections, const Position &position)
{
    for (const Section &section : sections) {
        if (section.subscription != position.subscription || section.section != position.section)
            continue;
        if (position.index < 1 || position.index > section.items.size())
            return {};
        QVariant value = section.items.at(position.index - 1).value(QStringLiteral("submenu-action"));
        if (value.userType() == qMetaTypeId<QDBusVariant>())
            value = qvariant_cast<QDBusVariant>(value).variant();
        return value.typeId() == QMetaType::QString ? value.toString() : QString();
    }
    return {};
}

ActionTarget actionTarget(const Address &address, const QString &action)
{
    const auto target = [&action](QLatin1String prefix, const QString &path) -> ActionTarget {
        if (!action.startsWith(prefix) || action.size() == prefix.size() || !validPath(path))
            return {};
        return {path, action.mid(prefix.size())};
    };
    if (action.startsWith(QLatin1String("unity.")))
        return target(QLatin1String("unity."), address.unityPath);
    if (action.startsWith(QLatin1String("win.")))
        return target(QLatin1String("win."), address.windowPath);
    if (action.startsWith(QLatin1String("app.")))
        return target(QLatin1String("app."), address.applicationPath);
    return {};
}

std::optional<Address> findAddress(const QString &proxyPath)
{
    // The proxy only serves X11 windows, so its menus exist only while an X
    // server does; never connect without one.
    if (qEnvironmentVariableIsEmpty("DISPLAY") || !validPath(proxyPath))
        return std::nullopt;
    int screenNumber = 0;
    const std::unique_ptr<xcb_connection_t, Disconnect> connection(
        xcb_connect(nullptr, &screenNumber));
    xcb_connection_t *c = connection.get();
    if (!c || xcb_connection_has_error(c))
        return std::nullopt;
    xcb_screen_iterator_t screens = xcb_setup_roots_iterator(xcb_get_setup(c));
    for (int i = 0; i < screenNumber && screens.rem; ++i)
        xcb_screen_next(&screens);
    if (!screens.rem)
        return std::nullopt;

    const xcb_atom_t clientList = existingAtom(c, "_NET_CLIENT_LIST");
    const xcb_atom_t menuServiceAtom = existingAtom(c, "_KDE_NET_WM_APPMENU_SERVICE_NAME");
    const xcb_atom_t menuPathAtom = existingAtom(c, "_KDE_NET_WM_APPMENU_OBJECT_PATH");
    if (clientList == XCB_ATOM_NONE || menuServiceAtom == XCB_ATOM_NONE
        || menuPathAtom == XCB_ATOM_NONE)
        return std::nullopt;
    const XcbReply<xcb_get_property_reply_t> clients(
        xcb_get_property_reply(c,
                               xcb_get_property(c, 0, screens.data->root, clientList,
                                                XCB_ATOM_WINDOW, 0, 4096),
                               nullptr));
    if (!clients || clients->format != 32)
        return std::nullopt;

    const auto *windows = static_cast<const xcb_window_t *>(xcb_get_property_value(clients.get()));
    const int count = xcb_get_property_value_length(clients.get())
        / static_cast<int>(sizeof(xcb_window_t));
    const QByteArray wantedPath = proxyPath.toUtf8();
    for (int i = 0; i < count; ++i) {
        const xcb_window_t window = windows[i];
        if (stringProperty(c, window, menuPathAtom) != wantedPath
            || stringProperty(c, window, menuServiceAtom) != kProxyService)
            continue;
        const auto read = [c, window](const char *name) {
            return QString::fromUtf8(stringProperty(c, window, existingAtom(c, name)));
        };
        // WM_CLASS holds "instance\0class".
        const QList<QByteArray> wmClass =
            stringProperty(c, window, XCB_ATOM_WM_CLASS).split('\0');
        Address address{read("_GTK_UNIQUE_BUS_NAME"), read("_GTK_MENUBAR_OBJECT_PATH"),
                        read("_GTK_APPLICATION_OBJECT_PATH"), read("_UNITY_OBJECT_PATH"),
                        read("_GTK_WINDOW_OBJECT_PATH"),
                        QString::fromUtf8(wmClass.value(1))};
        // Like the proxy: the menu bar takes precedence over the app menu.
        if (address.menuPath.isEmpty())
            address.menuPath = read("_GTK_APP_MENU_OBJECT_PATH");
        if (!validService(address.service) || !validPath(address.menuPath))
            return std::nullopt;
        return address;
    }
    return std::nullopt;
}

bool togglesAreMeaningless(const Address &address)
{
    static const QRegularExpression unityEditor(QStringLiteral("^Unity(-\\d[\\w.]*)?$"));
    return unityEditor.match(address.windowClass).hasMatch();
}

bool setSubmenuShown(const Address &address, int id, bool shown)
{
    const std::optional<Position> position = positionForId(id);
    if (!position || !validService(address.service) || !validPath(address.menuPath))
        return false;
    // Read the item's section the way the proxy did, find its submenu-action,
    // then set that action's state on the application. Each watcher is its
    // own context and deletes itself.
    auto *startWatcher = new QDBusPendingCallWatcher(
        QDBusConnection::sessionBus().asyncCall(
            menusCall(address, QStringLiteral("Start"), position->subscription),
            Detail::kDbusCallTimeoutMs));
    QObject::connect(startWatcher, &QDBusPendingCallWatcher::finished, startWatcher,
                     [address, position = *position, shown, startWatcher] {
        startWatcher->deleteLater();
        const QDBusMessage reply = startWatcher->reply();
        if (reply.type() == QDBusMessage::ReplyMessage) {
            // Release our own subscription; the proxy holds its own.
            QDBusConnection::sessionBus().send(
                menusCall(address, QStringLiteral("End"), position.subscription));
        }
        const ActionTarget target =
            actionTarget(address, submenuActionAt(sectionsFromStartReply(reply), position));
        if (target.path.isEmpty())
            return;
        QDBusMessage setState = QDBusMessage::createMethodCall(
            address.service, target.path, QStringLiteral("org.gtk.Actions"),
            QStringLiteral("SetState"));
        setState << target.name << QVariant::fromValue(QDBusVariant(QVariant(shown)))
                 << QVariantMap();
        auto *stateWatcher = new QDBusPendingCallWatcher(
            QDBusConnection::sessionBus().asyncCall(setState, Detail::kDbusCallTimeoutMs));
        QObject::connect(stateWatcher, &QDBusPendingCallWatcher::finished, stateWatcher,
                         &QObject::deleteLater);
    });
    return true;
}

} // namespace KosPlatform::GtkMenuBridge
