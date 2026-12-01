#pragma once

#include <QList>
#include <QString>
#include <QVariantMap>

#include <optional>

namespace KosPlatform::GtkMenuBridge {

// KDE's gmenu-dbusmenu-proxy republishes an X11 GTK window's GMenuModel as
// com.canonical.dbusmenu, but drops the `opened`/`closed` events. GTK's own
// menus (gtkmenutrackeritem.c) report a submenu opening by setting the item's
// `submenu-action` state to true, and to false on close; appmenu-gtk-module
// turns that into show/hide on the GtkMenu, which is when apps such as Unity
// Editor update their items. These helpers send that state for the proxy.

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

// The proxy encodes item ids as subscription * 1000000 + section * 1000 +
// index. Indices are 1-based; 0 is the section itself.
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

// The exported action group path and unprefixed name for a GTK action name;
// both empty when the prefix is unknown or its group is not exported.
struct ActionTarget {
    QString path;
    QString name;
};
ActionTarget actionTarget(const Address &address, const QString &action);

// Finds the X11 window the proxy published at `proxyPath` and returns the
// GTK addresses read from it; nullopt without an X server or a match.
std::optional<Address> findAddress(const QString &proxyPath);

// Asynchronously sets the `submenu-action` state of dbusmenu item `id` to
// `shown`, without waiting for the application: some (Unity Editor) answer
// only once per frame. Returns false when there is nothing to send.
bool setSubmenuShown(const Address &address, int id, bool shown);

// Unity Editor exports every menu item as a GTK check item whose state only
// tracks its own menu validation: all unchecked while the menu is hidden, all
// checked once it is shown (e.g. all three "Shader Hardware Tier" entries at
// once). The proxy shows each as a checkbox, so a checkmark would appear on
// every item. True for its window class, "Unity" or "Unity-<version>".
bool togglesAreMeaningless(const Address &address);

} // namespace KosPlatform::GtkMenuBridge
