import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Wayland
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../Kos/Ui"
import "ContextMenuKeys.mjs" as MenuKeys

// Shared self-drawn context menu. Submenus deliberately reuse this one popup
// as a page stack: clicks and keys navigate, while hover is visual only.
PopupWindow {
    id: root

    property Item anchorItem: null
    property string position: "bottom"
    property bool placeBelow: false
    // Global AppMenu uses the same macOS motion as Control Center and anchors
    // the popup to the clicked item's horizontal centre.
    property bool macosPopupMotion: true
    // Opt in to a fixed leading column for menus with sparse action icons.
    property bool reserveIconSpace: false
    // Opt-in source-capsule morph, matching Control Center's Wi-Fi list.
    property bool capsuleReveal: false
    property real capsuleSourceWidth: 0
    property bool centerBelowAnchor: false
    property real centerBelowOffset: 0
    property var customAnchorEdges: null
    property var customGravity: null
    property var customMarginsTop: null
    // Full margin override ({top, bottom, left, right}) for anchors that
    // open in a direction the `position` shorthand cannot express, e.g.
    // tray popups attached to a side dock.
    property var customMargins: null
    property color baseColor: ThemeService.backgroundColor
    property color foregroundColor: ThemeService.foregroundColor
    property bool adaptiveForeground: true
    property color ambientPrimary: WallpaperColorSource.primary
    property color ambientSecondary: WallpaperColorSource.secondary
    property real ambientStrength: 0.25 * AppearanceTokens.glass.ambientMultiplier
    // Context menus need more separation from a busy desktop than the Dock.
    // Compositor blur is declared below; these QML layers make it read as a
    // denser, slightly darker frosted surface on every shared context menu.
    property real surfaceOpacity: 1.0
    property real tonalOpacity: 1.0
    property string material: "thick"
    property real materialDepth: 2.0
    property string scrimLevel: "readable"
    property real scrimOpacity: 1.0
    // Optional per-menu compositor blur; default to maximum strength for menus.
    property bool blurOverrideEnabled: true
    property real blurStrength: 1.0
    property real menuRadius: AppearanceTokens.surface.pick(AppearanceTokens.shape.large, 16)
    readonly property color effectiveForegroundColor: {
        if (!root.adaptiveForeground)
            return root.foregroundColor
        return (AppearanceTokens.surface.paintInQml || ThemeService.isDark)
            ? glass.foregroundColor : ThemeService.foregroundColor
    }
    // Some anchors receive their opening press through the compositor's
    // global-pointer bridge slightly after this popup is mapped.
    property int globalDismissGraceMs: 0
    // Set by popup types whose compositor surface is not reported as a KWin
    // popup window. Their own controls still close the menu after an action.
    property bool dismissOnGlobalPointerPress: true

    signal action(string cmd, var item)
    // A child page was entered or left; `owner` is the item it belongs to.
    signal submenuEntered(var owner)
    signal submenuLeft(var owner)

    property var rootItems: []
    // One atomic navigation snapshot. Keeping items and parents in separate
    // properties caused two consecutive PopupWindow relayouts per click:
    // first the back row appeared over the old page, then the page changed.
    property var page: ({ items: [], parents: [], owners: [] })
    readonly property bool atRoot: root.page.parents.length === 0
    readonly property var displayedPage: pageMotion.displayedPage || root.page

    // Row of `page` chosen with the arrow keys, or last pointed at; -1 for
    // none. The pointer takes over as soon as it moves.
    property int currentIndex: -1
    property bool keyboardLeads: true
    property var _pointer: null
    // A new page starts without a chosen row; keyboard navigation then sets one.
    onPageChanged: root.currentIndex = -1
    // An animated back() selects the owner before its delegates exist. Recheck
    // after the page swap, always using the latest selection after layout.
    onCurrentIndexChanged: if (keyboardLeads && currentIndex >= 0) Qt.callLater(view.revealCurrent)
    onDisplayedPageChanged: if (keyboardLeads && currentIndex >= 0) Qt.callLater(view.revealCurrent)

    function selectRow(index) {
        root.keyboardLeads = true
        root.currentIndex = index
    }
    function pointAt(index, sceneX, sceneY) {
        // Window placement can produce synthetic positions while opening.
        // Establish a baseline then, without discarding later real movements.
        const last = root._pointer
        if (last && Math.abs(last.x - sceneX) < 1 && Math.abs(last.y - sceneY) < 1)
            return
        root._pointer = ({ x: sceneX, y: sceneY })
        if (!last || (root.macosPopupMotion && popupMotion.progress < 1))
            return
        root.keyboardLeads = false
        root.currentIndex = index
    }
    function activate(item, children) {
        if (children.length > 0) {
            root.enter(children, item)
        } else {
            root.action(item.cmd || "", item)
            root.hide()
        }
    }
    // Up/Down/Home/End choose a row, Enter or Space uses it, Right opens its
    // submenu and Left returns from one. Escape closes, as in every panel.
    function handleKey(key) {
        const items = root.page.items || []
        const item = items[root.currentIndex]
        switch (key) {
        case Qt.Key_Escape:
            root.hide()
            return true
        case Qt.Key_Down:
        case Qt.Key_Up:
            root.selectRow(MenuKeys.step(items, root.currentIndex, key === Qt.Key_Down ? 1 : -1))
            return true
        case Qt.Key_Home:
        case Qt.Key_End:
            root.selectRow(MenuKeys.step(items, -1, key === Qt.Key_Home ? 1 : -1))
            return true
        case Qt.Key_Right:
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space: {
            if (!MenuKeys.selectable(item))
                return true
            const children = root.childrenFor(item)
            if (children.length > 0) {
                root.activate(item, children)
                root.selectRow(MenuKeys.step(root.page.items, -1, 1))
            } else if (key !== Qt.Key_Right) {
                root.activate(item, children)
            }
            return true
        }
        case Qt.Key_Left: {
            if (root.atRoot)
                return true
            const owners = root.page.owners || []
            const owner = owners[owners.length - 1]
            root.back()
            root.selectRow((root.page.items || []).indexOf(owner))
            return true
        }
        }
        return false
    }

    PageMotion {
        id: pageMotion
        page: root.page
        exitDuration: 20
        enterDuration: 30
        enabled: root.visible && (!root.macosPopupMotion || popupMotion.requestedOpen)
    }

    function setItems(items, immediate) {
        root.rootItems = items || []
        root.page = ({ items: root.rootItems, parents: [], owners: [] })
        // A DBusMenu owner may release its entries immediately. Do not retain
        // that page through the ordinary navigation crossfade.
        if (immediate === true) pageMotion.reset(root.page)
    }
    function clear() { root.setItems([]) }
    function addItem(icon, label, cmd, enabled) {
        root.rootItems = root.rootItems.concat([{
            icon: icon || "", label: label || "", cmd: cmd || "",
            enabled: enabled !== false
        }])
        root.page = ({ items: root.rootItems, parents: [], owners: [] })
    }

    // QML Repeaters can expose an array in a QJSValue wrapper. Normalize it
    // once so the chevron and click route always agree on whether children
    // exist and on the exact child list to show.
    function childrenFor(item) {
        const children = item ? item.children : null
        if (!children)
            return []
        if (Array.isArray(children))
            return children.slice()
        const count = Number(children.length)
        if (!Number.isFinite(count) || count <= 0)
            return []
        const result = []
        for (let i = 0; i < count; ++i)
            result.push(children[i])
        return result
    }
    function enter(children, owner) {
        root.page = ({
            items: children,
            parents: root.page.parents.concat([root.page.items]),
            owners: (root.page.owners || []).concat([owner || null])
        })
        if (owner)
            root.submenuEntered(owner)
    }
    function back() {
        const parents = root.page.parents
        if (parents.length === 0)
            return
        const owners = root.page.owners || []
        const left = owners.length > 0 ? owners[owners.length - 1] : null
        root.page = ({
            items: parents[parents.length - 1],
            parents: parents.slice(0, -1),
            owners: owners.slice(0, -1)
        })
        if (left)
            root.submenuLeft(left)
    }
    // AppMenu supplies stable ids. Tray wrappers are recreated on every
    // refresh, but the live QsMenuEntry survives reordering and insertions.
    function sameItem(a, b) {
        return !!a && !!b && (a.entry ? a.entry === b.entry
            : a.id !== undefined && a.id === b.id)
    }
    // Swap in a re-read of the open menu. Pages are kept by their owner;
    // a page whose owner is gone falls back to its nearest surviving parent.
    function replaceItems(items) {
        const owners = root.page.owners || []
        const chosen = root.page.items?.[root.currentIndex]
        let level = items || []
        const parents = []
        const resolved = []
        let i = 0
        for (; i < owners.length; ++i) {
            const owner = owners[i]
            const match = level.find(item => root.sameItem(owner, item))
            const children = root.childrenFor(match)
            if (!match || children.length === 0)
                break
            parents.push(level)
            resolved.push(match)
            level = children
        }
        root.rootItems = items || []
        root.page = ({ items: level, parents: parents, owners: resolved })
        pageMotion.reset(root.page)
        if (i === owners.length && chosen)
            root.currentIndex = level.findIndex(item => root.sameItem(chosen, item) && MenuKeys.selectable(item))
        for (let j = owners.length - 1; j >= i; --j) {
            if (owners[j])
                root.submenuLeft(owners[j])
        }
    }
    function show() {
        ContextMenuCoordinator.open(root)
        if (root.macosPopupMotion)
            popupMotion.open()
    }
    function hide() {
        if (root.macosPopupMotion && root.visible) {
            popupMotion.close()
            return
        }
        root.visible = false
    }
    function setDockPopupVisible(shouldOpen) {
        if (shouldOpen)
            root.show()
        else
            root.hide()
    }
    function dismissDockPopupImmediately() { root.visible = false }

    // Column.implicitHeight does not include these dynamically repeated rows
    // reliably in this PopupWindow, so derive the surface height from the same
    // menu data that drives the Repeater.
    readonly property real menuContentHeight: {
        const items = root.displayedPage.items || []
        let total = 0
        let visibleRows = 0
        function addRow(height) {
            if (visibleRows > 0)
                total += 2
            total += height
            visibleRows++
        }
        if (root.displayedPage.parents.length > 0)
            addRow(38)
        for (let i = 0; i < items.length; ++i) {
            const item = items[i]
            // Items may carry a live QsMenuEntry handle; read through it so
            // height follows in-place property updates (e.g. separators).
            const entry = item?.entry ?? null
            const isSeparator = entry ? entry.isSeparator : !!item?.separator
            const label = entry ? (entry.text || "") : (item?.label || "")
            if (isSeparator)
                addRow(1)
            else if (label.length > 0)
                addRow(38)
        }
        return total
    }

    // Vertical clamp. Without it a menu with many entries asked for a surface
    // taller than the output, and PopupAdjustment.Slide/Flip cannot move a
    // window that does not fit anywhere -- both ends simply ran off screen.
    // The list below scrolls instead, capped at a fraction of the output so a
    // long menu never has to reach the very bottom edge to start scrolling.
    // 0.8 is a deliberate breathing margin, not an accident: the menu tops out
    // at 80% of the screen height on every output.
    readonly property real menuHeightFraction: 0.8
    readonly property real menuMinHeight: 160
    // Per-caller override, e.g. a menu that must stay clear of another surface.
    // Zero means "use the screen fraction".
    property real menuMaxHeightOverride: 0
    // Declarative on purpose. An imperative measurement pass used to rewrite
    // this from the screen height, which silently won over the fraction and
    // made the cap depend on which value happened to be smaller.
    readonly property var menuScreen: root.screen
        || (root.anchorItem ? root.anchorItem.window?.screen : null)
    readonly property real menuMaxHeight: {
        if (root.menuMaxHeightOverride > 0)
            return root.menuMaxHeightOverride
        const screenHeight = root.menuScreen?.height || 0
        // The 1000 fallback only covers the frame before the popup is mapped to
        // an output; it is never the steady-state cap.
        return Math.max(root.menuMinHeight, Math.round(
            (screenHeight > 0 ? screenHeight : 1000)
                * root.menuHeightFraction))
    }
    readonly property real menuSurfaceHeight: Math.min(root.menuContentHeight,
        root.menuMaxHeight)

    property real menuMinWidth: 240
    readonly property int menuInset: 6
    readonly property real menuMaxWidth: {
        const screenWidth = root.menuScreen?.width || 1000
        const cap = Math.min(480, Math.round(screenWidth * 0.4))
        return Math.min(screenWidth, Math.max(root.menuMinWidth, cap))
    }

    // Use the same font and space budget for measurement and elision.
    FontMetrics {
        id: menuMetrics
        font {
            family: AppearanceTokens.typography.displayChain
            pixelSize: AppearanceTokens.typography.px(13)
            weight: Font.DemiBold
        }
        readonly property int iconSize: 18
        readonly property int iconGap: 9
        function labelPadding(icon, trailing) {
            return 24 + (icon ? iconSize + iconGap : 0) + (trailing ? 24 : 0)
        }
        function rowWidth(label, icon, trailing) {
            void font // Track font changes even when only advanceWidth() is used.
            return Math.ceil(advanceWidth(label)) + labelPadding(icon, trailing)
        }
    }

    readonly property real menuContentWidth: {
        const items = root.displayedPage.items || []
        let widest = root.displayedPage.parents.length > 0
            ? menuMetrics.rowWidth(I18n.tr("Back"), true, false) : 0
        for (const item of items) {
            const entry = item?.entry
            const label = entry ? entry.text : item?.label
            if (!label || (entry ? entry.isSeparator : item?.separator))
                continue
            const icon = root.reserveIconSpace || BundledIcons.has(item.icon || "")
                || String((entry ? entry.icon : item.iconSource) || "").length > 0
            const trailing = item.children?.length > 0
                || (entry ? entry.checkState !== Qt.Unchecked : !!item.checked)
            widest = Math.max(widest, menuMetrics.rowWidth(label, icon, trailing))
        }
        return widest + 2 * root.menuInset
    }

    implicitWidth: Math.min(root.menuMaxWidth, Math.max(root.menuMinWidth, root.menuContentWidth))
    implicitHeight: root.menuSurfaceHeight + 2 * root.menuInset
    color: "transparent"
    // Not tied to the opening motion: Quickshell reads this once, while it creates
    // the window.
    grabFocus: true
    mask: root.macosPopupMotion && !popupMotion.interactive ? emptyInputRegion : null
    Region { id: emptyInputRegion }

    PopupAnchorBinding { popupAnchor: root.anchor; sourceItem: root.anchorItem }

    anchor {
        rect.x: root.centerBelowAnchor && root.anchorItem
            ? root.anchorItem.width / 2 - root.implicitWidth / 2 : 0
        rect.y: (root.centerBelowAnchor || root.centerBelowOffset > 0) ? root.centerBelowOffset : 0
        rect.width: root.centerBelowAnchor ? root.implicitWidth : (root.anchorItem ? root.anchorItem.width : 0)
        rect.height: (root.centerBelowAnchor || root.centerBelowOffset > 0) ? 1 : (root.anchorItem ? root.anchorItem.height : 0)
        edges: root.customAnchorEdges !== null ? root.customAnchorEdges : (root.centerBelowAnchor ? (Edges.Top | Edges.Left)
            : root.position === "bottom"
            ? (root.placeBelow ? (Edges.Top | Edges.Left) : Edges.Top)
            : Edges.Right)
        gravity: root.customGravity !== null ? root.customGravity : (root.centerBelowAnchor ? (Edges.Bottom | Edges.Right)
            : root.position === "bottom"
            ? (root.placeBelow ? (Edges.Bottom | Edges.Right) : Edges.Top)
            : Edges.Right)
        adjustment: root.centerBelowAnchor ? PopupAdjustment.Slide
            : (PopupAdjustment.Flip | PopupAdjustment.Slide)
        margins.top: root.customMargins !== null ? (root.customMargins.top ?? 0)
            : (root.customMarginsTop !== null ? root.customMarginsTop : (root.centerBelowAnchor ? 0
            : (root.position === "bottom" ? -8 : 0)))
        margins.bottom: root.customMargins !== null ? (root.customMargins.bottom ?? 0) : 0
        margins.right: root.customMargins !== null ? (root.customMargins.right ?? 0)
            : (root.position === "right" ? -8 : 8)
        margins.left: root.customMargins !== null ? (root.customMargins.left ?? 0)
            : (root.position === "left" ? 8 : 0)
    }

    onVisibleChanged: {
        if (root.visible) {
            // Support the few callers that set visible directly as well as
            // the normal show()/setDockPopupVisible() entry points.
            if (!root.macosPopupMotion)
                ContextMenuCoordinator.open(root)
            root.page = ({ items: root.rootItems, parents: [], owners: [] })
            pageMotion.reset(root.page)
            root.keyboardLeads = true
            root._pointer = null
            keyInput.forceActiveFocus()
            root.aboutToShow()
            if (root.macosPopupMotion && !popupMotion.mapped)
                popupMotion.open()
        } else {
            if (root.macosPopupMotion)
                popupMotion.reset()
            ContextMenuCoordinator.release(root)
            root.aboutToHide()
        }
    }

    signal aboutToShow()
    signal aboutToHide()

    PopupMotion {
        id: popupMotion
        // Frequent menu actions need a quick response without losing velocity.
        springResponse: 0.08
        openDuration: 45
        closeDuration: 35
        openEasing: Easing.OutCubic
        closeEasing: Easing.OutCubic
        onClosed: {
            if (!popupMotion.requestedOpen)
                root.visible = false
        }
    }

    // Both forms publish this. A tonal menu wants the same backdrop frost a
    // glass one does, and gets it without a SurfaceShape -- so there is nothing
    // to exclude here.
    BackgroundEffect.blurRegion: root.visible && glass.opacity > 0 ? glass.blurRegion : null

    // The popup grab brings the keyboard here even from surfaces that never
    // take it themselves, such as the Dock.
    Item {
        id: keyInput
        focus: true
        Keys.enabled: root.visible && (!root.macosPopupMotion || popupMotion.requestedOpen)
        Keys.onPressed: event => event.accepted = root.handleKey(event.key)
    }

    // Keep backdrop capture and blur buffers at the final size. Only the SDF
    // outline changes during the reveal; older bridges retain their fallback.
    Item {
        id: captureFrame
        width: root.width
        height: root.height
    }

    Item {
        id: revealFrame
        readonly property bool morphing: root.capsuleReveal && root.macosPopupMotion
        // Keep the outline inside its fixed capture allocation. The spring
        // retains velocity on reversal; the fade has its own bounded progress.
        readonly property real progress: morphing
            ? Math.max(0, Math.min(1, popupMotion.geometryProgress)) : 1
        readonly property real sourceWidth: Math.min(root.width,
            Math.max(48, root.capsuleSourceWidth > 0 ? root.capsuleSourceWidth
                : (root.anchorItem ? root.anchorItem.width : 96)))
        readonly property real sourceHeight: Math.min(root.height, 59)
        // Keep the source inside this popup's allocation, at the edge nearest
        // its anchor. The final menu geometry and row layout remain fixed.
        width: sourceWidth + (root.width - sourceWidth) * progress
        height: sourceHeight + (root.height - sourceHeight) * progress
        x: (root.width - width) / 2
        y: root.position === "bottom" && !root.placeBelow
            ? root.height - height : 0
        clip: morphing
    }

    LiquidGlassPanel {
        id: glass
        parent: revealFrame
        anchors.fill: parent
        blurAnchor: revealFrame.morphing ? revealFrame : glass
        captureAnchor: revealFrame.morphing ? captureFrame : null
        // The growing capsule and partially scrolled rows need corner clipping.
        // A settled menu that fits draws text without the extra texture pass.
        maskContent: view.overflowing
            || (revealFrame.morphing && revealFrame.progress < 1)
        // During the reveal, reuse the final texture allocation instead of
        // resizing the FBO on every animation frame.
        // Explicit texture sizes are physical pixels; Qt only applies the window's
        // device pixel ratio automatically when textureSize is left empty.
        layer.textureSize: revealFrame.morphing
            ? Qt.size(Math.ceil(root.width * Screen.devicePixelRatio),
                Math.ceil(root.height * Screen.devicePixelRatio))
            : Qt.size(0, 0)
        radius: revealFrame.morphing
            ? root.menuRadius + (Math.min(revealFrame.sourceWidth, revealFrame.sourceHeight) / 2
                - root.menuRadius) * (1 - revealFrame.progress)
            : root.menuRadius
        cornerExponent: AppearanceTokens.shape.cornerExponent
        pointerEffects: AppearanceConfigService.pointerEffectsFor("contextMenu")
        baseColor: root.baseColor
        ambientPrimary: root.ambientPrimary
        ambientSecondary: root.ambientSecondary
        ambientStrength: root.ambientStrength
        material: root.material
        materialDepth: root.materialDepth
        surfaceOpacity: root.surfaceOpacity
        tonalOpacity: root.tonalOpacity
        // Menu text sits on this surface, so use the highest readability scrim.
        scrimEnabled: AppearanceTokens.surface.usesBackdrop
        scrimLevel: root.scrimLevel
        scrimOpacity: root.scrimOpacity
        blurOverrideEnabled: root.blurOverrideEnabled
        blurStrength: root.blurStrength
        materialOpacity: revealFrame.morphing ? popupMotion.progress * pageMotion.progress : 1
        scale: (!root.capsuleReveal && root.macosPopupMotion)
            ? AppearanceTokens.motion.popupStartScale
                + (1 - AppearanceTokens.motion.popupStartScale) * popupMotion.geometryProgress
            : 1
        transformOrigin: Item.Top
        opacity: (root.macosPopupMotion ? popupMotion.progress : 1) * pageMotion.progress
        enabled: (!root.macosPopupMotion || popupMotion.interactive) && pageMotion.interactive
        transform: Translate {
            y: (!root.capsuleReveal && root.macosPopupMotion)
                ? (1 - popupMotion.geometryProgress) * AppearanceTokens.motion.popupAnchorOffset
                : 0
        }

        Item {
            // Reveal a stable list through the growing capsule, just like the
            // Wi-Fi submenu; never squash or relayout the text while opening.
            x: -revealFrame.x
            y: -revealFrame.y
            width: root.width
            height: root.height

            // Viewport for the menu rows. It never grows past root.menuSurfaceHeight,
            // so the surface stays on the output; anything beyond that scrolls.
            // Non-interactive while the list fits, which keeps the pre-scroll
            // click-through behaviour for short menus untouched.
            Flickable {
                id: view
                x: root.menuInset
                y: root.menuInset
                width: Math.max(0, parent.width - 2 * root.menuInset)
                height: root.menuSurfaceHeight
                contentWidth: width
                // Same hand-computed source as the surface height above, for the
                // reason given on menuContentHeight: Column.implicitHeight is not
                // reliable for these dynamically repeated rows in a PopupWindow.
                // Mixing the two sources desynchronised viewport and content.
                contentHeight: root.menuContentHeight
                // The rows keep their own hover and click handling; this view only
                // adds wheel scrolling and a drag gesture it does not have to win.
                interactive: view.overflowing
                boundsBehavior: Flickable.StopAtBounds
                flickDeceleration: 2400
                maximumFlickVelocity: 2600
                clip: true

                readonly property bool overflowing: contentHeight > height + 1

                function revealCurrent() {
                    if (!root.keyboardLeads || root.currentIndex < 0 || root.displayedPage !== root.page)
                        return
                    list.forceLayout()
                    const row = menuRepeater.itemAt(root.currentIndex)
                    if (row)
                        contentY = Math.max(row.y + row.height - height, Math.min(contentY, row.y))
                }

                Column {
                    id: list
                    // Fills the viewport width; its implicitHeight is the whole
                    // menu, so the window still opens at the natural size when the
                    // list is short.
                    width: view.width
                    spacing: 2

                    MenuItemRow {
                        metrics: menuMetrics
                        width: parent.width
                        visible: root.displayedPage.parents.length > 0
                        icon: "menu.back"
                        reserveIconSpace: root.reserveIconSpace
                        label: I18n.tr("Back")
                        foregroundColor: root.effectiveForegroundColor
                        keyboardLeads: root.keyboardLeads
                        onPointerMoved: (x, y) => root.pointAt(-1, x, y)
                        onClicked: root.back()
                    }

                    Repeater {
                        id: menuRepeater
                        model: root.displayedPage.items
                        delegate: MenuItemRow {
                            metrics: menuMetrics
                            required property int index
                            required property var modelData
                            // Items may carry a live QsMenuEntry (DBusMenu tray
                            // menus). Binding through it keeps label/icon/check
                            // state current while the menu is open.
                            readonly property var entry: modelData.entry ?? null
                            readonly property var submenuItems: root.childrenFor(modelData)
                            width: parent.width
                            foregroundColor: root.effectiveForegroundColor
                            icon: modelData.icon || ""
                            reserveIconSpace: root.reserveIconSpace
                            iconSource: entry ? (entry.icon || "") : (modelData.iconSource || "")
                            label: entry ? (entry.text || "") : (modelData.label || "")
                            separator: entry ? entry.isSeparator : !!modelData.separator
                            hasSubmenu: submenuItems.length > 0
                            checkable: entry ? (entry.buttonType !== QsMenuButtonType.None)
                                : !!modelData.checkable
                            checked: entry ? (entry.checkState !== Qt.Unchecked)
                                : !!modelData.checked
                            itemEnabled: entry ? entry.enabled : modelData.enabled !== false
                            keyboardLeads: root.keyboardLeads
                            current: root.displayedPage === root.page && index === root.currentIndex
                            onPointerMoved: (x, y) => root.pointAt(index, x, y)
                            onClicked: root.activate(modelData, submenuItems)
                        }
                    }
                }
            }

            // A new page always starts at its first row; without this a menu opened
            // after a deep submenu page kept the previous page's scroll offset.
            Connections {
                target: root
                function onPageChanged() {
                    view.contentY = 0
                    view.returnToBounds()
                }
            }

            // Minimal scroll affordance, drawn over the glass at the trailing edge.
            // It never takes pointer input (no MouseArea, and the Flickable above
            // still receives the wheel), it only shows that rows continue.
            Rectangle {
                id: scrollIndicator
                readonly property real trackTop: 12
                readonly property real trackHeight: Math.max(0, view.height - 24)
                readonly property real thumbHeight: Math.max(24,
                    trackHeight * (view.height / Math.max(1, view.contentHeight)))
                x: view.x + view.width - 10
                y: view.y + trackTop + (trackHeight - thumbHeight)
                    * (view.contentY / Math.max(1, view.contentHeight - view.height))
                width: 4
                height: thumbHeight
                radius: 2
                visible: view.overflowing
                color: Qt.rgba(root.effectiveForegroundColor.r,
                    root.effectiveForegroundColor.g,
                    root.effectiveForegroundColor.b, 0.32)
            }
        }
    }
}
