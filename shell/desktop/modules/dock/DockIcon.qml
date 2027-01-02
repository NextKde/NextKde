import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.applauncher
import "../../../Kos/Ui"
import "DockMagnification.mjs" as Magnification
import "AdaptiveMath.mjs" as AdaptiveMath

// ────────────────────────────────────────────────────────────────
// DockIcon — Single icon in the dock.
// Used for both pinned launcher icons and open window icons.
//
// Fisheye: one frame-synchronized influence drives both scale and lift.
// ────────────────────────────────────────────────────────────────

Item {
    id: icon

    // ═══════════════════════════════════════════════════════════
    // Inputs
    // ═══════════════════════════════════════════════════════════
    property int    iconSize:    44
    property string iconSource:  ""
    property string displayName: ""
    property string appId:       ""
    // The host enables the middle-click gesture only when it resolved a real
    // desktop entry. A non-empty raw window class can synthesise an appId, so
    // `appId` alone is not proof that launchNewWindow can succeed.
    property bool   newWindowEnabled: false
    property string windowId:    ""
    // KWin's real internal UUID, kept separate from WindowService's synthetic
    // windowId used by Dock actions and previews.
    property string animationWindowId: ""
    // The icon provider URL deliberately stays stable across KDE theme
    // changes (for example, `image://icon/kate`). Recreate only the image
    // renderer after a theme revision so that stable URL is requested again;
    // the Dock's task Repeater and window model remain intact.
    property bool _iconRendererActive: true
    property Timer _iconRendererReloadTimer: Timer {
        interval: 0
        repeat: false
        onTriggered: icon._iconRendererActive = true
    }
    function _reloadIconRenderer() {
        icon._iconRendererActive = false
        icon._iconRendererReloadTimer.restart()
    }
    property Connections _iconThemeConnections: Connections {
        target: IconThemeReloadService
        function onRevisionChanged() {
            icon._reloadIconRenderer()
        }
    }
    // The owning DockWindow supplies its real layer-surface origin. QWindow's
    // mapToGlobal is not reliable for layer-shell surfaces on Wayland,
    // especially when the Dock lives on a non-primary output.
    property var targetScreen: null
    property real surfaceOriginX: 0
    property real surfaceOriginY: 0
    readonly property var windowAnimationSurface: icon.Window.window
        ? icon.Window.window.contentItem : null
    // `isRunning` is visual runtime state. `isWindowItem` identifies which
    // context-menu actions are valid, because a pinned running app has no
    // single windowId even though it displays a running indicator.
    property bool   isWindowItem: false
    // A non-window item can be either a fixed launcher or an unpinned running
    // app aggregate. The context menu needs this distinction for pin/unpin.
    property bool   isPinnedItem: false
    // A visual-only DockIcon (the fixed application launcher) deliberately
    // shares sizing and rendering with tasks without exposing task actions.
    property bool   interactive: true
    // Any normal Dock task is an interaction outside the launcher sheet and
    // should dismiss it first. The fixed launcher icon opts out so it can
    // keep its expected toggle behavior.
    property bool   dismissAppLauncherOnInteraction: true
    // Shell controls can use the standard left-click activation pipeline while
    // opting out of application-specific right-click context-menu actions.
    property bool   showContextMenu: true
    // Fixed shell controls can keep DockIcon's complete visual/hover behavior
    // while routing their right click to a dedicated native menu.
    property bool   customContextMenu: false
    // The fixed launcher is not a persisted pinned app, so holding it must not
    // enter the pinned-app edit/reorder state.
    property bool   allowEdit: true
    property bool   isRunning:   false
    property int    windowCount: isRunning ? 1 : 0
    property bool   isActivated: false
    // Urgency is independent from activation. A window requesting attention
    // paints an orange-red slot until the compositor clears that state.
    property bool   isUrgent:    false
    // Pinned delegates enable this while a sibling is being dragged. Window
    // icons intentionally leave it false.
    property bool   editMode: false
    property bool   isDragging: false
    readonly property int notificationCount:
        AppNotificationService.countForApp(icon.appId, icon.displayName)
    // A small neutral marker for persistent shell-control state, currently
    // used by the Trash icon while it contains recoverable items.
    property bool   statusBadge: false
    // Per-edge padding includes the rounded-corner inset. Layout reserves the
    // same value so the larger plate cannot collide with its neighbours.
    property real activeBackgroundGap: AdaptiveMath.activeBackgroundPadding(
        iconSize, AppearanceTokens.dock.activeRadiusRatio)
    // Cross-axis thickness of the Dock's solved content frame. Every row child
    // shares it, so the icon slot keeps the same gap to both long surface
    // edges. Standalone hosts (visual tests, previews) leave it at 0 and fall
    // back to the historical artwork-sized slot.
    property real slotThickness: 0
    // Distance from the content frame's edge to the Dock surface on the
    // screen-edge side. The running marker is painted in this band, so it can
    // never take room from the artwork. 0 keeps standalone hosts unchanged.
    property real slotInset: 0
    // Side-dock layout: the whole row is rotated 90 degrees; the icon image
    // counter-rotates so the artwork stays upright.
    property bool   vertical: false
    // Pointer input is kept in DockContainer's local coordinate space. This
    // avoids scene-coordinate mismatches on Wayland layer-shell surfaces.
    property Item magnificationRoot: null
    property point magnificationPointer: Qt.point(-10000, -10000)
    // Which screen edge the dock is attached to: "bottom", "left" or
    // "right". The running dot sits on the icon edge facing that edge —
    // below the icon on a bottom dock, on the screen-edge side of side docks.
    property string dockEdge: "bottom"
    // Active task backgrounds are painted locally for reliability.
    // The shared indicator approach caused coordinate bugs during layout changes.
    property bool   useSharedActiveBackground: false

    // Active background radius is proportional to the icon height. This is
    // intentionally independent from the icon/background gap.
    readonly property real activeBackgroundRadius: iconSize
        * AppearanceTokens.dock.activeRadiusRatio
    readonly property real iconSlotSize: iconSize + activeBackgroundGap * 2
    // Keep at least the full square artwork box, including corner clearance.
    // Reserve it even for aspect-fitted artwork so loading cannot move tasks.
    readonly property real iconPaintedWidth:
        iconRenderer.item ? (iconRenderer.item.paintedWidth || iconSize) : iconSize
    readonly property real iconPaintedHeight:
        iconRenderer.item ? (iconRenderer.item.paintedHeight || iconSize) : iconSize
    readonly property real iconSlotWidth:
        Math.max(iconSize, iconPaintedWidth) + activeBackgroundGap * 2
    readonly property real iconSlotHeight:
        Math.max(iconSize, iconPaintedHeight) + activeBackgroundGap * 2
    readonly property bool _hasContentSlot: slotThickness > 0
    readonly property real resolvedSlotThickness: _hasContentSlot
        ? slotThickness : iconSlotHeight
    // The item magnifies as a whole. Counter-scale the plate's padding and
    // radius so their on-screen sizes stay constant as the artwork grows.
    // Keep the reserved slot unchanged: this is paint geometry only.
    readonly property real _plateHoverScale: Math.max(1,
        _hoverScale * _magnificationScale)
    // Tighten only breathing room; preserve the minimum rounded-corner inset.
    // The layout reads this same delta so its extent matches the painted plate.
    readonly property real hoverGapReduction: Math.max(0,
        activeBackgroundGap - AdaptiveMath.activeBackgroundPadding(
            iconSize, AppearanceTokens.dock.activeRadiusRatio, 0.75))
    readonly property real _plateHoverGap: activeBackgroundGap
        - hoverGapReduction * magnificationProgress
    readonly property real activePlateWidth:
        Math.max(iconSize, iconPaintedWidth) + 2 * _plateHoverGap / _plateHoverScale
    // Inside the Dock's content frame the plate spans the slot across the
    // thickness, so its edge sits at the same fixed inset as the card frames.
    readonly property real activePlateHeight: _hasContentSlot
        ? resolvedSlotThickness
        : Math.max(iconSize, iconPaintedHeight) + 2 * _plateHoverGap / _plateHoverScale
    readonly property real activePlateRadius: activeBackgroundRadius / _plateHoverScale
    readonly property bool dotIndicator:
        AppearanceTokens.dock.indicatorStyle === "dot"
    readonly property real runningIndicatorWidth: dotIndicator
        ? Math.max(4, Math.round(iconSize * AppearanceTokens.dock.indicatorLengthRatio))
        : Math.max(12, Math.round(iconSize * AppearanceTokens.dock.indicatorLengthRatio))
    readonly property real _indicatorPaintedHeight: dotIndicator
        ? runningIndicatorWidth
        : Math.max(3, Math.round(iconSize
            * AppearanceTokens.dock.indicatorThicknessRatio))
    // The marker is painted in the screen-edge inset band, outside the content
    // frame, and is capped to that band so it never takes room from the
    // artwork. A marker taller than the band overlaps the artwork instead of
    // shrinking it, and showing or hiding it never moves the artwork.
    readonly property bool _slotIndicator: slotInset > 0 && slotThickness > 0
    readonly property real _indicatorBand: slotInset > 0 ? slotInset : activeBackgroundGap
    readonly property real runningIndicatorHeight: _slotIndicator
        ? Math.min(_indicatorPaintedHeight, _indicatorBand)
        : _indicatorPaintedHeight
    readonly property real runningIndicatorGap: Math.max(1,
        (iconSize * AppearanceTokens.dock.verticalPaddingRatio
            - runningIndicatorHeight) / 2)
    // The item's hover transform keeps its screen-edge edge fixed, so a child
    // beyond that edge would drift outward as the icon scales. Cancel that
    // drift so the marker's outer edge stays on the surface edge.
    readonly property real _indicatorScale: Math.max(1, _hoverScale * _magnificationScale)
    readonly property real _indicatorDrift: _slotIndicator
        ? -_hoverDirection * _indicatorBand * (_indicatorScale - 1) / _indicatorScale
        : 0
    readonly property real activeBackgroundAlpha: {
        const configuredAlpha = IconAppearanceService.mode === "color"
            ? 0.5 : Math.max(0.1, IconAppearanceService.opacity)
        if (AppearanceTokens.dock.activeBackgroundMode === "tonal")
            return Math.min(0.34, configuredAlpha)
        if (AppearanceTokens.dock.activeBackgroundMode === "subtle")
            return Math.min(0.22, configuredAlpha)
        return configuredAlpha
    }
    readonly property bool _glassSelectionHighlight:
        AppearanceTokens.dock.selectionHighlightStyle === "glass"
    readonly property bool showActiveBackground: isRunning && isActivated
    readonly property bool showUrgentBackground: isRunning && isUrgent
        && !showActiveBackground

    signal activate()
    // Middle-click on an enabled application icon asks the host to launch
    // another instance of that application. Fixed shell controls and tasks
    // without a resolved desktop entry leave the gesture disabled.
    signal newWindowRequested()
    signal requestEdit()
    // Emitted when a plain tap (not the press-and-hold that started editing)
    // lands on the icon while editing; the owning surface ends its edit state.
    signal requestEditExit()
    signal contextRequested()
    property bool _heldForEdit: false

    // When the compositor's window-to-icon animation finishes, the redirected
    // window texture disappears and the Dock must already show the real icon.
    // Previously the whole icon blinked (opacity 1 -> 0 -> 1) to mask that
    // seam; that read as a flicker on every minimize/restore. Now the icon
    // stays fully opaque and only the AppIcon image is recycled exactly when
    // the animation completes, so the handoff has no visible flash.
    function playWindowToIconHandoff(durationMs) {
        windowHandoffTimer.interval = Math.max(0, Number(durationMs) - 60)
        windowHandoffTimer.restart()
    }

    property Timer windowHandoffTimer: Timer {
        interval: 240
        repeat: false
        onTriggered: icon._reloadIconRenderer()
    }

    // KWin's private KOS Effect consumes compositor-global icon rectangles.
    // The target uses the stable slot centre rather than the renderer's hover
    // scale/lift. Ancestor transforms still preserve the Dock's live hide and
    // surface scale, while minimize/restore now share one exact centre.
    function windowAnimationTarget() {
        if (!icon.visible || !icon.appId || icon.iconSize <= 0)
            return null
        const slotParent = icon.parent
        const centerX = icon.x + icon.width / 2
        const centerY = icon.y + icon.height / 2
        const topLeft = slotParent
            ? slotParent.mapToItem(null, centerX - icon.iconSize / 2,
                                   centerY - icon.iconSize / 2)
            : iconRenderer.mapToItem(null, 0, 0)
        const bottomRight = slotParent
            ? slotParent.mapToItem(null, centerX + icon.iconSize / 2,
                                   centerY + icon.iconSize / 2)
            : iconRenderer.mapToItem(null, iconRenderer.width, iconRenderer.height)
        const left = icon.surfaceOriginX
            + Math.min(topLeft.x, bottomRight.x)
        const top = icon.surfaceOriginY
            + Math.min(topLeft.y, bottomRight.y)
        const targetWidth = Math.abs(bottomRight.x - topLeft.x)
        const targetHeight = Math.abs(bottomRight.y - topLeft.y)
        if (targetWidth < 1 || targetHeight < 1)
            return null
        let animationIconSource = String(icon.iconSource || "")
        // Compatibility for icons resolved before AppPresentationService was
        // changed to preserve local files. KWin cannot access Quickshell's
        // private image provider, but it can read the underlying PNG.
        if (animationIconSource.startsWith("image://icon//"))
            animationIconSource = animationIconSource.substring("image://icon/".length)
        // Bundled icons are inline data URIs. KWin reads that field as a file
        // path, so send nothing (the effect falls back to EffectWindow::icon())
        // rather than pushing kilobytes of base64 through the payload that is
        // republished four times a second.
        if (animationIconSource.startsWith("data:"))
            animationIconSource = ""
        return {
            appId: icon.appId,
            windowId: icon.animationWindowId,
            // KWin uses the same artwork as this Dock delegate during the
            // final thumbnail-to-icon texture handoff. Most application
            // icons resolve to a local file URL; the effect falls back to
            // EffectWindow::icon() for providers it cannot read directly.
            iconSource: animationIconSource,
            dockEdge: icon.dockEdge,
            outputName: icon.targetScreen ? icon.targetScreen.name : "",
            x: left,
            y: top,
            width: targetWidth,
            height: targetHeight
        }
    }

    Component.onCompleted: DockWindowAnimationTargetService.registerIcon(icon)
    Component.onDestruction: DockWindowAnimationTargetService.unregisterIcon(icon)
    onAppIdChanged: DockWindowAnimationTargetService.schedulePublish()
    onWindowIdChanged: DockWindowAnimationTargetService.schedulePublish()
    onAnimationWindowIdChanged: DockWindowAnimationTargetService.schedulePublish()
    onIconSourceChanged: DockWindowAnimationTargetService.schedulePublish()
    onVisibleChanged: DockWindowAnimationTargetService.schedulePublish()
    onIconSizeChanged: DockWindowAnimationTargetService.schedulePublish()

    // Reserve the background's outer slot for every app icon. Only the active
    // window paints it; reserving the slot prevents focus changes from moving
    // the surrounding icons.
    width:  iconSlotWidth
    height: resolvedSlotThickness
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined

    // ═══════════════════════════════════════════════════════════
    // Scale model
    // ═══════════════════════════════════════════════════════════
    // Distance-based magnification. The Item's width/height remain the fixed
    // layout slot; only its visual transform changes. An explicit user value
    // (dock settings) turns it on in every style, so the sliders work on the
    // taskbar-like styles too; otherwise the active style decides.
    readonly property bool _usesDistanceMagnification:
        (AppearanceTokens.dock.magnificationEnabled
            || ConfigService.hoverScale !== null)
        && magnificationRoot !== null
    readonly property bool _distanceMagnificationEnabled:
        _usesDistanceMagnification
        && magnificationPointer.x > -9999
        && magnificationPointer.y > -9999
    // Stable slot centre in the magnification root's coordinates, mapped from
    // the layout parent and never from the icon, so nothing derived from it can
    // read the hover transform it drives. Mapping the icon itself would fold in
    // its own lift/scale. On today's Dock the two happen to agree on the
    // influence axis -- a side Dock rotates its row, so the local lift lands on
    // the axis the influence ignores -- so this is not a behaviour change; it
    // makes the independence explicit rather than accidental, and lets the
    // hover test below share one definition of "the slot".
    function _slotCentreInRoot() {
        const slotParent = icon.parent
        const cx = icon.x + icon.width / 2
        const cy = icon.y + icon.height / 2
        return slotParent
            ? slotParent.mapToItem(magnificationRoot, cx, cy)
            : icon.mapToItem(magnificationRoot, cx, cy)
    }
    readonly property real _magnificationInfluence: {
        if (_usesSharedMagnification || !_distanceMagnificationEnabled || !visible)
            return 0.0
        const center = icon._slotCentreInRoot()
        // 影响核在「容器中心相对坐标」里比较指针与槽位中心。dock 加宽是
        // 对称的：槽位的根坐标与容器宽度各平移 ΔW/2、互相抵消，指针的根
        // 坐标同样抵消——于是影响与 dock 宽度无关。用根坐标直接
        // 比较会形成「加宽→图标平移→影响重算→让位→再加宽」的反馈环：
        // 放大峰值调到 2.0 后环路增益过 1，进入 ±2 设备像素的极限环振荡
        //（玻璃边缘 809↔811 实测），这就是用户把量程翻倍后看到的抽搐。
        const axis = vertical ? magnificationRoot.height / 2
                              : magnificationRoot.width / 2
        const iconAxis = (vertical ? center.y : center.x) - axis
        const pointerAxis = (vertical ? magnificationPointer.y
                                      : magnificationPointer.x) - axis
        const radius = Math.max(icon.iconSize * 2.0,
            AppearanceTokens.dock.magnificationRadius)
        if (!Number.isFinite(iconAxis) || !Number.isFinite(pointerAxis)
                || radius <= 0)
            return 0.0
        // The kernel holds its peak across the icon's own slot before it starts
        // to decay. Without the plateau the scale peaks only at the exact slot
        // centre, so sliding the pointer along the row makes every icon breathe
        // as the pointer crosses centres and gaps. Half the slot keeps one icon
        // at full scale across its span while the gaps stay a uniform ~1% dip.
        const plateau = Math.min(icon.iconSlotSize / 2, radius * 0.6)
        const normalized = Math.max(0.0, Math.min(1.0,
            1.0 - Math.max(0.0, Math.abs(iconAxis - pointerAxis) - plateau)
                / Math.max(1.0, radius - plateau)))
        return normalized * normalized * (3.0 - 2.0 * normalized)
    }
    // Animate one normalized value, not the resulting scale and pixel offset
    // independently. SpringAnimation integrates at 16 ms intervals even on a
    // faster display, and its default epsilon stops these two units at different
    // times. FrameAnimation follows the render cadence and sleeps once settled.
    property real _magnificationProgress: 0
    readonly property bool _usesSharedMagnification: _usesDistanceMagnification
        && typeof magnificationRoot.magnificationFor === "function"
    readonly property real magnificationProgress: _usesSharedMagnification
        ? magnificationRoot.magnificationFor(icon) : _magnificationProgress
    readonly property real spreadMagnificationProgress: magnificationProgress
    readonly property bool _magnificationAnimating: !_usesSharedMagnification
        && _magnificationProgress !== _magnificationInfluence
    FrameAnimation {
        running: icon._magnificationAnimating
        onTriggered: {
            icon._magnificationProgress = Magnification.advance(
                icon._magnificationProgress, icon._magnificationInfluence,
                frameTime, DockAnimation.magnificationResponseSeconds,
                DockAnimation.magnificationEpsilon)
        }
    }
    readonly property real _magnificationScale:
        1.0 + magnificationProgress
            * (ConfigService.effectiveHoverScale - 1.0)
    // Continuous (sub-pixel) lift: rounding this to whole pixels would quantise
    // the small magnification lift into a couple of visible steps.
    readonly property real _magnificationLift:
        -(icon.iconSize
            * ConfigService.effectiveHoverLift
            * magnificationProgress)
    // The distance curve already includes the hovered icon. Keep the original
    // one-icon fallback for hosts without a shared pointer.
    property real _hoverScale:
        !_usesDistanceMagnification && _hovering
            ? ConfigService.effectiveHoverScale : 1.0
    // Only isolated/non-fisheye hosts use binary hover feedback. Adding it to
    // the distance curve introduces a several-pixel jump at every slot edge.
    // Keep it disabled even during pointer exit, while the fisheye settles.
    property real _hoverLift: !_usesDistanceMagnification
        && _hovering && !showActiveBackground
        && ConfigService.effectiveHoverLift > 0
        ? -Math.max(2, Math.round(iconSize
            * ConfigService.effectiveHoverLift)) : 0
    readonly property bool _launching: appId.length > 0
        && DockLaunchService.isLaunching(AppIdentityService.canonicalId(appId))
    property real _launchPhase: 0
    property bool _launchBouncing: false
    property real _landingProgress: 1
    property real _landingStartLift: 0
    readonly property bool _launchAnimationAllowed: !AppTheme.reduceMotion
        && visible && !editMode && !isDragging
        && (!magnificationRoot || magnificationRoot.launchAnimationVisible !== false)
    readonly property real _launchLift: _launchBouncing && _launchAnimationAllowed
        ? (_landingProgress < 1
            ? _landingStartLift * Math.pow(1 - _landingProgress, 2)
            : -iconSize * DockAnimation.launchBounceHeightRatio
                * Magnification.launchBounce(_launchPhase)) : 0
    function synchronizeLaunchAnimation() {
        if (!_launchAnimationAllowed) {
            _launchBouncing = false
            _launchPhase = 0
            _landingProgress = 1
            _landingStartLift = 0
        } else if (_launching) {
            _landingProgress = 1
            _launchPhase = 0
            _launchBouncing = true
        } else if (_launchBouncing && _landingProgress === 1) {
            _landingStartLift = _launchLift
            _landingProgress = 0
        }
    }
    on_LaunchingChanged: synchronizeLaunchAnimation()
    on_LaunchAnimationAllowedChanged: synchronizeLaunchAnimation()
    FrameAnimation {
        running: icon._launchBouncing && icon._launchAnimationAllowed
        onTriggered: {
            if (!icon._launching) {
                icon._landingProgress = Math.min(1, icon._landingProgress
                    + frameTime / DockAnimation.launchLandingSeconds)
                if (icon._landingProgress === 1) {
                    icon._launchPhase = 0
                    icon._launchBouncing = false
                }
            } else {
                icon._launchPhase = (icon._launchPhase
                    + frameTime / DockAnimation.launchBounceSeconds) % 1
            }
        }
    }
    property real _attentionScale: 1.0
    property real _attentionLift: 0
    property real _attentionGlow: 0
    scale: _hoverScale * _magnificationScale * _attentionScale
    // The icon artwork is cached in `iconRenderer`/`GlassText` below instead of
    // on this whole item: an offscreen texture is sized to the item's bounds
    // and clips overflow, which would hide the running/status indicators
    // that deliberately extend past the icon edge.
    readonly property real _hoverDirection: vertical && dockEdge === "right" ? -1 : 1
    transform: Translate {
        onYChanged: icon.updateOwnNameGeometry()
        // Grow towards the workspace: cancel the downward half of a
        // centre-origin scale before adding the configured hover lift.
        y: icon._hoverDirection * (icon._attentionLift + icon._launchLift) + icon._hoverDirection
            * (icon._hoverLift + icon._magnificationLift
                - icon.height / 2 * (icon._hoverScale * icon._magnificationScale - 1))
        // The magnified row spreads so neighbours are never covered (see
        // DockContainer's hover spread); the compensation term cancels the
        // row's re-centring while the container grows.
        x: (icon.magnificationRoot && icon.magnificationRoot.spreadFor)
            ? icon.magnificationRoot.spreadFor(icon) : 0
    }

    function acknowledgeAttention() {
        _attentionScale = 1.0
        _attentionLift = 0
        _attentionGlow = 0
        attentionPulse.restart()
    }
    SequentialAnimation {
        id: attentionPulse
        ParallelAnimation {
            // motion-exception: Attention pulse keeps its coupled lift, glow and elastic return.
            NumberAnimation { target: icon; property: "_attentionScale"; to: 1.18; duration: 115; easing.type: Easing.OutCubic }
            // motion-exception: Attention pulse keeps its coupled lift, glow and elastic return.
            NumberAnimation { target: icon; property: "_attentionLift"; to: -6; duration: 115; easing.type: Easing.OutCubic }
            // motion-exception: Attention pulse keeps its coupled lift, glow and elastic return.
            NumberAnimation { target: icon; property: "_attentionGlow"; to: 1.0; duration: 115; easing.type: Easing.OutCubic }
        }
        ParallelAnimation {
            // motion-exception: Attention pulse keeps its coupled lift, glow and elastic return.
            NumberAnimation { target: icon; property: "_attentionScale"; to: 1.0; duration: 210; easing.type: Easing.OutBack }
            // motion-exception: Attention pulse keeps its coupled lift, glow and elastic return.
            NumberAnimation { target: icon; property: "_attentionLift"; to: 0; duration: 210; easing.type: Easing.OutBounce }
            // motion-exception: Attention pulse keeps its coupled lift, glow and elastic return.
            NumberAnimation { target: icon; property: "_attentionGlow"; to: 0; duration: 210; easing.type: Easing.OutCubic }
        }
    }

    // ── Hover animation ──
    // The shared container resolves one hover owner from its frame snapshot.
    // Labels, highlights and preview dwell use that same owner; the resting
    // vertical band remains valid while the artwork lifts out of it.
    // Isolated hosts keep their pointer/MouseArea fallback below.
    readonly property bool _hovering: {
        if (!icon.interactive || !icon.visible)
            return false
        if (_usesSharedMagnification)
            return magnificationRoot.hoverFor(icon)
        if (magnificationRoot === null || magnificationPointer.x < -9999
                || magnificationPointer.y < -9999)
            // No container pointer to test against. This path does read the
            // item's own transform, which is acceptable here because a host that
            // publishes no pointer is not running the hover magnification.
            return _mouseArea.containsMouse
        const centre = icon._slotCentreInRoot()
        return Math.abs(centre.x - magnificationPointer.x) <= icon.width / 2
            && Math.abs(centre.y - magnificationPointer.y) <= icon.height / 2
    }
    readonly property var _appWindows: {
        WindowService.revision
        if (icon.windowId) {
            const win = WindowService.windowById(icon.windowId)
            return win ? [win] : []
        }
        if (icon.appId)
            return WindowService.windowsForApp(icon.appId)
        return []
    }
    readonly property bool _hasWindows: _appWindows.length > 0
    readonly property string _previewWindowId: _hasWindows ? _appWindows[0].windowId : (icon.windowId || "")

    // Keep the legacy single-icon affordance for hosts without a shared
    // pointer. Do not re-animate composed transforms: fisheye and attention
    // already have their own animation clocks.
    Behavior on _hoverScale {
        SpringAnimation {
            spring: DockAnimation.iconSpring
            damping: DockAnimation.iconDamping
            mass: DockAnimation.iconMass
        }
    }
    Behavior on _hoverLift {
        SpringAnimation {
            spring: DockAnimation.iconSpring
            damping: DockAnimation.iconDamping
            mass: DockAnimation.iconMass
        }
    }

    // Lazily instantiated popups. Creating a PopupWindow allocates a real
    // QWindow (and its scene-graph resources) even when never shown, so the
    // context menu and window preview only exist after the first request.
    property var _contextMenuInstance: null
    property var _previewInstance: null
    property Component _contextMenuComponent: Component {
        ContextMenu {
            capsuleReveal: true
            property bool hasBeenVisible: false
            anchorItem: icon
            position: ConfigService.position
            baseColor: ThemeService.backgroundColor
            foregroundColor: ThemeService.foregroundColor
            onAboutToShow: hasBeenVisible = true
            onAboutToHide: {
                if (hasBeenVisible) {
                    hasBeenVisible = false
                    if (DockModelService.activeContextMenu === this)
                        DockModelService.activeContextMenu = null
                    DockModelService.releaseDockPopup(this)
                }
            }
            onAction: function(name) {
                if (AppActionService.runActionItem(icon.appId, name))
                    return
                switch (name) {
                case "open":
                    DockModelService.activateApp(icon.appId)
                    break
                case "new_window":
                    DockModelService.launchNewWindow(icon.appId)
                    break
                case "close_all":
                    const wins = WindowService.windowsForApp(icon.appId)
                    for (let i = 0; i < wins.length; i++)
                        WindowService.closeWindow(wins[i].windowId)
                    break
                case "unpin":
                    AppActionService.unpin(icon.appId)
                    break
                case "activate":
                    DockModelService.activateWindow(icon.windowId)
                    break
                case "minimize":
                    DockModelService.minimizeWindow(icon.windowId)
                    break
                case "close":
                    DockModelService.closeWindow(icon.windowId)
                    break
                case "pin":
                    AppActionService.pin(icon.appId)
                    break
                case "add_separator":
                    // Let the menu finish dispatch before rebuilding its owning icon.
                    Qt.callLater(DockModelService.addSeparatorAfter, icon.appId)
                    break
                }
            }
        }
    }
    Connections {
        target: icon.preview
        function onPointerInsideChanged() {
            if (icon.preview.pointerInside) {
                previewCloseDelay.stop()
                icon.preview.cancelClosing()
            } else if (!icon._hovering) {
                previewCloseDelay.restart()
            }
        }
        function onActivateRequested() {
            DockModelService.activateWindow(icon.preview.windowId)
            DockModelService.setDockPopupVisible(icon.preview, false)
        }
        function onVisibleChanged() {
            if (!icon.preview.visible)
                DockModelService.releaseDockPopup(icon.preview)
        }
    }
    function ensureContextMenuLoaded() {
        if (!_contextMenuInstance)
            _contextMenuInstance = _contextMenuComponent.createObject(icon)
        return _contextMenuInstance
    }
    function ensurePreviewLoaded() {
        if (_previewInstance) return _previewInstance
        // An inline Component resolves PanelWindow even before createObject.
        // Only a host opening a preview needs a layer-shell backend.
        const component = Qt.createComponent("DockWindowPreview.qml", Component.PreferSynchronous)
        if (component.status !== Component.Ready) {
            console.warn("[DockIcon] Cannot load window preview", component.errorString())
            return null
        }
        _previewInstance = component.createObject(icon, {
            anchorItem: icon,
            dockEdge: Qt.binding(() => icon.dockEdge)
        })
        return _previewInstance
    }
    readonly property var contextMenu: _contextMenuInstance
    readonly property var preview: _previewInstance

    function openWindowPreview() {
        if (!icon._hovering || !icon._hasWindows || icon.editMode
                || DockModelService.activeContextMenu) return
        const p = ensurePreviewLoaded()
        if (!p) return
        p.appId = icon.appId
        p.windowId = icon._previewWindowId
        p.appName = icon.displayName
        p.windows = icon._appWindows
        DockModelService.openDockPopup(p)
    }
    property int previewDwellDelay: DockAnimation.windowPreviewDelay
    Timer {
        id: previewDelay
        // Short, deliberate dwell so a real hover feels immediate without
        // opening previews during a quick pointer pass.
        interval: icon.previewDwellDelay
        repeat: false
        onTriggered: {
            icon.openWindowPreview()
        }
    }

    // The preview is a separate Wayland surface. Leave a comfortable hand-off window
    // after the pointer exits the icon so it can cross the anchor gap and enter
    // the preview smoothly without premature dismissal.
    Timer {
        id: previewCloseDelay
        interval: DockAnimation.windowPreviewCloseDelay
        repeat: false
        onTriggered: {
            if (!icon._hovering && !(icon.preview && icon.preview.pointerInside))
                DockModelService.setDockPopupVisible(icon.preview, false)
        }
    }

    // Dwell and cancellation must use the same transformed hover state as
    // the highlight; a layout MouseArea edge can move during magnification.
    on_HoveringChanged: {
        if (_hovering) {
            previewCloseDelay.stop()
            if (_previewWindowId && !editMode && !DockModelService.activeContextMenu) {
                if (icon.preview && icon.preview.visible) {
                    previewDelay.stop()
                    icon.openWindowPreview()
                } else {
                    const active = DockModelService.activeDockPopup
                    previewDwellDelay = active && active.isWindowPreview && active.visible
                        ? DockAnimation.windowPreviewSwitchDelay : DockAnimation.windowPreviewDelay
                    if (!previewDelay.running) previewDelay.start()
                }
            }
        } else {
            previewDelay.stop()
            previewCloseDelay.restart()
        }
    }

    // The Dock owns one label in its existing surface. Delegates expose only
    // eligibility; no popup windows or continuously running label drivers.
    readonly property bool dockNameEligible: visible && interactive && !isDragging
        && displayName.trim().length > 0 && !editMode
        && !(preview && preview.visible)
        && !DockModelService.activeContextMenu
    function updateDockName() {
        if (magnificationRoot && typeof magnificationRoot.updateNameLabel === "function")
            magnificationRoot.updateNameLabel()
    }
    function updateOwnNameGeometry() {
        // Run after the visual translation changes. Moving an icon does not
        // require rescanning ownership for every other icon in the Dock.
        const label = magnificationRoot ? magnificationRoot.nameLabel : null
        if (label && label.targetIcon === icon)
            label.updateGeometry()
    }
    onDockNameEligibleChanged: updateDockName()
    // The host owns the shared name label when it exposes updateNameLabel —
    // the same test updateDockName() already relies on. Magnification is the
    // wrong signal for this decision: styles without distance magnification
    // (material/windows12) still own a label, and gating the fallback popup on
    // magnification made both surfaces show at once (double tooltip).
    readonly property bool _dockOwnsNameLabel: magnificationRoot !== null
        && typeof magnificationRoot.updateNameLabel === "function"
    // Non-Dock hosts retain the existing lazy popup fallback. The shared Dock
    // never constructs this separate surface or uses its dwell timer.
    Loader {
        active: !icon._dockOwnsNameLabel && icon._hovering && icon.dockNameEligible
            && !icon._hasWindows && !icon.isRunning
        sourceComponent: DockAppNameTooltip { targetIcon: icon }
    }


    // iPadOS-style edit-state wiggle. The held icon stays steady so it reads
    // as the object under direct manipulation rather than a background item.
    SequentialAnimation {
        id: editWiggle
        running: icon.visible && icon.editMode && !icon.isDragging
        loops: Animation.Infinite
        NumberAnimation {
            target: icon; property: "rotation"
            // motion-exception: Edit-mode wiggle retains its periodic cadence.
            from: -3.4; to: 3.4; duration: 105
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            target: icon; property: "rotation"
            // motion-exception: Edit-mode wiggle retains its periodic cadence.
            from: 3.4; to: -3.4; duration: 115
            easing.type: Easing.InOutSine
        }
        onRunningChanged: {
            if (!running)
                icon.rotation = 0
        }
    }

    // ═══════════════════════════════════════════════════════════
    // Icon image
    // ═══════════════════════════════════════════════════════════
    Rectangle {
        id: activeBackground
        width: icon.activePlateWidth
        height: icon.activePlateHeight
        anchors.centerIn: parent
        radius: icon.activePlateRadius
        // The active window paints a white slot; urgency paints orange-red.
        // Both are local to the icon, so the highlight always tracks its task
        // without any shared indicator or geometry tracking.
        color: icon.showActiveBackground
            ? (AppearanceTokens.dock.activeBackgroundMode === "tonal"
                ? Qt.rgba(ThemeService.accentColor.r,
                    ThemeService.accentColor.g, ThemeService.accentColor.b,
                    icon.activeBackgroundAlpha)
                : AppearanceTokens.dock.activeBackgroundMode === "subtle"
                    ? Qt.rgba(1, 1, 1, icon.activeBackgroundAlpha)
                    : Qt.rgba(1, 1, 1, icon.activeBackgroundAlpha))
            : Qt.rgba(1.0, 0.30, 0.12, icon.activeBackgroundAlpha)
        objectName: "dock-legacy-active-background"
        visible: (icon.showActiveBackground && !icon.useSharedActiveBackground
                && !icon._glassSelectionHighlight) || icon.showUrgentBackground
        z: -1
        Behavior on color {
            // motion-exception: Sub-tier hover highlight follows the physical pointer response.
            ColorAnimation { duration: DockAnimation.iconHighlightDuration; easing.type: Easing.OutCubic }
        }
    }

    DockIconHighlight {
        objectName: "dock-selection-highlight"
        // Padding/radius retain their resting on-screen clearance on hover.
        width: icon.activePlateWidth
        height: icon.activePlateHeight
        anchors.centerIn: parent
        cornerRadius: icon.activePlateRadius
        // Counter-rotate the lighting just like the artwork: "top" stays up
        // on both side Docks, while the entire plate follows the icon's lift.
        rotation: icon.vertical ? -90 : 0
        enabled: icon._glassSelectionHighlight && !icon.showUrgentBackground
            && !icon.editMode && !icon.isDragging
        // Hover alone must not light the plate -- the active task owns the
        // background. Hovering the active icon keeps its brighter rim.
        hovered: icon._hovering && icon.showActiveBackground
            && !icon.useSharedActiveBackground
        selected: icon.showActiveBackground && !icon.useSharedActiveBackground
        pressed: icon.interactive && _mouseArea.pressed
        dark: AppearanceTokens.isDarkTheme
        fadeDuration: DockAnimation.iconHighlightDuration
        pressDuration: DockAnimation.iconPressHighlightDuration
        z: -1
    }

    // External shell actions need feedback that stays visible even when the
    // Dock's internal scale transform is constrained by its layout. This ring
    // is a separate painted layer behind the icon.
    Rectangle {
        width: icon.iconSlotSize * 1.28
        height: width
        anchors.centerIn: parent
        radius: width / 2
        color: Qt.rgba(1, 1, 1, 0.72)
        opacity: icon._attentionGlow * 0.48
        scale: 0.80 + icon._attentionGlow * 0.35
        visible: opacity > 0
        z: -2
    }

    // A faint white slot gives hover a little contrast on liquid glass without
    // changing the icon's reserved geometry. Focused and urgent tasks already
    // have stronger state backgrounds, so they intentionally do not stack it.
    Rectangle {
        id: hoverHighlight
        objectName: "dock-legacy-hover-highlight"
        width: Math.max(icon.iconSize, icon.iconPaintedWidth)
        height: Math.max(icon.iconSize, icon.iconPaintedHeight)
        anchors.centerIn: parent
        radius: icon.activeBackgroundRadius
        color: Qt.rgba(1, 1, 1, 0.12)
        opacity: icon._hovering && !icon.showActiveBackground
            && !icon.showUrgentBackground ? 1.0 : 0.0
        visible: !icon._glassSelectionHighlight && opacity > 0.0
        z: -1

        Behavior on opacity {
            NumberAnimation {
                duration: DockAnimation.iconHoverDuration
                easing.type: DockAnimation.iconHoverEasing
            }
        }
    }

    // A brief brightening on press gives tactile feedback without any
    // geometry work: pure opacity on the already-cached icon layer. The
    // fade uses directional semantics — decelerate on press, accelerate on
    // release — so the feedback reads as push in / relax out.
    Rectangle {
        id: pressHighlight
        width: icon.iconSize
        height: icon.iconSize
        anchors.centerIn: parent
        radius: icon.activeBackgroundRadius
        color: Qt.rgba(1, 1, 1, 0.12)
        opacity: 0.0
        visible: !icon._glassSelectionHighlight && opacity > 0.0
        z: -1
    }
    NumberAnimation {
        id: pressFadeIn
        target: pressHighlight
        property: "opacity"
        to: 1.0
        duration: DockAnimation.iconPressHighlightDuration
        easing.type: DockAnimation.elementEnterEasing
    }
    NumberAnimation {
        id: pressFadeOut
        target: pressHighlight
        property: "opacity"
        to: 0.0
        duration: DockAnimation.iconPressHighlightDuration
        easing.type: Easing.InCubic // motion-exception: 45ms press-highlight release retains its original response.
    }
    function setPressFeedback(pressed) {
        pressFadeIn.stop()
        pressFadeOut.stop()
        if (icon._glassSelectionHighlight) {
            // The glass plate already animates MouseArea.pressed. Do not run
            // a second, invisible legacy animation for the same input.
            pressHighlight.opacity = 0
        } else if (pressed) {
            pressFadeIn.restart()
        } else {
            pressFadeOut.restart()
        }
    }

    Loader {
        id: iconRenderer
        width: icon.iconSize
        height: icon.iconSize
        anchors.centerIn: parent
        active: icon._iconRendererActive
        sourceComponent: Component {
            AppIcon {
                width: icon.iconSize
                height: icon.iconSize
                source: icon.iconSource || ""
                // A newly opened window has no previous Dock texture to retain.
                asynchronous: false
                rotation: icon.vertical ? -90 : 0
                transformOrigin: Item.Center
                // Flattening to an FBO is only needed while the monochrome
                // shader path is active; color mode draws the icon directly.
                layer.enabled: IconAppearanceService.mode !== "color"
                layer.smooth: true
                opacityMultiplier: IconAppearanceService.mode === "color"
                    ? 1.0 : IconAppearanceService.opacity
                saturation: IconAppearanceService.saturation
                tintEnabled: IconAppearanceService.tintEnabled
                tintColor: IconAppearanceService.tintColor
            }
        }
    }

    Rectangle {
        width: Math.max(5, Math.round(icon.iconSize * 0.15))
        height: width
        anchors { right: parent.right; top: parent.top; rightMargin: 2; topMargin: 2 }
        radius: width / 2
        color: Qt.rgba(1, 1, 1, 0.88)
        border { width: 1; color: Qt.rgba(0, 0, 0, 0.48) }
        opacity: icon.statusBadge ? 1 : 0
        visible: opacity > 0.01
        z: 2
        Behavior on opacity {
            NumberAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve }
        }
    }

    Rectangle {
        id: attentionBadge
        objectName: "dock-notification-badge"
        readonly property bool hasCount: icon.notificationCount > 0
        readonly property real badgeHeight: hasCount
            ? Math.max(16, Math.round(icon.iconSize * 0.36))
            : Math.max(8, Math.round(icon.iconSize * 0.2))
        width: hasCount
            ? Math.max(badgeHeight,
                badgeText.implicitWidth + Math.round(badgeHeight * 0.55))
            : badgeHeight
        height: badgeHeight
        radius: badgeHeight / 2
        anchors { right: iconRenderer.right; top: iconRenderer.top }
        anchors.rightMargin: hasCount ? -Math.round(icon.iconSize * 0.06) : 0
        anchors.topMargin: hasCount ? -Math.round(icon.iconSize * 0.06) : 0
        rotation: icon.vertical ? -90 : 0
        transformOrigin: Item.Center
        color: "#ff3b30"
        border.width: 0
        // Activity badges only describe live tasks. A pinned app with no
        // windows is a launcher entry; a badge there suggests content that is
        // already open, while clicking would just start a new window.
        opacity: ConfigService.showNotificationBadges
            && icon.isRunning && (hasCount || icon.isUrgent)
            && !icon.editMode ? 1 : 0
        scale: opacity > 0 ? 1 : 0
        visible: opacity > 0.01
        z: 3
        // motion-exception: Badge fade remains coupled to its OutBack inflation.
        Behavior on opacity { NumberAnimation { duration: 140 } }
        Behavior on scale {
            // motion-exception: Badge fade remains coupled to its OutBack inflation.
            NumberAnimation { duration: 160; easing.type: Easing.OutBack }
        }

        Text {
            id: badgeText
            anchors.centerIn: parent
            visible: attentionBadge.hasCount
            text: icon.notificationCount > 99
                ? "99+" : String(icon.notificationCount)
            color: "white"
            renderType: Text.NativeRendering
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font {
                family: AppearanceTokens.typography.displayFamily
                pixelSize: Math.max(8,
                    Math.round(attentionBadge.badgeHeight * 0.52))
                weight: Font.Bold
            }
        }
    }

    // Keep the dots inside the existing indicator slot. In particular, the
    // side Dock rotates this item with the row, so an unbounded window-count
    // strip would protrude past the icon edge.
    Item {
        id: runningIndicator
        readonly property int dotCount: Math.min(3,
            Math.max(1, icon.windowCount))
        readonly property real dotSize: dotCount >= 3 ? 4 : 5
        readonly property real dotSpacing: 2
        width: icon.dotIndicator
            ? dotCount * dotSize + (dotCount - 1) * dotSpacing
            : icon.runningIndicatorWidth
        height: icon.runningIndicatorHeight
        opacity: icon.isRunning ? 1 : 0
        visible: opacity > 0.01
        z: 2
        anchors.horizontalCenter: iconRenderer.horizontalCenter
        // Inside a content frame the marker sits in the screen-edge inset band,
        // outside the icon item, with its outer edge on the surface edge.
        // Standalone hosts keep the artwork-edge gap.
        anchors.top: icon.vertical && icon.dockEdge === "right"
            ? undefined
            : (icon._slotIndicator ? parent.bottom : iconRenderer.bottom)
        anchors.bottom: icon.vertical && icon.dockEdge === "right"
            ? (icon._slotIndicator ? parent.top : iconRenderer.top)
            : undefined
        anchors.topMargin: icon._slotIndicator
            ? icon._indicatorBand - icon.runningIndicatorHeight
            : icon.runningIndicatorGap
        anchors.bottomMargin: icon._slotIndicator
            ? icon._indicatorBand - icon.runningIndicatorHeight
            : icon.runningIndicatorGap
        transform: Translate { y: icon._indicatorDrift }

        Behavior on opacity {
            NumberAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve }
        }

        Row {
            anchors.centerIn: parent
            spacing: runningIndicator.dotSpacing
            visible: icon.dotIndicator
            Repeater {
                model: runningIndicator.dotCount
                delegate: Rectangle {
                    required property int index
                    width: runningIndicator.dotSize
                    height: width
                    radius: width / 2
                    color: Qt.rgba(ThemeService.foregroundColor.r,
                        ThemeService.foregroundColor.g,
                        ThemeService.foregroundColor.b, 0.95)
                    Behavior on color {
                        enabled: runningIndicator.opacity > 0.01
                        // motion-exception: Running-indicator color follows the sub-tier hover highlight.
                        ColorAnimation { duration: DockAnimation.iconHighlightDuration; easing.type: Easing.OutCubic }
                    }
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            visible: !icon.dotIndicator
            radius: width / 2
            color: ThemeService.accentColor
            Behavior on color {
                enabled: visible
                // motion-exception: Running-indicator color follows the sub-tier hover highlight.
                ColorAnimation { duration: DockAnimation.iconHighlightDuration; easing.type: Easing.OutCubic }
            }
        }
    }

    // The active/hover-style background already communicates the focused
    // running app, so no separate running marker is painted.

    // ═══════════════════════════════════════════════════════════
    // Interaction
    // ═══════════════════════════════════════════════════════════
    MouseArea {
        id: _mouseArea
        anchors.fill: parent
        enabled: icon.interactive
        hoverEnabled: true
        // Middle-click is only an application gesture. Hosts enable it only
        // after resolving a desktop entry, so the launcher, trash and
        // unresolved window tasks leave the middle button untouched. appId
        // remains a second, fail-closed gate for a misconfigured host.
        acceptedButtons: ((icon.showContextMenu || icon.customContextMenu)
            ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton)
            | (icon.newWindowEnabled && icon.appId.length > 0
                ? Qt.MiddleButton : Qt.NoButton)
        // Never resist pointer stealing: a deliberate drag must let the
        // pinned delegate's DragHandler take the grab and reorder directly
        // (macOS-style), not only after a long press enters edit mode. Plain
        // clicks still complete here because the handler only steals after
        // its drag threshold, which cancels this MouseArea instead of
        // emitting clicked.
        preventStealing: false
        cursorShape: Qt.PointingHandCursor
        onPressed: {
            icon._heldForEdit = false
            if (icon.dismissAppLauncherOnInteraction && AppLauncherService.open)
                AppLauncherService.hide()
            icon.setPressFeedback(true)
        }
        onReleased: icon.setPressFeedback(false)
        onCanceled: icon.setPressFeedback(false)
        onPressAndHold: function(mouse) {
            // The middle button is a new-window gesture, not an edit hold.
            // Rejecting the composed press-and-hold event clears Qt's
            // long-press latch, so the release still emits clicked and the
            // window opens instead of the gesture silently vanishing. The
            // other buttons keep the hold behavior they had before the middle
            // button was accepted.
            if (mouse.button === Qt.MiddleButton) {
                mouse.accepted = false
                return
            }
            if (!icon.allowEdit)
                return
            // Entering edit mode steals the pointer for reordering; the press
            // feedback should not linger while the icon wiggles.
            icon.setPressFeedback(false)
            icon._heldForEdit = true
            icon.requestEdit()
        }
        onClicked: function(mouse) {
            // Dock editing is spatial manipulation, not app activation. The
            // hold that started editing must not immediately end it, but any
            // later plain tap on a dock icon finishes the session.
            if (icon.editMode) {
                if (!icon._heldForEdit)
                    icon.requestEditExit()
                return
            }
            if (mouse.button === Qt.MiddleButton) {
                // Launching another instance is not an activation toggle: the
                // current window keeps focus until the new one maps. The host
                // decides what the action means for its tile and only enables
                // it when the app identity resolved to a real desktop entry.
                if (icon.newWindowEnabled && icon.appId.length > 0)
                    icon.newWindowRequested()
                return
            }
            if (mouse.button === Qt.RightButton) {
                if (icon.customContextMenu) {
                    icon.contextRequested()
                    return
                }
                // A delayed preview may already be armed from pointer entry.
                // Right-click is a distinct interaction and must own the
                // shared popup coordinator until the menu is dismissed.
                previewDelay.stop()
                const menu = ensureContextMenuLoaded()
                if (DockModelService.activeContextMenu
                        && DockModelService.activeContextMenu !== menu) {
                    if (DockModelService.activeContextMenu.visible)
                        DockModelService.dismissDockPopupImmediately(
                            DockModelService.activeContextMenu)
                    else
                        DockModelService.activeContextMenu = null
                }
                // Rebuild items from the icon's current state (window task vs
                // pinned launcher, persisted pin state), then open.
                const pinned = icon.isPinnedItem || DockModelService.isAppPinned(icon.appId)
                const addAppActions = () => {
                    for (const item of AppActionService.actionItems(icon.appId, true))
                        menu.addItem(item.icon, item.label, item.cmd)
                }
                menu.clear()
                if (icon.isWindowItem) {
                    menu.addItem("dock.menu.activate", I18n.tr("Activate window"), "activate")
                    menu.addItem("dock.menu.minimize", I18n.tr("Minimize"), "minimize")
                    menu.addItem("dock.menu.close", I18n.tr("Close window"), "close")
                    menu.addItem("dock.menu.new_window", I18n.tr("New window"), "new_window")
                    addAppActions()
                    menu.addItem(pinned ? "dock.menu.unpin" : "dock.menu.pin",
                        pinned ? I18n.tr("Unpin") : I18n.tr("Pin this app"), pinned ? "unpin" : "pin")
                } else {
                    menu.addItem("dock.menu.open", I18n.tr("Open"), "open")
                    menu.addItem("dock.menu.new_window", I18n.tr("New window"), "new_window")
                    addAppActions()
                    menu.addItem(pinned ? "dock.menu.unpin" : "dock.menu.pin",
                        pinned ? I18n.tr("Unpin") : I18n.tr("Pin this app"), pinned ? "unpin" : "pin")
                    if (icon.isPinnedItem
                            && DockModelService.canAddSeparatorAfter(icon.appId))
                        menu.addItem("dock.menu.separator.add",
                            I18n.tr("Add separator to the right"), "add_separator")
                    if (icon.isRunning)
                        menu.addItem("dock.menu.close_all", I18n.tr("Close all windows"), "close_all")
                }
                DockModelService.activeContextMenu = menu
                DockModelService.openDockPopup(menu)
            } else if (!icon._heldForEdit) {
                icon.activate()
            }
        }

    }

}
