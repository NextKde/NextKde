import QtQuick
import "AppMenuIdentity.mjs" as MenuIdentity
import Quickshell
import qs.desktop
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.platform
import "../../../Kos/Ui"

// Native renderer for the active KDE AppMenu. The platform daemon translates
// the DBusMenu wire format to plain QML data; this keeps D-Bus parsing and
// trust boundaries out of the visual shell.
Item {
    id: root

    property int maximumWidth: 0
    readonly property string service: AppMenuService.dbusService
    readonly property string path: AppMenuService.dbusPath
    readonly property var items: AppMenuService.items
    property int popupRootId: 0
    property int visibleCount: 0
    property Item popupAnchorItem: null

    readonly property bool available: service.length > 0 && path.length > 0
    readonly property bool menuOpen: menuPopup.visible
    readonly property var shownItems: items.slice(0, visibleCount)
    readonly property var overflowItems: items.slice(visibleCount)
    property int activeOpeningId: 0
    property int _openingSerial: 0
    // A change reported while a menu is still being opened is remembered
    // against that opening and replayed once it is shown.
    property int _changedSerial: -1
    // Only the newest re-read may replace the open menu.
    property int _reloadSerial: 0
    property bool _changingAnchor: false
    implicitHeight: 28
    implicitWidth: available && items.length > 0
        ? Math.min(maximumWidth, menuRow.implicitWidth + (overflowItems.length > 0 ? 34 : 0)) : 0
    width: implicitWidth
    visible: true

    FontMetrics {
        id: labelMetrics
        font.family: AppearanceTokens.typography.displayChain
        font.pixelSize: 13
        font.weight: Font.DemiBold
    }

    function itemWidth(item) {
        return Math.max(32, labelMetrics.advanceWidth(item?.label || "") + 18)
    }

    function updateVisibleCount() {
        let used = 0
        let count = 0
        const reserve = items.length > 0 ? 34 : 0
        for (let i = 0; i < items.length; ++i) {
            const next = itemWidth(items[i]) + (count > 0 ? 1 : 0)
            if (used + next + reserve > maximumWidth)
                break
            used += next
            count++
        }
        // Avoid an orphaned overflow button: if all entries fit, show them all.
        if (count === items.length)
            visibleCount = count
        else
            visibleCount = Math.max(0, count)
    }

    // ContextMenu has a synchronous page stack. Hydrate children before it is
    // shown, with a small depth limit to keep malformed menus bounded.
    function hydrate(itemsToHydrate, depth, done, serial, prepare) {
        if (serial !== _openingSerial)
            return
        if (depth >= 4 || !itemsToHydrate || itemsToHydrate.length === 0) {
            done(itemsToHydrate || [])
            return
        }
        // Count before dispatch: disconnected requests and populated children
        // can complete synchronously, including from inside this loop.
        let pending = itemsToHydrate.filter(item => item?.hasChildren).length
        if (pending === 0) {
            for (const item of itemsToHydrate)
                item.children = []
            done(itemsToHydrate)
            return
        }
        const finish = function() {
            pending--
            if (pending === 0 && serial === root._openingSerial)
                done(itemsToHydrate)
        }
        for (let i = 0; i < itemsToHydrate.length; ++i) {
            const item = itemsToHydrate[i]
            if (!item?.hasChildren) {
                item.children = []
                continue
            }
            if (item.children && item.children.length > 0) {
                hydrate(item.children, depth + 1, function(result) {
                    item.children = result
                    finish()
                }, serial, prepare)
                continue
            }
            AppMenuService.requestLayout(item.id, function(children) {
                hydrate(children, depth + 1, function(result) {
                    item.children = result
                    finish()
                }, serial, prepare)
            }, 2, prepare)
        }
    }

    function presentMenu(rootId, anchorItem, result, serial) {
        const anchorChanging = menuPopup.visible && root.popupAnchorItem !== anchorItem
        const openNew = function() {
            if (serial !== root._openingSerial)
                return
            popupRootId = rootId
            popupAnchorItem = anchorItem
            menuPopup.anchorItem = anchorItem
            menuPopup.setItems(result)
            console.info("[GlobalMenu] popup items=" + result.length)
            menuPopup.show()
            Qt.callLater(function() { menuPopup.anchor.updateAnchor() })
            // The owner may have changed the menu between our read and the show.
            if (root._changedSerial === serial)
                Qt.callLater(root.reloadPopup)
        }
        if (anchorChanging) {
            root._changingAnchor = true
            menuPopup.visible = false
            root._changingAnchor = false
            Qt.callLater(openNew)
        } else {
            openNew()
        }
    }

    // Refresh the whole model, including labels and enabled state. A failed
    // refresh must never send a cached ID back to the application.
    function freshRoot(serial, callback) {
        AppMenuService.requestLayout(0, function(rootItems) {
            if (serial !== root._openingSerial)
                return
            const fresh = (rootItems || []).filter(item => item.visible !== false && !item.separator)
            AppMenuService.items = fresh
            root.updateVisibleCount()
            // Repeater delegates are recreated when the model changes.
            Qt.callLater(function() {
                if (serial === root._openingSerial)
                    callback(fresh)
            })
        }, 2)
    }

    function openItem(index) {
        const previous = items
        const shown = previous[index]
        if (!shown || shown.enabled === false)
            return
        if (menuPopup.visible)
            menuPopup.visible = false
        const serial = ++_openingSerial
        freshRoot(serial, function(fresh) {
            const freshIndex = MenuIdentity.resolve(previous, index, fresh)
            if (freshIndex < 0)
                return
            const item = fresh[freshIndex]
            if (item.enabled === false)
                return
            const anchor = freshIndex < root.visibleCount
                ? menuItems.itemAt(freshIndex) : overflowButton
            if (!anchor)
                return
            if (!item.hasChildren) {
                PlatformClient.request("appmenu.trigger", { service, path, id: item.id })
                return
            }
            popupRootId = item.id
            activeOpeningId = item.id
            // Layout owns AboutToShow; open only emits the lifecycle event.
            PlatformClient.request("appmenu.open", { service, path, id: item.id }, function(response) {
                if (serial !== root._openingSerial || !response?.ok)
                    return
                AppMenuService.requestLayout(item.id, function(children) {
                    if (serial !== root._openingSerial)
                        return
                    hydrate(children, 0, function(result) {
                        root.presentMenu(item.id, anchor, result, serial)
                    }, serial)
                }, 2)
            })
        })
    }

    function openOverflow(anchor) {
        if (menuPopup.visible)
            menuPopup.visible = false
        const serial = ++_openingSerial
        popupRootId = 0
        activeOpeningId = 0
        freshRoot(serial, function(fresh) {
            const remaining = fresh.slice(root.visibleCount)
            if (remaining.length === 0)
                return
            hydrate(remaining, 0, function(result) {
                root.presentMenu(0, anchor, result, serial)
            }, serial)
        })
    }

    // Re-read the open menu after its owner reported a change, the way
    // libdbusmenu-qt follows LayoutUpdated/ItemsPropertiesUpdated: no
    // AboutToShow (an owner that rebuilds on it would signal again), and the
    // user stays on the submenu page they are viewing.
    function reloadPopup() {
        if (!menuPopup.visible)
            return
        const serial = _openingSerial
        const reload = ++_reloadSerial
        const rootId = popupRootId
        AppMenuService.requestLayout(rootId, function(children) {
            if (serial !== root._openingSerial || reload !== root._reloadSerial)
                return
            const list = rootId === 0
                ? children.filter(item => item.visible !== false && !item.separator)
                    .slice(root.visibleCount)
                : children
            hydrate(list, 0, function(result) {
                if (reload === root._reloadSerial && menuPopup.visible)
                    menuPopup.replaceItems(result)
            }, serial, false)
        }, 2, false)
    }

    function appMenuChanged(payload) {
        if (!payload || payload.service !== service || payload.path !== path)
            return
        if (menuPopup.visible)
            reloadPopup()
        else
            _changedSerial = _openingSerial
    }

    onMaximumWidthChanged: updateVisibleCount()
    onServiceChanged: {
        _openingSerial++
        if (menuPopup.visible)
            menuPopup.hide()
    }
    onPathChanged: {
        _openingSerial++
        if (menuPopup.visible)
            menuPopup.hide()
    }
    onItemsChanged: updateVisibleCount()

    Connections {
        target: PlatformClient
        function onEventReceived(eventName, payload) {
            if (eventName === "appmenu.changed")
                root.appMenuChanged(payload)
        }
    }

    Row {
        id: menuRow
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1

        Repeater {
            id: menuItems
            model: root.shownItems
            delegate: Item {
                id: menuItem
                required property int index
                required property var modelData
                width: root.itemWidth(modelData)
                height: 28
                SelectionHighlight {
                    objectName: "global-menu-item-highlight"
                    anchors.fill: parent
                    cornerRadius: 8
                    enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass" && modelData.enabled !== false
                    hovered: pointer.containsMouse
                    selected: menuPopup.visible && root.popupRootId === modelData.id
                    pressed: pointer.pressed
                    dark: ThemeService.isDark
                    fillStrength: 0.85
                    z: -1
                }
                Rectangle {
                    anchors.fill: parent
                    radius: 8
                    visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                    color: (pointer.containsMouse || (menuPopup.visible && root.popupRootId === modelData.id))
                        ? Qt.rgba(ThemeService.barInk.r,
                            ThemeService.barInk.g, ThemeService.barInk.b, 0.16) : "transparent"
                    z: -1
                }
                Text {
                    anchors.centerIn: parent
                    text: modelData.label || ""
                    color: ThemeService.barInk
                    font: labelMetrics.font
                    renderType: Text.NativeRendering
                    elide: Text.ElideRight
                    width: parent.width - 14
                    horizontalAlignment: Text.AlignHCenter
                }
                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: modelData.enabled !== false
                    onClicked: {
                        if (menuPopup.visible && root.popupRootId === modelData.id) {
                            menuPopup.hide()
                        } else {
                            root.openItem(index)
                        }
                    }
                    onEntered: {
                        if (menuPopup.visible && root.popupRootId !== modelData.id) {
                            root.openItem(index)
                        }
                    }
                }
            }
        }
        Item {
            id: overflowButton
            visible: root.overflowItems.length > 0
            width: visible ? 33 : 0
            height: 28
            SelectionHighlight {
                objectName: "global-menu-overflow-highlight"
                anchors.fill: parent
                cornerRadius: 8
                enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                hovered: morePointer.containsMouse
                selected: menuPopup.visible && root.popupRootId === 0
                pressed: morePointer.pressed
                dark: ThemeService.isDark
                fillStrength: 0.85
                z: -1
            }
            Rectangle {
                anchors.fill: parent
                radius: 8
                visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                color: (morePointer.containsMouse || (menuPopup.visible && root.popupRootId === 0))
                    ? Qt.rgba(ThemeService.barInk.r,
                        ThemeService.barInk.g, ThemeService.barInk.b, 0.16) : "transparent"
                z: -1
            }
            BundledIcon { anchors.centerIn: parent; name: "bar.menuOverflow"; color: ThemeService.barInk; size: 16;}
            MouseArea {
                id: morePointer
                anchors.fill: parent
                hoverEnabled: true
                onClicked: {
                    if (menuPopup.visible && root.popupRootId === 0) {
                        menuPopup.hide()
                    } else {
                        root.openOverflow(overflowButton)
                    }
                }
                onEntered: {
                    if (menuPopup.visible && root.popupRootId !== 0) {
                        root.openOverflow(overflowButton)
                    }
                }
            }
        }
    }

    ContextMenu {
        id: menuPopup
        anchorItem: root.popupAnchorItem
        baseColor: ThemeService.backgroundColor
        foregroundColor: ThemeService.foregroundColor
        position: "bottom"
        centerBelowAnchor: false
        centerBelowOffset: root.popupAnchorItem
            ? root.popupAnchorItem.height
                + Math.max(0, (root.parent?.height ?? root.height) - root.height) / 2 + 4
            : root.height + 4
        customAnchorEdges: Edges.Top | Edges.Left
        customGravity: Edges.Bottom | Edges.Right
        customMarginsTop: 0
        macosPopupMotion: true
        globalDismissGraceMs: 250
        // An outside press anywhere on the output closes the app menu, the same
        // contract as every other ContextMenu. This used to be opted out with
        // `dismissOnGlobalPointerPress: false`, which meant the menu survived a
        // click on the desktop or a window. The grace period above covers the
        // race with the press that opened this menu.
        dismissOnGlobalPointerPress: true
        onAction: function(cmd, item) {
            console.info("[GlobalMenu] trigger id=" + item.id)
            PlatformClient.request("appmenu.trigger", { service: root.service, path: root.path, id: item.id }, function(response) {
                console.info("[GlobalMenu] trigger result=" + (response?.ok ? "ok" : (response?.error?.code || "failed")))
            })
        }
        // Nested pages are submenus too; like libdbusmenu-qt, report each
        // one's opened/closed, not only the top-level menu's.
        onSubmenuEntered: function(owner) {
            if (owner?.id === undefined)
                return
            PlatformClient.request("appmenu.open", {
                service: root.service, path: root.path, id: owner.id
            })
        }
        onSubmenuLeft: function(owner) {
            if (owner?.id !== undefined)
                PlatformClient.request("appmenu.close", {
                    service: root.service, path: root.path, id: owner.id
                })
        }
        onAboutToHide: {
            if (!root._changingAnchor)
                root._openingSerial++
            const owners = menuPopup.page.owners || []
            for (let i = owners.length - 1; i >= 0; --i) {
                if (owners[i]?.id !== undefined)
                    PlatformClient.request("appmenu.close", {
                        service: root.service, path: root.path, id: owners[i].id
                    })
            }
            PlatformClient.request("appmenu.close", {
                service: root.service, path: root.path, id: root.popupRootId, release: true
            })
            root.popupRootId = 0
            root.activeOpeningId = 0
        }
        onVisibleChanged: console.info("[GlobalMenu] popup visible=" + visible)
    }
}
