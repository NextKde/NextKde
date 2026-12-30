import QtQuick
import QtQuick.Window
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Wayland
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.platform
import "../../../Kos/Ui"
import "../common/PanelPlacement.mjs" as PanelPlacement

// Multi-window thumbnail preview popup with macOS-style window cards.
// Uses a Dock-typed LayerShell surface instead of an xdg_popup so hovering a
// Dock icon while KWin's native Show Desktop is active shows the preview
// without breaking showingDesktop.
PanelWindow {
    id: preview

    property Item anchorItem: null
    property string appId: ""
    property string windowId: ""
    // Group label for the strip: the owning application's display name. The
    // strip never carries a single window's title -- every card labels its own
    // window, which is what macOS shows in app expose.
    property string appName: ""
    property var windows: []
    property real revealProgress: 0.0
    property bool closing: false
    readonly property bool isWindowPreview: true
    property bool entrancePending: false

    readonly property string dockEdge: anchorItem && anchorItem.dockEdge
        ? anchorItem.dockEdge : "bottom"
    readonly property bool verticalEdge: dockEdge === "left" || dockEdge === "right"
    readonly property var targetScreen: (anchorItem && anchorItem.targetScreen)
        ? anchorItem.targetScreen : ScreenLifecycle.activeScreen
    readonly property int edgeMargin: 6
    readonly property int anchorGap: 6
    property real panelOffset: 72
    property real panelCenter: 0

    function _updatePlacement() {
        const s = preview.targetScreen
        const screenX = s ? Number(s.x || 0) : 0
        const screenY = s ? Number(s.y || 0) : 0
        const screenW = s ? Number(s.width || 1920) : 1920
        const screenH = s ? Number(s.height || 1080) : 1080
        const item = preview.anchorItem
        const hostWin = item ? item.Window.window : null
        const hostRoot = hostWin ? hostWin.contentItem : null
        const originX = item && Number.isFinite(item.surfaceOriginX)
            ? Number(item.surfaceOriginX) : screenX
        const originY = item && Number.isFinite(item.surfaceOriginY)
            ? Number(item.surfaceOriginY) : screenY
        const pos = item && hostRoot ? item.mapToItem(hostRoot, 0, 0) : Qt.point(0, 0)
        const screenName = s ? String(s.name || "") : ""
        const rawDockRect = screenName && WorkspaceLayoutService.outputName === screenName
            ? WorkspaceLayoutService.dockRect : null
        const dockRect = rawDockRect && rawDockRect.width > 0 && rawDockRect.height > 0
            ? { x: rawDockRect.x, y: rawDockRect.y,
                width: rawDockRect.width, height: rawDockRect.height }
            : null
        const placed = PanelPlacement.panelPlacement({
            edge: preview.dockEdge,
            screenX: screenX,
            screenY: screenY,
            screenWidth: screenW,
            screenHeight: screenH,
            hostOrigin: { x: originX, y: originY },
            hasAnchor: !!item && !!hostRoot,
            anchorX: pos.x,
            anchorY: pos.y,
            anchorWidth: item ? item.width : 0,
            anchorHeight: item ? item.height : 0,
            dockRect: dockRect,
            gap: preview.anchorGap,
        })
        preview.panelOffset = Math.max(0, Math.round(placed.offset))
        preview.panelCenter = placed.center
    }

    // Exposed to the owning DockIcon so it can bridge pointer movement across
    // the gap between two separate Wayland popup surfaces.
    // HoverHandler on background tracks pointer presence across ALL child controls without occlusion.
    property bool pointerInside: backgroundHover.hovered || previewRootMouse.containsMouse

    signal activateRequested()

    readonly property var effectiveWindows: {
        WindowService.revision
        // 快照数组只当"打开时刻的身份键"用：DockIcon 的一次性赋值不随
        // 窗口生死更新，直接返回旧数组 = close_all 关掉全部窗口后预览条
        // 残留死记录、"清空自动收起"永不可达（审计 🟡）。每次按 windowId
        // 现查重建——全关后 length 归 0 → dismissDockPopupImmediately。
        if (preview.windows && preview.windows.length > 0) {
            const out = []
            for (let i = 0; i < preview.windows.length; i++) {
                const win = WindowService.windowById(
                    preview.windows[i].windowId)
                if (win)
                    out.push(win)
            }
            return out
        }
        if (preview.appId)
            return WindowService.windowsForApp(preview.appId)
        if (preview.windowId) {
            const win = WindowService.windowById(preview.windowId)
            return win ? [win] : []
        }
        return []
    }

    readonly property int windowCount: effectiveWindows.length
    // macOS heads the strip with the application, never with one window's
    // title; with several windows the count is the only aggregate the strip
    // itself can state.
    readonly property string toolbarLabel: {
        const label = appName.trim().length > 0 ? appName.trim() : I18n.tr("Window")
        return windowCount > 1
            ? I18n.tr("%1 · %2 windows").arg(label).arg(windowCount) : label
    }
    readonly property real cardWidth: 174
    readonly property real cardHeight: 124 + AppearanceTokens.typography.extra(11)
    readonly property real rowPadding: 7
    readonly property real rowSpacing: 6

    readonly property real calculatedWidth: rowPadding * 2
        + (windowCount > 0
           ? windowCount * cardWidth + (windowCount - 1) * rowSpacing
           : 0)

    readonly property real maxAllowedWidth: {
        const screenW = anchorItem?.targetScreen?.width ?? Quickshell.screens[0]?.width ?? 1920
        return Math.max(300, screenW * 0.88)
    }

    screen: preview.targetScreen
    visible: false
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "dock"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: preview.closing ? emptyInputRegion : null
    Region { id: emptyInputRegion }

    implicitWidth: Math.min(maxAllowedWidth, Math.max(cardWidth + rowPadding * 2, calculatedWidth))
    // The secondary action has its own toolbar row above the thumbnails.
    implicitHeight: cardHeight + 42 + AppearanceTokens.typography.extra(12)
    color: "transparent"

    anchors: ({
        top: preview.verticalEdge,
        bottom: preview.dockEdge === "bottom",
        left: preview.dockEdge === "left" || !preview.verticalEdge,
        right: preview.dockEdge === "right"
    })
    margins {
        top: preview.verticalEdge
            ? PanelPlacement.clampedCenterOffset({
                center: preview.panelCenter,
                size: preview.implicitHeight,
                screenSize: preview.targetScreen ? preview.targetScreen.height : 1080,
                edgeMargin: preview.edgeMargin })
            : 0
        bottom: preview.dockEdge === "bottom" ? preview.panelOffset : 0
        left: preview.dockEdge === "left"
            ? preview.panelOffset
            : (!preview.verticalEdge
                ? PanelPlacement.clampedCenterOffset({
                    center: preview.panelCenter,
                    size: preview.implicitWidth,
                    screenSize: preview.targetScreen ? preview.targetScreen.width : 1920,
                    edgeMargin: preview.edgeMargin })
                : 0)
        right: preview.dockEdge === "right" ? preview.panelOffset : 0
    }

    onAnchorItemChanged: if (visible) _updatePlacement()
    onDockEdgeChanged: if (visible) _updatePlacement()
    onTargetScreenChanged: if (visible) _updatePlacement()
    onImplicitWidthChanged: if (visible) _updatePlacement()
    onImplicitHeightChanged: if (visible) _updatePlacement()

    Connections {
        target: ScreenLifecycle
        function onOutputAvailableChanged() {
            if (!ScreenLifecycle.outputAvailable && preview.visible)
                preview.dismissDockPopupImmediately()
        }
    }

    function requestAllThumbnails() {
        const list = preview.effectiveWindows
        for (let i = 0; i < list.length; i++) {
            // 已有图的不再重拍：effectiveWindows 现在每次 revision 重建
            //（新数组身份），本函数会被频繁触发——重拍守卫把它变 no-op。
            // 「已有图」以 Image 没判死为准（读盘失败的图会被清章重拍）
            if (list[i]?.windowId
                    && WindowService.thumbnailNeedsRefresh(list[i].windowId))
                WindowService.requestThumbnail(list[i].windowId)
        }
    }

    onVisibleChanged: {
        if (visible)
            requestAllThumbnails()
        else
            preview.windows = []
    }

    onEffectiveWindowsChanged: {
        if (visible) {
            if (effectiveWindows.length === 0)
                dismissDockPopupImmediately()
            else
                requestAllThumbnails()
        }
    }

    function setDockPopupVisible(shouldOpen) {
        if (shouldOpen) {
            if (!ScreenLifecycle.outputAvailable || !preview.targetScreen)
                return
            preview._updatePlacement()
            // Returning from the preview to its Dock icon should not restart
            // the glass surface from zero. Keep the current reveal state and
            // recover it with a tiny hand-off animation instead.
            if (preview.visible && !preview.closing)
                return
            if (preview.visible && preview.closing) {
                previewExit.stop()
                closing = false
                previewHandoff.restart()
                return
            }
            previewExit.stop()
            previewHandoff.stop()
            closing = false
            preview.visible = true
            revealProgress = 0.0
            preview.entrancePending = true
            return
        }
        if (!preview.visible || closing)
            return
        preview.entrancePending = false
        previewEntrance.stop()
        previewHandoff.stop()
        closing = true
        previewExit.restart()
    }

    function dismissDockPopupImmediately() {
        preview.entrancePending = false
        previewEntrance.stop()
        previewHandoff.stop()
        previewExit.stop()
        closing = false
        revealProgress = 0.0
        preview.visible = false
    }

    FrameAnimation {
        running: preview.entrancePending && preview.visible && !preview.closing
        onTriggered: {
            preview.entrancePending = false
            if (preview.visible && !preview.closing)
                previewEntrance.restart()
        }
    }

    NumberAnimation {
        id: previewEntrance
        target: preview
        property: "revealProgress"
        to: 1.0
        duration: DockAnimation.windowPreviewEntranceDuration
        easing.type: DockAnimation.elementEnterEasing
    }

    NumberAnimation {
        id: previewHandoff
        target: preview
        property: "revealProgress"
        to: 1.0
        duration: DockAnimation.windowPreviewHandoffDuration
        easing.type: DockAnimation.elementEnterEasing
    }

    SequentialAnimation {
        id: previewExit
        NumberAnimation {
            target: preview
            property: "revealProgress"
            to: 0.0
            duration: DockAnimation.windowPreviewExitDuration
            easing.type: DockAnimation.elementExitEasing
        }
        ScriptAction {
            script: {
                preview.closing = false
                preview.visible = false
            }
        }
    }

    LiquidGlassPanel {
        id: background
        anchors.fill: parent
        opacity: preview.revealProgress
        // A compact macOS-like retreat: the preview fades and contracts back
        // toward the Dock instead of vanishing as a hard cut.
        scale: DockAnimation.windowPreviewExitScale
            + (1.0 - DockAnimation.windowPreviewExitScale)
                * preview.revealProgress
        transformOrigin: preview.dockEdge === "left" ? Item.Left
            : (preview.dockEdge === "right" ? Item.Right : Item.Bottom)
        transform: Translate {
            x: preview.dockEdge === "left" ? -(1.0 - preview.revealProgress) * 7
                : (preview.dockEdge === "right" ? (1.0 - preview.revealProgress) * 7 : 0)
            y: preview.verticalEdge ? 0 : (1.0 - preview.revealProgress) * 7
        }
        radius: 14
        cornerExponent: AppearanceTokens.shape.cornerExponent
        scrimEnabled: AppearanceTokens.surface.usesBackdrop
        // Same tint recipe as the launcher surface: the shared adaptive
        // scrim at its "transparent" preset, no custom base fill, material
        // or depth overrides on top of the common liquid glass.
        scrimLevel: "transparent"
        scrimOpacity: 1

        HoverHandler {
            id: backgroundHover
        }

        MouseArea {
            id: previewRootMouse
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
        }

        Column {
            anchors.fill: parent
            anchors.margins: preview.rowPadding
            spacing: 2

            Item {
                id: previewToolbar
                width: parent.width
                height: 26 + AppearanceTokens.typography.extra(12)

                Text {
                    id: previewTitle
                    anchors.left: parent.left
                    anchors.right: plusBg.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: preview.toolbarLabel
                    color: ThemeService.foregroundColor
                    elide: Text.ElideRight
                    font {
                        pixelSize: AppearanceTokens.typography.px(12)
                        weight: Font.DemiBold
                    }
                    textFormat: Text.PlainText
                }

                Rectangle {
                    id: plusBg
                    width: 34
                    height: 26
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    radius: 8
                    color: AppearanceTokens.surface.selectionHighlightStyle === "glass" ? "transparent"
                        : (plusMouse.containsMouse
                            ? Qt.rgba(ThemeService.accentColor.r, ThemeService.accentColor.g, ThemeService.accentColor.b, 0.35)
                            : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.07)))
                    border.width: AppearanceTokens.surface.selectionHighlightStyle === "glass" ? 0 : 1
                    border.color: plusMouse.containsMouse
                        ? Qt.rgba(ThemeService.accentColor.r, ThemeService.accentColor.g, ThemeService.accentColor.b, 0.65)
                        : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.16))

                    SelectionHighlight {
                        objectName: "dock-preview-plus-highlight"
                        anchors.fill: parent
                        cornerRadius: plusBg.radius
                        enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                        hovered: plusMouse.containsMouse
                        pressed: plusMouse.pressed
                        dark: ThemeService.isDark
                        fillStrength: 0.80
                        z: -1
                    }

                    Behavior on color {
                        ColorAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve }
                    }
                    Behavior on border.color {
                        ColorAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve }
                    }

                    BundledIcon {
                        anchors.centerIn: parent
                        name: "dock.preview.newWindow"
                        color: ThemeService.foregroundColor
                        size: 21
                    }

                    MouseArea {
                        id: plusMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const targetAppId = preview.appId
                                || (preview.effectiveWindows.length > 0
                                    ? (preview.effectiveWindows[0].identity?.desktopId
                                       || preview.effectiveWindows[0].desktopId
                                       || preview.effectiveWindows[0].appId
                                       || preview.effectiveWindows[0].identity?.rawAppId
                                       || preview.effectiveWindows[0].rawAppId)
                                    : "")
                            console.log("[DockPreview] new window clicked targetAppId=" + targetAppId)
                            if (targetAppId)
                                DockModelService.launchNewWindow(targetAppId)
                            DockModelService.setDockPopupVisible(preview, false)
                        }
                    }
                }
            }

            Flickable {
                id: cardsFlickable
                width: parent.width
                height: preview.cardHeight
                contentWidth: cardsRow.implicitWidth
                contentHeight: height
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Row {
                    id: cardsRow
                    spacing: preview.rowSpacing
                    height: parent.height

                Repeater {
                    model: preview.visible ? preview.effectiveWindows : []
                    delegate: Item {
                        id: cardDelegate
                        required property var modelData
                        required property int index

                        width: preview.cardWidth
                        height: preview.cardHeight

                        readonly property string winId: modelData.windowId ?? ""
                        readonly property string winTitle: modelData.title ?? ""
                        readonly property bool isWinActivated: !!(modelData.toplevel?.activated)
                        readonly property string thumbUrl: {
                            WindowService.thumbnailRevision
                            return winId ? WindowService.thumbnailUrl(winId) : ""
                        }

                        Rectangle {
                            id: cardBg
                            anchors.fill: parent
                            radius: 8
                            // Let the popup's glass show through; the card no
                            // longer adds a separate dark rectangle behind a
                            // window preview. Keep the active window visibly
                            // distinct when the pointer is elsewhere.
                            color: AppearanceTokens.surface.selectionHighlightStyle === "glass" ? "transparent"
                                : (cardMouse.containsMouse
                                    ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06))
                                    : (isWinActivated
                                        ? Qt.rgba(ThemeService.accentColor.r,
                                            ThemeService.accentColor.g,
                                            ThemeService.accentColor.b, 0.16)
                                        : "transparent"))
                            border.width: 0

                            SelectionHighlight {
                                objectName: "dock-preview-card-highlight"
                                anchors.fill: parent
                                cornerRadius: cardBg.radius
                                enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                                hovered: cardMouse.containsMouse
                                selected: isWinActivated
                                pressed: cardMouse.pressed
                                dark: ThemeService.isDark
                                fillStrength: 0.80
                                z: -1
                            }

                            Behavior on color {
                                ColorAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve }
                            }

                            // Thumbnail display container
                            Item {
                                id: thumbnailBox
                                anchors.top: parent.top
                                anchors.bottom: titleText.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.topMargin: 6
                                anchors.leftMargin: 6
                                anchors.rightMargin: 6
                                // Keep a compact, deliberate gap above the
                                // title instead of reserving a fixed-height
                                // thumbnail area that makes short previews
                                // appear detached from their label.
                                anchors.bottomMargin: 5

                                Image {
                                    id: thumbMetrics
                                    anchors.fill: parent
                                    source: cardDelegate.thumbUrl
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                    // Decode once at display resolution; the
                                    // 2x factor keeps the downscaled texture
                                    // sharp on high-density outputs without
                                    // paying full-window-size decode cost.
                                    sourceSize.width: Math.max(1,
                                        Math.round(thumbnailBox.width * 2))
                                    sourceSize.height: Math.max(1,
                                        Math.round(thumbnailBox.height * 2))
                                    opacity: 0
                                    // 失效自愈（同 StageCard）：URL 指向的
                                    // PNG 被新一轮拍摄替换删除后 Image 不会
                                    // 重读盘——上报给 WindowService 清账并
                                    // 补拍，否则预览永远停在"正在获取预览…"
                                    onStatusChanged: if (status === Image.Error)
                                        WindowService.thumbnailLoadFailed(
                                            cardDelegate.winId,
                                            String(thumbMetrics.source))
                                }

                                Rectangle {
                                    id: thumbCrop
                                    width: Math.round(thumbMetrics.paintedWidth)
                                    height: Math.round(thumbMetrics.paintedHeight)
                                    anchors.centerIn: parent
                                    radius: 4
                                    color: "transparent"
                                    visible: thumbMetrics.status === Image.Ready
                                    layer.enabled: true
                                    layer.effect: OpacityMask {
                                        maskSource: Rectangle {
                                            width: thumbCrop.width
                                            height: thumbCrop.height
                                            radius: thumbCrop.radius
                                            color: "black"
                                            visible: false
                                        }
                                    }

                                    Image {
                                        anchors.fill: parent
                                        source: cardDelegate.thumbUrl
                                        fillMode: Image.Stretch
                                        asynchronous: true
                                        sourceSize.width: Math.max(1,
                                            Math.round(thumbnailBox.width * 2))
                                        sourceSize.height: Math.max(1,
                                            Math.round(thumbnailBox.height * 2))
                                    }
                                }

                                Column {
                                    anchors.centerIn: parent
                                    spacing: 4
                                    visible: !thumbCrop.visible

                                    AppIcon {
                                        width: 32
                                        height: 32
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        source: modelData.iconSource ?? modelData.identity?.iconSource ?? ""
                                    }

                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: cardDelegate.thumbUrl
                                            ? I18n.tr("Refreshing…") : I18n.tr("Loading preview…")
                                        color: ThemeService.foregroundColor
                                        style: Text.Raised
                                        styleColor: Qt.rgba(0, 0, 0, 0.40)
                                        opacity: 0.72
                                        font {
                                            pixelSize: AppearanceTokens.typography.px(10)
                                            weight: Font.Normal
                                        }
                                    }
                                }
                            }

                            // Per-window title at the bottom of the card. macOS
                            // labels every window in app expose with its own
                            // title; a strip-wide label cannot stand in for it,
                            // because the windows of one application each carry
                            // a different one.
                            Text {
                                id: titleText
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 7
                                text: cardDelegate.winTitle || preview.appName
                                    || I18n.tr("Window")
                                color: ThemeService.foregroundColor
                                style: Text.Raised
                                styleColor: Qt.rgba(0, 0, 0, 0.45)
                                font {
                                    pixelSize: AppearanceTokens.typography.px(11)
                                    weight: Font.DemiBold
                                }
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignHCenter
                                textFormat: Text.PlainText
                            }

                            // Close button '×'
                            Rectangle {
                                id: closeBtn
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.margins: 5
                                width: 20
                                height: 20
                                radius: 10
                                color: closeMouse.containsMouse
                                    ? Qt.rgba(0.92, 0.25, 0.25, 0.90)
                                    : (ThemeService.isDark ? Qt.rgba(0, 0, 0, 0.55) : Qt.rgba(0, 0, 0, 0.35))
                                opacity: cardMouse.containsMouse || closeMouse.containsMouse ? 1.0 : 0.0
                                visible: opacity > 0.01
                                z: 5

                                Behavior on opacity {
                                    NumberAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve }
                                }
                                Behavior on color {
                                    ColorAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve }
                                }

                                BundledIcon {
                                    anchors.centerIn: parent
                                    name: "dock.preview.closeWindow"
                                    color: "white"
                                    size: 10
                                }

                                MouseArea {
                                    id: closeMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        mouse.accepted = true
                                        WindowService.closeWindow(cardDelegate.winId)
                                        if (preview.effectiveWindows.length <= 1)
                                            DockModelService.setDockPopupVisible(preview, false)
                                    }
                                }
                            }

                            // Card click to activate window
                            MouseArea {
                                id: cardMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    WindowService.activateWindow(cardDelegate.winId)
                                    DockModelService.setDockPopupVisible(preview, false)
                                }
                            }
                        }
                    }
                }

            }
        }
    }

        }

    // Do not activate the compositor blur during the one-frame pre-roll after
    // the popup becomes visible. The glass should follow the actual preview
    // reveal, otherwise a fast hover can produce a brief blur flash.
    BackgroundEffect.blurRegion: preview.visible && preview.revealProgress > 0.01
        ? background.blurRegion : null

    function cancelClosing() {
        if (!preview.visible || !preview.closing)
            return
        previewExit.stop()
        preview.closing = false
        previewHandoff.restart()
    }
}
