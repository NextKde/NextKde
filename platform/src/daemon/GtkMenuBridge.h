#pragma once

#include <QList>
#include <QString>
#include <QVariantMap>

#include <optional>

namespace KosPlatform::GtkMenuBridge {

// KDE's gmenu-dbusmenu-proxy republishes X11 GTK menus as dbusmenu but drops
// `opened`/`closed`. GTK's own menus report a submenu opening through the
// item's `submenu-action` state, which is when apps like Unity Editor update
// their items; these helpers send that state for the proxy's menus.

inline constexpr auto kProxyService = "org.kde.plasma.gmenu_dbusmenu_proxy";

// The X11 window properties the proxy itself reads.
struct Address {
    QString service;         // _GTK_UNIQUE_BUS_NAME
    QString menuPath;        // _GTK_MENUBAR_OBJECT_PATH, else _GTK_APP_MENU_OBJECT_PATH
    QString applicationPath; // _GTK_APPLICATION_OBJECT_PATH: "app." actions
    QString unityPath;       // _UNITY_OBJECT_PATH: "unity." actions
    QString windowPath;      // _GTK_WINDOW_OBJECT_PATH: "win." actions
    QString windowClass;     // WM_CLASS class name
};

// The proxy's item ids: subscription * 1000000 + section * 1000 + 1-based index.
struct Position {
    uint subscription = 0;
    uint section = 0;
    int index = 0;
};
std::optional<Position> positionForId(int id);

// One (subscription, section) entry of an org.gtk.Menus.Start reply.
struct Section {
    uint subscription = 0;
    uint section = 0;
    QList<QVariantMap> items;
};
QString submenuActionAt(const QList<Section> &sections, const Position &position);

// Group path and unprefixed name of a GTK action; empty for an unknown or
// unexported group.
struct ActionTarget {
    QString path;
    QString name;
};
ActionTarget actionTarget(const Address &address, const QString &action);

// Reads the X11 window the proxy published `proxyPath` for.
std::optional<Address> findAddress(const QString &proxyPath);

// Sets the `submenu-action` state of item `id` without waiting for the app.
// Returns false when there is nothing to send.
bool setSubmenuShown(const Address &address, int id, bool shown);

// Unity Editor ("Unity", "Unity-<version>") exports every item as a check
// item whose state only tracks menu validation, not a real toggle.
bool togglesAreMeaningless(const Address &address);

} // namespace KosPlatform::GtkMenuBridge
