import QtQuick
import "AppMenuIdentity.mjs" as MenuIdentity
import "BarLayout.mjs" as BarLayout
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
    // A change reported while a menu opens is replayed once it is shown.
    property int _changedSerial: -1
    // Only the newest re-read may replace the open menu.
    property int _reloadSerial: 0
    property bool _changingAnchor: false
    // From opening a menu until it is dismissed, hovering a title switches
    // menus, also while the popup is hidden for the next one to load.
    property bool _browsing: false
    // Title whose menu is opening or shown: its index, -2 for the overflow.
    property int _targetIndex: -1
    // The compositor closes the popup on the title's press, before its click;
    // the press decides whether the click closes or opens.
    property int _lastClosedTarget: -1
    property double _lastClosedAt: 0
    property bool _pressCloses: false
    implicitHeight: 28
    implicitWidth: available && items.length > 0
        ? Math.min(maximumWidth, menuRow.implicitWidth) : 0
    width: implicitWidth
    visible: maximumWidth >= BarLayout.overflowWidth

    FontMetrics {
        id: labelMetrics
        font.family: AppearanceTokens.typography.displayChain
        font.pixelSize: AppearanceTokens.typography.px(13)
        font.weight: Font.DemiBold
    }

    function itemWidth(item) {
        return Math.max(32, labelMetrics.advanceWidth(item?.label || "") + 18)
    }

    function updateVisibleCount() {
        const widths = Array.from(items, item => itemWidth(item))
        const total = widths.reduce((sum, width) => sum + width, 0) + Math.max(0, widths.length - 1)
        // Only a row that overflows needs room for the overflow button.
        if (total <= maximumWidth) {
            visibleCount = widths.length
            return
        }
        const reserve = BarLayout.overflowWidth
        let used = 0
        let count = 0
        while (count < widths.length) {
            const next = widths[count] + (count > 0 ? 1 : 0)
            if (used + next + reserve > maximumWidth)
                break
            used += next
            count++
        }
        visibleCount = count
    }

    // ContextMenu has a synchronous page stack, so submenus need their children
    // loaded; a small depth limit keeps malformed menus bounded.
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

    // The press belongs to this title's open menu, or just closed it.
    function pressClosesMenu(target) {
        return (menuPopup.visible && _targetIndex === target)
            || (_lastClosedTarget === target && Date.now() - _lastClosedAt < 300)
    }

    function beginOpening(targetIndex) {
        _browsing = true
        _targetIndex = targetIndex
        if (menuPopup.visible) {
            _changingAnchor = true
            menuPopup.visible = false
            _changingAnchor = false
        }
        return ++_openingSerial
    }

    // An opening that ends without a menu ends menu mode, unless superseded.
    function endOpening(serial) {
        if (serial === _openingSerial) {
            _browsing = false
            _targetIndex = -1
        }
    }

    // Show the menu once its submenus are loaded; if one must still be fetched,
    // show it at once and update it later: an app can answer slowly for them,
    // or never for one it is rebuilding.
    function presentAndHydrate(rootId, anchor, items, serial) {
        const reload = ++_reloadSerial
        let shown = false
        hydrate(items, 0, function(result) {
            if (serial !== root._openingSerial || reload !== root._reloadSerial)
                return
            if (shown)
                menuPopup.replaceItems(result)
            else
                root.presentMenu(rootId, anchor, result, serial)
            shown = true
        }, serial)
        if (!shown) {
            shown = true
            presentMenu(rootId, anchor, items, serial)
        }
    }

    function openItem(index) {
        const previous = items
        const shown = previous[index]
        if (!shown || shown.enabled === false)
            return
        const serial = beginOpening(index)
        freshRoot(serial, function(fresh) {
            const freshIndex = MenuIdentity.resolve(previous, index, fresh)
            const item = freshIndex >= 0 ? fresh[freshIndex] : null
            const anchor = item && (freshIndex < root.visibleCount
                ? menuItems.itemAt(freshIndex) : overflowButton)
            if (!item || item.enabled === false || !anchor) {
                root.endOpening(serial)
                return
            }
            if (!item.hasChildren) {
                PlatformClient.request("appmenu.trigger", { service, path, id: item.id })
                root.endOpening(serial)
                return
            }
            popupRootId = item.id
            activeOpeningId = item.id
            // Layout owns AboutToShow; open only emits the lifecycle event.
            PlatformClient.request("appmenu.open", { service, path, id: item.id }, function(response) {
                if (serial !== root._openingSerial)
                    return
                if (!response?.ok) {
                    root.endOpening(serial)
                    return
                }
                AppMenuService.requestLayout(item.id, function(children) {
                    if (serial !== root._openingSerial)
                        return
                    root.presentAndHydrate(item.id, anchor, children, serial)
                }, 2)
            })
        })
    }

    function openOverflow(anchor) {
        const serial = beginOpening(-2)
        popupRootId = 0
        activeOpeningId = 0
        freshRoot(serial, function(fresh) {
            const remaining = fresh.slice(root.visibleCount)
            if (remaining.length === 0) {
                root.endOpening(serial)
                return
            }
            root.presentAndHydrate(0, anchor, remaining, serial)
        })
    }

    // Re-read the open menu after its owner reported a change, without
    // AboutToShow as in libdbusmenu-qt, keeping the submenu page in view.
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
                    textFormat: Text.PlainText
                }
                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: modelData.enabled !== false
                    onPressed: root._pressCloses = root.pressClosesMenu(index)
                    onClicked: {
                        if (!root._pressCloses)
                            root.openItem(index)
                        else if (menuPopup.visible)
                            menuPopup.hide()
                    }
                    onEntered: {
                        if ((menuPopup.visible || root._browsing) && root._targetIndex !== index)
                            root.openItem(index)
                    }
                }
            }
        }
        Item {
            id: overflowButton
            visible: root.overflowItems.length > 0
            width: visible ? BarLayout.overflowWidth - menuRow.spacing : 0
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
                onPressed: root._pressCloses = root.pressClosesMenu(-2)
                onClicked: {
                    if (!root._pressCloses)
                        root.openOverflow(overflowButton)
                    else if (menuPopup.visible)
                        menuPopup.hide()
                }
                onEntered: {
                    if ((menuPopup.visible || root._browsing) && root._targetIndex !== -2)
                        root.openOverflow(overflowButton)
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
        // Like libdbusmenu-qt, report every submenu's opened/closed.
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
            if (!root._changingAnchor) {
                root._lastClosedTarget = root._targetIndex
                root._lastClosedAt = Date.now()
                root._browsing = false
                root._targetIndex = -1
            }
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
