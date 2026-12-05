import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.desktop.modules.dock
import qs.desktop.modules.common
import qs.desktop.modules.wallpaper
import qs.desktop.modules.applauncher
import qs.desktop.modules.platform

// One concrete top Bar surface. Its content is shared with the optional
// unified Dock host; this file owns layer-shell geometry and auto-hide.
PanelWindow {
    id: root

    property bool barEnabled: true

    // Exclude the panel surface from KWin's application-window effects.
    WlrLayershell.namespace: "dock"
    color: "transparent"
    exclusionMode: ExclusionMode.Normal
    // The Bar lives on Top, but the fullscreen launcher (a Top surface
    // covering the whole output) must render beneath the Bar. While that
    // launcher is open, the Bar promotes to Overlay; the launcher demotes
    // itself to Top in the same frame.
    WlrLayershell.layer: (AppLauncherService.open
        && AppLauncherConfigService.displayMode === "fullscreen")
        ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.keyboardFocus: ((barContentLoader.item?.statusArea?.collectionExpanded ?? false)
        || (barContentLoader.item?.statusArea?.statusDragActive ?? false))
        ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    implicitHeight: ConfigService.barHeight
    readonly property bool transparentMode:
        AppearanceConfigService.barLayoutMode === "transparent"
    // ── Auto-hide controller ──
    BarAutoHideController {
        id: hide
        mode: AppearanceConfigService.barVisibilityMode
        configReady: AppearanceConfigService.ready
        windowDataReady: WindowService.providerReady
        targetScreen: root.screen
        barHeight: root.implicitHeight
        edgeMargin: 15
        pointerInsideBar: contentHoverHandler.hovered
        popupOpen: (barContentLoader.item?.statusArea?.keepBarOpen ?? false)
            || (barContentLoader.item?.globalMenu?.menuOpen ?? false)
            || (barContentLoader.item?.systemMenu?.menuOpen ?? false)
            || (barContentLoader.item?.lyrics?.popupOpen ?? false)
        launcherOpen: AppLauncherService.open
    }

    readonly property int reservedWorkspaceHeight: (root.barEnabled
        && hide.workspaceReserved)
        ? Math.round(implicitHeight + margins.top) : 0
    exclusiveZone: root.reservedWorkspaceHeight
    visible: root.barEnabled

    anchors {
        top: true
        left: true
        right: true
    }
    margins {
        top: (AppearanceConfigService.barLayoutMode === "floating"
            && AppearanceConfigService.barVisibilityMode === "always") ? 6 : 0
        left: (AppearanceConfigService.barLayoutMode === "floating") ? 15 : 0
        right: (AppearanceConfigService.barLayoutMode === "floating") ? 15 : 0
    }

    function publishWorkspaceReservation() {
        if (root.screen)
            WorkspaceLayoutService.updateBar(root.screen,
                root.reservedWorkspaceHeight)
    }

    onScreenChanged: publishWorkspaceReservation()
    onReservedWorkspaceHeightChanged: publishWorkspaceReservation()
    Component.onCompleted: publishWorkspaceReservation()

    // One-shot offscreen sampler for the wallpaper's top 4% strip (left vs right
    // zones), so asymmetric wallpapers (bright left, dark right) get independent
    // black/white contrast on each side of the top Bar with zero steady-state cost.
    Canvas {
        id: wallpaperStripSampler
        x: 0
        y: 0
        z: -10
        width: 64
        height: 2
        opacity: 0.004
        enabled: false
        renderTarget: Canvas.Image
        property string loadedSource: ""
        readonly property string targetSource: {
            if (WallpaperService.mode !== "image") return ""
            const raw = String(WallpaperService.wallpaperUrl || WallpaperColorSource.wallpaperUrl || "")
            if (!raw) return ""
            return raw.startsWith("/") ? ("file://" + raw) : raw
        }
        function sampleSource(src) {
            if (!src) {
                if (loadedSource) {
                    unloadImage(loadedSource)
                    loadedSource = ""
                }
                ThemeService.wallpaperTopLeftLuminance = -1
                ThemeService.wallpaperTopRightLuminance = -1
                return
            }
            if (src === loadedSource) return
            if (loadedSource)
                unloadImage(loadedSource)
            loadedSource = src
            if (isImageLoaded(src))
                requestPaint()
            else
                loadImage(src)
        }
        onTargetSourceChanged: sampleSource(targetSource)
        Component.onCompleted: sampleSource(targetSource)
        onImageLoaded: requestPaint()
        onPaint: {
            if (!loadedSource || !isImageLoaded(loadedSource)) return
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.drawImage(loadedSource, 0, 0, width, height * 25)
            const data = ctx.getImageData(0, 0, width, height).data
            const linear = function(c) {
                return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4)
            }
            const zoneLuma = function(x0, x1) {
                let sum = 0
                let count = 0
                for (let y = 0; y < height; ++y) {
                    for (let x = x0; x < x1; ++x) {
                        const idx = (y * width + x) * 4
                        const r = data[idx] / 255
                        const g = data[idx + 1] / 255
                        const b = data[idx + 2] / 255
                        sum += 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
                        ++count
                    }
                }
                return count > 0 ? sum / count : -1
            }
            const leftLuma = zoneLuma(0, 27)
            const rightLuma = zoneLuma(37, 64)
            ThemeService.wallpaperTopLeftLuminance = leftLuma
            ThemeService.wallpaperTopRightLuminance = rightLuma
        }
    }

    // The transparent layout deliberately leaves only the content: it must not
    // register a backdrop region, otherwise KWin adds blur/refraction behind
    // it. Other Bar layouts still use the regular compositor glass pipeline.
    //
    // The mac style is the deliberate exception. Its slider asks for that
    // backdrop in the transparent layout too -- and the panel withholds its
    // shape declaration in the same breath (frostOnly below), so what KWin
    // paints behind the strip is the plain frosted plate the tint sits on,
    // not the liquid finish the transparent layout was avoiding.
    readonly property bool backdropRequested: AppearanceTokens.bar.macStyle
        || (AppearanceTokens.surface.usesKwinBlur && !root.transparentMode
            && (AppearanceConfigService.effectiveBarBlur > 0.005
                || AppearanceConfigService.effectiveBarLiquid > 0.005))
    BackgroundEffect.blurRegion: (root.visible
        && root.backdropRequested) ? barSurface.blurRegion : null

    // ── Visual Bar content ──
    Item {
        id: barWrapper
        x: 0
        y: hide.offsetY + (1 - StartupReveal.barProgress) * 12
        width: root.width
        height: root.height
        opacity: hide.barOpacity * StartupReveal.barProgress
        visible: root.barEnabled && hide.revealProgress > 0.001

        // Passive observation of clicks elsewhere on this bar, without a backdrop
        // covering application windows or consuming their first click.
        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            enabled: barContentLoader.item?.statusArea?.collectionExpanded ?? false
            onTapped: point => barContentLoader.item?.statusArea?.closeCollectionOutside(
                point.scenePosition.x, point.scenePosition.y)
        }
        // The Bar is a glass surface too. Its QML Rectangle below remains the
        // tonal-theme paint, while this panel owns the rounded compositor mask
        // and exact corner declaration in backdrop themes.
        LiquidGlassPanel {
            id: barSurface
            // Transparent layout must retire the shape as well as the blur
            // region: the compositor can recover a backdrop from live shapes.
            visible: !root.transparentMode
                && (AppearanceConfigService.effectiveBarBlur > 0.005
                    || AppearanceConfigService.effectiveBarLiquid > 0.005)
            anchors.fill: parent
            radius: AppearanceConfigService.barLayoutMode === "floating"
                ? barWrapper.height * 0.5 : 0
            cornerExponent: AppearanceTokens.shape.cornerExponent
            // The bar hides by sliding in barWrapper.y; anchor the region to the
            // wrapper so the published glass follows the slide (matching the
            // Dock's dockWrapper anchor) instead of staying pinned at y=0.
            blurAnchor: barWrapper
            materialOpacity: StartupReveal.barProgress
            scrimEnabled: AppearanceTokens.surface.usesBackdrop && !root.transparentMode
            scrimLevel: "transparent"
            // BarWindow keeps its established tonal layer0 paint below. This
            // panel exists here solely as the compositor surface declaration.
            fallbackEnabled: false
            // With the mac style on, the strip is a tinted blur and not a lens:
            // keep the blur region, withhold the shape, and let KWin render
            // the plain frosted plate.
            frostOnly: AppearanceTokens.bar.macStyle
            z: -2
        }

        Rectangle {
            anchors.fill: parent
            // Layout choice takes precedence over visual style: Material may
            // change colours and shapes, but must not turn the user's
            // intentionally transparent Bar into an opaque tonal strip.
            visible: !AppearanceTokens.surface.usesBackdrop && !root.transparentMode
            radius: AppearanceConfigService.barLayoutMode === "floating"
                ? AppearanceTokens.shape.large : 0
            color: AppearanceTokens.surface.barFill
            opacity: AppearanceTokens.surface.barOpacity
            border.width: 0
            z: -1
        }

        // The mac-style tint. It sits between the compositor's blurred
        // backdrop -- which KWin paints behind this transparent window across
        // the region published above -- and the content, so the strip reads as
        // one plate instead of as text floating on the wallpaper. The grey
        // opposes the wallpaper and its opacity is the slider's position.
        Rectangle {
            anchors.fill: parent
            visible: AppearanceTokens.bar.macStyle
            radius: AppearanceConfigService.barLayoutMode === "floating"
                ? barWrapper.height * 0.5 : 0
            color: AppearanceTokens.bar.macTintColor
            opacity: AppearanceTokens.bar.macTint
            z: -1
        }

        // The maximized window's own top edge. It replaces the theme fill
        // while such a window is active on this output and the user enabled
        // "Top bar follows the maximized window"; every other state leaves the
        // layers above untouched.
        BarPaletteTint {
            objectName: "barPaletteTint"
            anchors.fill: parent
            radius: AppearanceConfigService.barLayoutMode === "floating"
                ? barWrapper.height * 0.5 : 0
            colors: {
                const sampled = TitlebarBlendService.forScreen(
                    root.screen ? String(root.screen.name) : "")
                return sampled ? sampled.colors : []
            }
            z: -1
        }

        HoverHandler {
            id: contentHoverHandler
        }

        Loader {
            id: barContentLoader
            anchors.fill: parent
            anchors.leftMargin: (AppearanceConfigService.barLayoutMode === "floating") ? 10 : 16
            anchors.rightMargin: (AppearanceConfigService.barLayoutMode === "floating") ? 10 : 16
            active: root.barEnabled
            sourceComponent: Component {
                Item {
                    id: barContentItem
                    readonly property alias statusArea: barStatusArea
                    readonly property alias globalMenu: barGlobalMenu
                    readonly property alias systemMenu: barSystemMenu
                    readonly property alias lyrics: barLyrics

                    Item {
                        id: leftCornerSlot
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: barWindowControls.shown
                            ? barWindowControls.expandedWidth
                            : barSystemMenu.implicitWidth
                        height: parent.height

                        Behavior on width {
                            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                        }

                        SystemMenu {
                            id: barSystemMenu
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            opacity: barWindowControls.shown ? 0 : 1
                            visible: opacity > 0.01
                            Behavior on opacity {
                                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                            }
                        }

                        BarWindowControls {
                            id: barWindowControls
                            side: "left"
                            targetScreen: root.screen
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    BarDateStatus {
                        id: leftBarDateStatus
                        leftSide: true
                        visible: AppearanceConfigService.barClockPosition === "left"
                        anchors {
                            left: leftCornerSlot.right
                            leftMargin: 10
                            verticalCenter: parent.verticalCenter
                        }
                    }

                    // This loader only exists in the standalone top Bar.
                    // DesktopEnvironment disables Bar entirely when it is
                    // integrated into the Dock, so the Dock never owns or
                    // fetches an application menu.
                    GlobalMenu {
                        id: barGlobalMenu
                        anchors.left: leftBarDateStatus.visible
                            ? leftBarDateStatus.right : leftCornerSlot.right
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        maximumWidth: Math.max(0,
                            (centerBarDateStatus.visible ? (centerBarDateStatus.x - 16) : (barStatusArea.x - 18)) - x)
                    }

                    BarDateStatus {
                        id: centerBarDateStatus
                        leftSide: false
                        visible: AppearanceConfigService.barClockPosition === "center"
                        anchors.centerIn: parent
                    }

                    // Inline immersive top-bar lyrics:
                    // - left: flush against the left UI boundary (GlobalMenu / left clock)
                    // - center: centered in the bar (or beside centered clock)
                    // - right: flush against the right UI boundary (BarStatusArea)
                    BarLyrics {
                        id: barLyrics
                        readonly property string posMode: AppearanceConfigService.barLyricsPosition || "center"
                        readonly property bool centerClockVisible: centerBarDateStatus.visible
                        readonly property real leftBoundary: barGlobalMenu.x + barGlobalMenu.implicitWidth + 14
                        readonly property real rightBoundary: barStatusArea.x - 14
                        readonly property real leftSideRightLimit: centerClockVisible
                            ? (centerBarDateStatus.x - 16) : rightBoundary
                        readonly property real rightSideLeftLimit: centerClockVisible
                            ? (centerBarDateStatus.x + centerBarDateStatus.width + 16) : leftBoundary
                        readonly property real halfSpanToEdges: Math.max(0,
                            Math.min(parent.width * 0.5 - leftBoundary, rightBoundary - parent.width * 0.5))

                        leftSide: posMode === "left"
                        anchors.verticalCenter: parent.verticalCenter
                        maximumWidth: {
                            if (posMode === "left")
                                return Math.min(560, Math.max(0, leftSideRightLimit - leftBoundary))
                            if (posMode === "right")
                                return Math.min(560, Math.max(0, rightBoundary - rightSideLeftLimit))
                            if (centerClockVisible)
                                return Math.min(520, Math.max(0, rightBoundary - (centerBarDateStatus.x + centerBarDateStatus.width + 16)))
                            return Math.min(560, Math.max(0, halfSpanToEdges * 2))
                        }
                        x: {
                            if (posMode === "left")
                                return Math.round(leftBoundary)
                            if (posMode === "right")
                                return Math.round(Math.max(rightSideLeftLimit, rightBoundary - width))
                            if (centerClockVisible)
                                return Math.round(centerBarDateStatus.x + centerBarDateStatus.width + 16)
                            return Math.round((parent.width - width) * 0.5)
                        }
                    }

                    BarStatusArea {
                        id: barStatusArea
                        anchors {
                            right: rightBarDateStatus.visible
                                ? rightBarDateStatus.left : rightCornerSlot.left
                            rightMargin: rightBarDateStatus.visible
                                ? 12 : (rightBarWindowControls.shown ? 10 : 0)
                            verticalCenter: parent.verticalCenter
                        }
                        // The popup surfaces anchored to this cluster must know
                        // when the Bar has stopped sliding, because a popup's
                        // anchor rectangle is measured only when its window is
                        // created (see ControlCenterPanel.anchorSettled).
                        barRevealProgress: hide.revealProgress * StartupReveal.barProgress
                    }

                    BarDateStatus {
                        id: rightBarDateStatus
                        leftSide: false
                        visible: AppearanceConfigService.barClockPosition === "right"
                        anchors {
                            right: rightCornerSlot.left
                            rightMargin: rightBarWindowControls.shown ? 10 : 0
                            verticalCenter: parent.verticalCenter
                        }
                    }

                    Item {
                        id: rightCornerSlot
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: rightBarWindowControls.shown
                            ? rightBarWindowControls.expandedWidth : 0
                        height: parent.height

                        Behavior on width {
                            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                        }

                        BarWindowControls {
                            id: rightBarWindowControls
                            side: "right"
                            targetScreen: root.screen
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }
        }
    }

    // ── Touch-top invisible trigger ──
    // A narrow hit area at the screen top reveals a hidden Bar without
    // intercepting normal top-edge interactions while it is visible.
    Item {
        id: topTriggerArea
        x: 0
        y: 0
        width: root.width
        height: (hide.handleActive && (hide.hidden || hide.phase === "RevealPending")) ? 2 : 0
        visible: hide.handleActive

        HoverHandler {
            id: topHoverHandler
            enabled: hide.handleActive && (hide.hidden || hide.phase === "RevealPending")
            onHoveredChanged: {
                if (hovered) {
                    hide.handleEntered()
                } else {
                    hide.handleExited()
                }
            }
        }

        TapHandler {
            enabled: hide.handleActive && (hide.hidden || hide.phase === "RevealPending")
            onTapped: hide.handleClicked()
        }
    }

    // Input mask mirror for visual content and top trigger.
    Item {
        id: barHitRegion
        x: 0
        y: hide.offsetY
        width: root.width
        height: root.height
        visible: false
    }

    Item {
        id: topHitRegion
        x: 0
        y: 0
        width: root.width
        height: (hide.handleActive && (hide.hidden || hide.phase === "RevealPending")) ? 2 : 0
        visible: false
    }

    // Shape the input region so transparent background passes clicks through.
    mask: Region {
        Region { item: barHitRegion }
        Region { item: topHitRegion }
    }
}
