import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQml.Models
import qs.desktop.modules.applauncher
import qs.desktop.modules.dock
import qs.desktop.modules.common
import qs.desktop.modules.platform
import qs.desktop.modules.wallpaper
import "../../../Kos/Ui"
import "DockMagnification.mjs" as Magnification

// One concrete output-bound Dock layer surface.
//
// Hosts the DockAutoHideController (show-mode state machine) and slides the
// dock glass around within this single, permanently-mapped surface. Hiding
// never destroys the window, toggles visible, or changes anchors — it only
// moves dockWrapper via the controller's single reveal-progress-derived offset,
// and shapes the input region with a mask so transparent areas pass clicks
// through (docs/DockArchitecture.md, "Visibility modes and auto-hide").
PanelWindow {
    id: root

    // KWin maps this namespace to the Dock window type. An unrecognised name
    // makes the transparent surface a normal window in Window View.
    WlrLayershell.namespace: "dock"
    color: "transparent"
    exclusionMode: ExclusionMode.Normal
    // The Dock lives on Top, but the fullscreen launcher (a Top surface
    // covering the whole output) must render beneath the Dock. While that
    // launcher is open, the Dock promotes to Overlay; the launcher demotes
    // itself to Top in the same frame.
    WlrLayershell.layer: (AppLauncherService.open
        && AppLauncherConfigService.displayMode === "fullscreen")
        ? WlrLayer.Overlay : WlrLayer.Top

    WlrLayershell.keyboardFocus: dockContainer.statusCollectionExpanded || dockContainer.statusDragActive
        ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // ── Position-aware anchoring ──
    // The surface clings directly to the configured screen edge (margins = 0);
    // the 5px float moves inside as an inset on dockWrapper, and the reveal
    // handle tucks 6px inside the true edge, so the Home Indicator can sit
    // right at the physical edge while the glass keeps breathing room (§9.2).
    //
    // A bottom surface spans the full screen width; a side surface spans the
    // full screen height (anchored top+bottom). In dockSpan trigger mode, the
    // input mask limits the reveal target to the glass's projection onto it.
    //
    // position is a per-edge literal baked into the matching Component in
    // Dock.qml; switching edges recreates this window instead of patching a
    // live one, so the anchors below are final from the first commit.
    //
    // A bottom dock spans the full screen width (left+right) and hangs from the
    // bottom edge; a side dock spans the full screen height (top+bottom) on its
    // edge. Anchoring only top (without bottom) would let a side surface
    // collapse to the implicit thickness and become 0-height.
    property string position: "bottom"
    property Component leadingAccessory: null
    property Component trailingAccessory: null
    property bool clockInInfoCarousel: false
    readonly property bool vertical: root.position === "left"
        || root.position === "right"
    readonly property real dockThickness: root.vertical
        ? dockContainer.width : dockContainer.height
    // A floating Dock breathes by a proportion of its own thickness, so a
    // 100pt Dock does not retain the cramped inset intended for a 40pt one.
    // Taskbar presentation is a true edge fill and therefore has no inset.
    readonly property int edgeMargin: ConfigService.dockStyle === "taskbar"
        ? 0 : Math.max(4, Math.round(root.dockThickness * 0.12))
    // Keep the opposite edge airy as well: maximised windows stop before the
    // floating glass instead of touching its top/inner edge. This follows the
    // Dock thickness just like edgeMargin, while a taskbar remains flush.
    readonly property int workspaceMargin: ConfigService.dockStyle === "taskbar"
        ? 0 : Math.max(4, Math.round(root.dockThickness * 0.12))
    // Wayland does not expose a trustworthy QWindow global position to QML.
    // Derive this layer surface's compositor-global origin from the output it
    // is explicitly bound to and from the anchors declared below.
    readonly property real surfaceGlobalX: (root.screen ? root.screen.x : 0)
        + (root.position === "right"
            ? (root.screen ? root.screen.width : root.width) - root.width
            : 0)
    readonly property real surfaceGlobalY: (root.screen ? root.screen.y : 0)
        + (root.position === "bottom"
            ? (root.screen ? root.screen.height : root.height) - root.height
            : 0)

    anchors: ({
        top: root.vertical,
        bottom: true,
        left: root.position === "bottom" || root.position === "left",
        right: root.position === "bottom" || root.position === "right"
    })
    margins { left: 0; top: 0; right: 0; bottom: 0 }

    // Room inside the surface for a magnified icon. The icon grows over its
    // fixed slot and lifts; whichever part of that overflows the container's
    // top edge (inner edge for side Docks) would be cut off by the surface, so
    // it has to live inside the window. The glass, the wrapper and the input
    // mask keep their own size and position — this area is transparent and
    // click-through, it only stops the compositor from clipping the artwork.
    // Reserve launch + maximum hover together even before the first click,
    // so starting a bounce never resizes/repositions the Wayland surface.
    // dockHoverRegion below uses this same budget on all three edges.
    readonly property real hoverHeadroom: Magnification.visualHeadroom(
        dockContainer.iconSize, dockContainer.activeBackgroundGap,
        ConfigService.effectiveHoverScale, ConfigService.effectiveHoverLift,
        root.dockThickness, DockAnimation.launchBounceHeightRatio)
    // Label paint stays in this surface. Its additional space is deliberately
    // excluded from dockHoverRegion/input masks, so labels remain click-through.
    readonly property real nameHeadroom: DockAnimation.nameLabelGap + (root.vertical
        ? DockAnimation.nameLabelMaximumWidth : DockAnimation.nameLabelMaximumHeight)
    // Cross-edge thickness = glass + float. Length is forced by the anchors
    // (full screen along the anchored edge); these set the other dimension.
    implicitHeight: root.vertical ? 0
        : dockContainer.height + root.edgeMargin + root.workspaceMargin
            + root.hoverHeadroom + root.nameHeadroom
    implicitWidth: root.vertical
        ? dockContainer.width + root.edgeMargin + root.workspaceMargin
            + root.hoverHeadroom + root.nameHeadroom : 0

    // ── Auto-hide controller ──
    // One controller per surface; inputs come from the singleton services and
    // the container's interaction state. It owns revealProgress, timers and
    // the reveal animation.
    DockAutoHideController {
        id: hide
        mode: ConfigService.visibilityMode
        autoHideApps: ConfigService.autoHideApps
        configReady: ConfigService.ready
        windowDataReady: WindowService.providerReady
        position: root.position
        targetScreen: root.screen
        dockWidth: dockContainer.width
        dockHeight: dockContainer.height
        edgeMargin: root.edgeMargin
        pointerInsideDock: dockContainer.pointerInside
        editing: dockContainer.editMode
        dragging: dockContainer.draggedPinnedLoader !== null || dockContainer.statusDragActive
        popupOpen: DockModelService.activeDockPopup !== null || dockContainer.accessoryInteractionActive
        launcherOpen: AppLauncherService.open
    }

    // Only a permanently visible Dock reserves workspace. Hide modes keep the
    // zone at 0 so windows do not reflow whenever the Dock reveals or hides.
    // A permanently visible Dock reserves exactly the band its glass occupies:
    // the height plus the inset that keeps the glass off the physical edge.
    // Floating mode also reserves its proportional inner breathing space;
    // taskbar mode remains a flush edge fill.
    readonly property bool reservesWorkspace: hide.phase !== "Bootstrapping"
        && hide.effectiveMode === "always"
    onReservesWorkspaceChanged: layoutPublishTimer.restart()
    exclusiveZone: root.reservesWorkspace
        ? (root.vertical
            ? dockContainer.width + root.edgeMargin + root.workspaceMargin
            : dockContainer.height + root.edgeMargin + root.workspaceMargin)
        : 0

    // The custom KWin glass effect consumes this region for both backdrop
    // blur and liquid refraction. Keep publishing it when either channel is
    // active; gating only on blur makes a liquid-only Dock fully transparent.
    BackgroundEffect.blurRegion: (AppearanceTokens.surface.usesKwinBlur && root.visible
        && (AppearanceConfigService.effectiveDockBlur > 0.005
            || AppearanceConfigService.effectiveDockLiquid > 0.005))
        ? dockBlurRegionHolder : null

    Region {
        id: dockBlurRegionHolder
        // Each LiquidGlassPanel owns its own rounded blur mask and exact
        // SurfaceShape. This window is only the compositor boundary: it
        // combines the two independently shaped surfaces into one region.
        // Transparent style removes only the Dock's shared capsule; the
        // reveal handle and component-owned card surfaces stay intact.
        regions: {
            const regions = pill.visible && pill.blurRegion ? [pill.blurRegion] : []
            if (revealHandle.blurRegion)
                regions.push(revealHandle.blurRegion)
            return regions
        }
    }

    // A taskbar spans the edge. A floating Dock remains centred along its
    // edge; content distribution is controlled inside DockContainer instead
    // of moving the whole surface around the screen.
    readonly property bool stretched: ConfigService.dockStyle === "taskbar"
    readonly property real stretchInset: 0
    // Side docks start below the standalone top bar; a fused bar reserves
    // nothing. Mirrors DockContainer.reservedBarHeight so the glass never
    // slides underneath the bar it is meant to sit beside.
    readonly property real reservedTop: AppearanceConfigService.barIntegratedWithDock
        ? 0 : ConfigService.barHeight

    // Stable, full-reveal position of the glass inside the surface. Always
    // derived from surface/container size — never the animated transform.
    readonly property real restX: root.vertical
        ? (root.position === "right"
            ? root.width - root.edgeMargin - dockContainer.width
            : root.edgeMargin)
        : (root.stretched ? root.stretchInset
            : (root.width - dockContainer.width) / 2
                + dockContainer.hoverGlassShift)
    readonly property real restY: root.vertical
        ? (root.stretched
            ? root.reservedTop + root.stretchInset
            : (root.reservedTop
                + (root.height - root.reservedTop - dockContainer.height) / 2
                + dockContainer.hoverGlassShift))
        : root.height - root.edgeMargin - dockContainer.height

    readonly property real restingDockWidth: root.vertical
        ? dockContainer.computedDockHeight : dockContainer.restingComputedWidth
    readonly property real restingDockHeight: root.vertical
        ? dockContainer.restingComputedWidth : dockContainer.computedDockHeight
    readonly property rect workspaceDockRect: Qt.rect(
        root.surfaceGlobalX + (root.vertical
            ? (root.position === "right"
                ? root.width - root.edgeMargin - root.restingDockWidth : root.edgeMargin)
            : (root.stretched ? root.stretchInset : (root.width - root.restingDockWidth) / 2)),
        root.surfaceGlobalY + (root.vertical
            ? (root.stretched ? root.reservedTop + root.stretchInset
                : root.reservedTop + (root.height - root.reservedTop - root.restingDockHeight) / 2)
            : root.height - root.edgeMargin - root.restingDockHeight),
        root.restingDockWidth, root.restingDockHeight)

    function publishWorkspaceLayout() {
        if (!root.screen || root.restingDockWidth <= 0 || root.restingDockHeight <= 0)
            return
        // Publish resting physical axes on every edge. The visual glass shift
        // and live hover length must never enter the workspace contract.
        WorkspaceLayoutService.updateDock(root.screen, root.position, {
            x: root.workspaceDockRect.x, y: root.workspaceDockRect.y,
            width: root.workspaceDockRect.width, height: root.workspaceDockRect.height
        }, root.reservesWorkspace ? root.workspaceMargin : 0, root.reservesWorkspace)
    }

    Timer {
        id: layoutPublishTimer
        interval: 0
        repeat: false
        onTriggered: root.publishWorkspaceLayout()
    }

    onScreenChanged: layoutPublishTimer.restart()
    onPositionChanged: layoutPublishTimer.restart()
    onWorkspaceDockRectChanged: layoutPublishTimer.restart()
    onWorkspaceMarginChanged: layoutPublishTimer.restart()

    Timer {
        interval: 67
        repeat: true
        triggeredOnStart: true
        running: ThemeWallpaperService.active && root.visible
        onTriggered: {
            const p=dockWrapper.mapToItem(root.contentItem,0,0)
            ThemeWallpaperService.setDockRect(root.screen?.name,
                dockWrapper.opacity>0.05 ? {x:root.surfaceGlobalX+p.x-(root.screen?.x ?? 0),
                    y:root.surfaceGlobalY+p.y-(root.screen?.y ?? 0),
                    width:dockWrapper.width*dockWrapper.scale,height:dockWrapper.height*dockWrapper.scale} : null)
        }
    }

    Component.onCompleted: layoutPublishTimer.restart()

    Item {
        id: dockWrapper
        // Slide along toward the edge as revealProgress reaches 0. The mask
        // region (dockHitRegion) shares these exact coordinates so input tracks
        // the moving glass.
        x: hide.offsetX + root.restX + (root.vertical
            ? (root.position === "left" ? -1 : 1) * StartupReveal.dockOffset * 28 : 0)
        y: hide.offsetY + root.restY + (root.vertical ? 0 : StartupReveal.dockOffset * 28)
        width: dockContainer.width
        height: dockContainer.height
        opacity: hide.dockOpacity * StartupReveal.dockProgress
        scale: hide.dockScale
        transformOrigin: root.vertical
            ? (root.position === "right" ? Item.Right : Item.Left)
            : Item.Bottom

        // The dock's own glass, and the same component its popups already use.
        //
        // The panel owns both its rounded blur mask and its exact SurfaceShape.
        // DockWindow only aggregates that declaration with the reveal handle
        // above, then passes the result across the window/compositor boundary.
        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            enabled: dockContainer.statusCollectionExpanded
            onTapped: point => dockContainer.closeStatusCollectionOutside(
                point.scenePosition.x, point.scenePosition.y)
        }

        RetroSurface {
            anchors.fill: parent
            z: -1
            visible: finish !== "original" && hide.revealProgress > 0
            finish: ConfigService.retroFinish
            vertical: root.vertical
            stretched: dockContainer.stretched
        }

        LiquidGlassPanel {
            id: pill
            anchors.fill: parent
            z: -1
            // Once fully off-screen, retire both the blur mask and exact shape.
            // Combining that off-screen capsule with the on-screen handle lets
            // the compositor realign the capsule back into the clipped region.
            visible: ConfigService.retroFinish === "original"
                && ConfigService.dockStyle !== "transparent" && hide.revealProgress > 0
            radius: dockContainer.surfaceRadius
            // Soften the shell-wide squircle for this low-height capsule while
            // retaining a little continuous-corner character.
            cornerExponent: 2.35
            baseColor: ThemeService.backgroundColor
            surfaceOpacity: 1.0
            // Compositor contrast scrim. The tint (black vs white) is owned by
            // LiquidGlassPanel: it follows the appearance mode switch, with a
            // black fallback when off. Tied to usesBackdrop so a tonal
            // (non-glass) surface never draws a compositor scrim it was not
            // asked for. The dock keeps its see-through character, so it takes
            // the subtlest scrim level.
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: "subtle"
            // The card fills a positioned wrapper, so its own x/y read 0; anchor
            // the published region to the wrapper, whose x/y carry the capsule's
            // offset in this surface.
            blurAnchor: dockWrapper
            materialOpacity: StartupReveal.dockProgress
            pointerEffects: AppearanceConfigService.pointerEffectsFor("dock")
        }

        DockContainer {
            id: dockContainer
            launchAnimationVisible: root.visible && hide.revealProgress > 0
                && dockWrapper.opacity > 0.05
            nameLabelHost: root.contentItem
            nameLabelsEnabled: hide.revealProgress > 0 && dockWrapper.opacity > 0.05
            pointerInputItem: dockHoverRegion
            pointerEventRoot: root.contentItem
            targetScreen: root.screen
            surfaceOriginX: root.surfaceGlobalX
            surfaceOriginY: root.surfaceGlobalY
            leadingAccessory: root.leadingAccessory
            trailingAccessory: root.trailingAccessory
            clockInInfoCarousel: root.clockInInfoCarousel
        }
    }

    // Input mask mirror for the dock glass. Invisible; its geometry equals
    // dockWrapper's (including the hide offset). Keeping it a sibling (rather
    // than using dockWrapper directly) lets the mask region move independently
    // of the visual wrapper (opacity/scale) while still matching its area.
    Item {
        id: dockHitRegion
        x: hide.offsetX + root.restX
        y: hide.offsetY + root.restY
        width: dockContainer.width
        height: dockContainer.height
        visible: false
    }

    // Give hover tracking a stable envelope. The compositor input mask
    // below uses each transformed icon's bounds within that envelope.
    Item {
        id: dockHoverRegion
        readonly property real spread: (dockContainer.magnificationRadius * 4 / 3
            + dockContainer.iconSize + dockContainer.activeBackgroundGap * 2)
            * Math.max(0, ConfigService.effectiveHoverScale - 1)
        x: root.vertical
            ? (root.position === "right" ? dockHitRegion.x - root.hoverHeadroom : dockHitRegion.x)
            : hide.offsetX + (root.width - dockContainer.restingComputedWidth - spread) / 2
        y: root.vertical
            ? hide.offsetY + root.reservedTop
                + (root.height - root.reservedTop - dockContainer.restingComputedWidth - spread) / 2
            : dockHitRegion.y - root.hoverHeadroom
        width: root.vertical ? dockContainer.width + root.hoverHeadroom
            : dockContainer.restingComputedWidth + spread
        height: root.vertical ? dockContainer.restingComputedWidth + spread
            : dockContainer.height + root.hoverHeadroom
    }
    Instantiator {
        id: magnifiedHitRegions
        property var activeRegions: []
        readonly property var entries: hide.revealProgress > 0 && dockWrapper.opacity > 0.05
            ? dockContainer.magnifiedHitEntries : []
        model: entries.length
        delegate: Region {
            required property int index
            readonly property rect bounds: {
                const entry = magnifiedHitRegions.entries[index]
                if (!entry)
                    return Qt.rect(0, 0, 0, 0)
                // The layout entry is republished as each icon moves or scales.
                const icon = entry.item
                return icon.mapToItem(root.contentItem, Qt.rect(0, 0, icon.width, icon.height))
            }
            x: Math.ceil(bounds.x)
            y: Math.ceil(bounds.y)
            width: Math.max(0, Math.floor(bounds.x + bounds.width) - x)
            height: Math.max(0, Math.floor(bounds.y + bounds.height) - y)
        }
        onObjectAdded: (index, object) => activeRegions = activeRegions.concat(object)
        onObjectRemoved: (index, object) => activeRegions = activeRegions.filter(region => region !== object)
    }

    // White Home Indicator + pointer hit target, parked at the true screen edge.
    DockRevealHandle {
        id: revealHandle
        position: root.position
        windowWidth: root.width
        windowHeight: root.height
        fadeOpacity: hide.handleOpacity
        dockX: root.restX
        dockY: root.restY
        dockWidth: dockContainer.width
        dockHeight: dockContainer.height
        // dockSpan keeps the edge-to-glass gap interactive while showing/shown/
        // hiding, but not while waiting for the initial reveal delay.
        expanded: hide.revealProgress > 0 || hide.phase === "Showing"
        // Wallpaper ambient, same liquid material as the dock's popups.
        ambientPrimary: WallpaperColorSource.primary
        ambientSecondary: WallpaperColorSource.secondary
        ambientStrength: 0.35 * AppearanceTokens.glass.ambientMultiplier
        active: hide.handleActive
        showIndicator: ConfigService.showRevealIndicator
        onEntered: hide.handleEntered()
        onExited: hide.handleExited()
        onClicked: hide.handleClicked()
    }

    // §5.8: a window becoming urgent (non-fullscreen) temporarily reveals the
    // dock for 2200ms; the temp-clear handler then re-evaluates per show mode.
    Connections {
        target: DockModelService
        function onUrgentWindowAppeared() {
            hide.requestReveal("urgent", DockAnimation.smartHideUrgentRevealMs)
        }
    }

    // Pixels outside the glass, magnified icon slots and reveal handle
    // go to the window behind the Dock.
    Region { id: glassInput; item: dockHitRegion }
    Region { id: revealInput; item: revealHandle.hitTarget }
    mask: Region {
        regions: [glassInput, revealInput].concat(magnifiedHitRegions.activeRegions)
    }
}
