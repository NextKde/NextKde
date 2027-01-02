import QtQuick
import Quickshell
import "../../../shared/qml/i18n"
import "./AdaptiveMath.mjs" as AdaptiveMath
import qs.desktop
import qs.desktop.modules.applauncher
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import qs.desktop.modules.platform
import "../../../Kos/Ui"
import "DockMagnification.mjs" as Magnification
import "DockInfoCardOrder.mjs" as DockInfoCardOrder

// ────────────────────────────────────────────────────────────────
// DockContainer — Adaptive layout engine.
//
// Calls AdaptiveMath.computeLayout(...) reactively whenever
// model counts or screen dimensions change.  Derives iconSize,
// dockHeight, dockWidth, and all spacing values.  Hosts the
// horizontal Row of three sections: pinned | windows | music.
//
// Animation Behaviors on computed dimensions ensure smooth
// transitions when the dock resizes.
// ────────────────────────────────────────────────────────────────

Item {
    id: container

    // DockWindow chooses the target output. Never infer it from
    // Quickshell.screens[0]: on a multi-monitor setup the Dock may be on a
    // different output with a different width.
    property var targetScreen: null
    property real surfaceOriginX: 0
    property real surfaceOriginY: 0
    property Component leadingAccessory: null
    property Component trailingAccessory: null
    property bool clockInInfoCarousel: false

    readonly property bool statusCollectionExpanded: trailingAccessoryLoader.item?.collectionExpanded ?? false
    readonly property bool statusDragActive: trailingAccessoryLoader.item?.statusDragActive ?? false
    readonly property bool accessoryInteractionActive: trailingAccessoryLoader.item?.keepBarOpen ?? false

    function matchesActiveScreen() {
        if (!ScreenLifecycle.activeScreen)
            return true
        if (container.targetScreen === ScreenLifecycle.activeScreen)
            return true
        const ownName = String(container.targetScreen?.name ?? "")
        const activeName = String(ScreenLifecycle.activeScreen?.name ?? "")
        return ownName.length > 0 && ownName === activeName
    }

    function closeStatusCollectionOutside(x, y) {
        trailingAccessoryLoader.item?.closeCollectionOutside(x, y)
    }

    // New-window launches share the activation boundary: sorting must not
    // spawn instances. Window tiles do not carry the pinned edit state
    // themselves, so this checks the container session for every host.
    function launchNewWindowFor(appId) {
        if (container.isEditing) {
            container.editMode = false
            return
        }
        DockModelService.launchNewWindow(appId)
    }

    // ═══════════════════════════════════════════════════════════
    // Inputs (from services / parent)
    // ═══════════════════════════════════════════════════════════
    // Visible shell controls take layout slots, but never enter the app pin model.
    readonly property int pinnedCount: DockModelService.pinnedCount
        + (ConfigService.showLauncher ? 1 : 0)
        + (ConfigService.showTrash ? 1 : 0)
    readonly property int windowCount: DockModelService.windowCount
    function infoCardSelected(id) {
        return ConfigService.infoCardOrder.indexOf(id) >= 0
    }
    // Every Dock information card is an installed package that declares
    // containers: ["dock"]. A card is keyed by `dockCardId` (default: entry id)
    // so its macOS and Material entries share one slot in the saved order.
    readonly property var dockPackages: {
        const _crashRev = WidgetCrashGuard.revision
        const _style = WidgetRegistry.activePackageStyle
        const seen = Object.create(null)
        const out = []
        for (const entry of (WidgetPackageService.packages ?? [])) {
            if (!WidgetRegistry.canExecute(entry)
                    || !WidgetRegistry.matchesActiveStyle(entry)
                    || WidgetCrashGuard.isBlocked(entry.id, entry.revision)
                    || !DockInfoCardOrder.supportsContainer(entry, "dock"))
                continue
            const cardId = DockInfoCardOrder.cardIdOf(entry)
            if (seen[cardId])
                continue
            seen[cardId] = true
            out.push(entry)
        }
        return out
    }
    readonly property var activeDockPackages:
        dockPackages.filter(pkg => infoCardSelected(DockInfoCardOrder.cardIdOf(pkg)))
    readonly property var hiddenInfoCards: vertical
        ? (verticalInfoCarousel ? verticalInfoCarousel.hiddenCards : ({}))
        : (horizontalInfoCarousel ? horizontalInfoCarousel.hiddenCards : ({}))
    readonly property var visibleDockPackages:
        activeDockPackages.filter(pkg => !hiddenInfoCards[DockInfoCardOrder.cardIdOf(pkg)])
    readonly property bool hasAvailableInfo: visibleDockPackages.length > 0
    readonly property int screenWidth: targetScreen?.width
        ?? Quickshell.screens[0]?.width ?? 1920
    readonly property int screenHeight: targetScreen?.height
        ?? Quickshell.screens[0]?.height ?? 1080
    readonly property bool barIntegratedWithDock:
        AppearanceConfigService.barIntegratedWithDock
    readonly property real reservedBarHeight: barIntegratedWithDock
        ? 0 : ConfigService.barHeight
    // A fused side Dock gets the full output height because the standalone
    // top Bar and its exclusive strip are disabled too.
    // Surface style and content distribution are independent. A taskbar
    // always fills its edge; relaxed content also asks a floating surface for
    // the available length, but keeps proportional insets and rounded glass.
    readonly property bool stretched: ConfigService.dockStyle === "taskbar"
    readonly property bool relaxed: ConfigService.contentStyle === "relaxed"
    readonly property bool fillsAvailableLength: stretched || relaxed
    readonly property real floatingSpreadInset: !stretched && relaxed
        ? Math.max(4, Math.round(baseHeight * 0.12)) : 0
    readonly property int availableLength: (vertical
        ? screenHeight - reservedBarHeight
        : screenWidth) - Math.round(floatingSpreadInset * 2)
    readonly property real baseHeight: ConfigService.baseHeight
    // Shape proportions come from the selected shell style. The macOS token
    // values equal the previous Dock defaults, preserving the upgrade baseline.
    // User-owned height/position/visibility remain in DockConfigService.
    readonly property var proportions: ({
        activeRadiusRatio: AppearanceTokens.dock.activeRadiusRatio,
        surfaceRadiusRatio: stretched ? 0 : AppearanceTokens.dock.radiusRatio,
        spacing: AppearanceTokens.dock.itemSpacingRatio,
        divmargin: AppearanceTokens.dock.dividerMarginRatio,
    })
    // Side docks (left/right) stack icons vertically instead of horizontally.
    readonly property bool vertical: ConfigService.position === "left"
        || ConfigService.position === "right"
    readonly property int accessoryCount:
        (leadingAccessoryLoader.active ? 1 : 0)
        + (trailingAccessoryLoader.active ? 1 : 0)
    readonly property bool hasCoreContent: pinnedCount + windowCount > 0 || hasInfo || sideEditButtonSize > 0
    readonly property bool leadingAccessoryDividerVisible:
        leadingAccessoryLoader.active && (hasCoreContent || trailingAccessoryLoader.active)
    readonly property bool trailingAccessoryDividerVisible:
        trailingAccessoryLoader.active && hasCoreContent
    readonly property int accessoryDividerCount:
        (leadingAccessoryDividerVisible ? 1 : 0) + (trailingAccessoryDividerVisible ? 1 : 0)
    readonly property int accessoryGapCount: Math.max(0,
        accessoryCount + accessoryDividerCount - (hasCoreContent ? 0 : 1))
    readonly property real accessoryContentWidth:
        leadingAccessoryLoader.width + trailingAccessoryLoader.width
    // Some accessories fold their content vertically when enough Dock height
    // is available. Feed their stable maximum width into the height solver so
    // that changing row count cannot create a width/height binding loop; the
    // final Dock width below still uses the accessory's actual folded width.
    readonly property real leadingAccessoryReserveWidth:
        leadingAccessoryLoader.active && leadingAccessoryLoader.item
        ? (leadingAccessoryLoader.item.layoutMaximumWidth !== undefined
            ? leadingAccessoryLoader.item.layoutMaximumWidth
            : leadingAccessoryLoader.width) : 0
    readonly property real trailingAccessoryReserveWidth:
        trailingAccessoryLoader.active && trailingAccessoryLoader.item
        ? (trailingAccessoryLoader.item.layoutMaximumWidth !== undefined
            ? trailingAccessoryLoader.item.layoutMaximumWidth
            : trailingAccessoryLoader.width) : 0
    // Reserve accessory width before solving iconSize. The extra estimate
    // covers one separator and two Row gaps per accessory; the exact value is
    // added back after AdaptiveMath returns its scale-dependent margins.
    readonly property bool luna: ConfigService.retroFinish === "xp"
    readonly property bool windowsBar: !vertical && (luna || ConfigService.retroFinish === "classic")
    readonly property bool pictureStart: windowsBar && ConfigService.showLauncher
    readonly property real startAspect: luna ? 98 / 30 : 68 / 28
    readonly property int startWidth: Math.round(startAspect * computedDockHeight)
    readonly property real estimatedAccessoryWidth:
        leadingAccessoryReserveWidth + trailingAccessoryReserveWidth
        + accessoryCount * baseHeight * 0.60
        + (pictureStart ? Math.ceil(baseHeight * (startAspect - 0.8)) : 0)
    // Probe the crowded layout with the carousel included before deciding
    // whether it is safe to show. This avoids a feedback loop where hiding the
    // carousel makes icons larger and immediately makes it reappear.
    readonly property int separatorCount: DockModelService.separatorCount
    readonly property var _infoProbeLayout: AdaptiveMath.computeLayout(
        baseHeight, pinnedCount, windowCount,
        hasAvailableInfo && !vertical,
        Math.max(baseHeight, availableLength - estimatedAccessoryWidth),
        proportions,
        vertical ? AdaptiveMath.MAX_HEIGHT_RATIO : AdaptiveMath.MAX_WIDTH_RATIO,
        infoSlotUnits,
        false,
        separatorCount
    )
    // At the 18px absolute icon floor, the cards cannot keep even compact
    // glyphs legible. Remove the carousel and its divider as one unit, which
    // also returns its four icon-widths to application tasks.
    readonly property bool hideInfoCarousel: !vertical && hasAvailableInfo
        && _infoProbeLayout.iconSize <= AdaptiveMath.MIN_ICON_SIZE
    readonly property bool hasInfo: hasAvailableInfo && !hideInfoCarousel
    // A side Dock rotates its content row. Its dedicated compact carousel
    // needs only two icon lengths, while the bottom carousel keeps four.
    readonly property bool infoExpanded: ConfigService.infoCardMode === "expanded"
    readonly property int expandedInfoUnits: {
        let total = 0
        for (const id of ConfigService.infoCardOrder) {
            const pkg = visibleDockPackages.find(item => DockInfoCardOrder.cardIdOf(item) === id)
            if (pkg)
                total += vertical ? 2 : 4
        }
        return total
    }
    readonly property int infoSlotUnits: infoExpanded
        ? expandedInfoUnits : (vertical ? 2 : 4)
    // ═══════════════════════════════════════════════════════════
    // Computed layout (re-evaluates on any input change)
    // ═══════════════════════════════════════════════════════════
    // All adaptive inputs are passed into one pure calculation. New content
    // must affect the calculation through counts/units instead of changing
    // height or spacing locally, otherwise width fitting can be bypassed.
    readonly property var _layout: AdaptiveMath.computeLayout(
        baseHeight, pinnedCount, windowCount,
        hasInfo,
        Math.max(baseHeight, availableLength - estimatedAccessoryWidth),
        proportions,
        vertical ? AdaptiveMath.MAX_HEIGHT_RATIO : AdaptiveMath.MAX_WIDTH_RATIO,
        infoSlotUnits,
        accessoryCount > 0,
        separatorCount,
        sideEditButtonSize
    )

    readonly property int computedDockHeight: _layout.dockHeight
    // The solved surface splits into a fixed inset on each long edge and the
    // content thickness every row child shares. Icons, information cards,
    // accessory hosts and divider slots all bind their cross-axis size to it.
    readonly property int contentInset: _layout.contentInset
    readonly property int contentThickness: _layout.contentThickness
    readonly property int iconSize: _layout.iconSize
    // naturalDockWidth is the width the content asks for. A taskbar or relaxed
    // layout grows to the available edge length. distributionSlack is spent
    // only by relaxed content, between apps/windows and trailing components.
    // The hover spread is added on top of restingDockWidth as a REAL width:
    // rounding it to whole pixels made the glass (and, through the centred row,
    // every icon) step by a pixel per frame while the pointer slid.
    readonly property int restingDockWidth: Math.round(_layout.dockWidth
        + accessoryContentWidth
        + (pictureStart ? startWidth - iconSize - activeBackgroundGap * 2 - edgeInset : 0)
        + accessoryDividerCount * (2 + dividerMargin * 2)
        + accessoryGapCount * itemSpacing)
    readonly property real naturalDockWidth: restingDockWidth + hoverSpreadTotal
    // The resting counterpart of computedDockWidth (no hover spread).
    readonly property int restingComputedWidth: fillsAvailableLength
        ? Math.max(restingDockWidth, availableLength)
        : restingDockWidth
    readonly property real computedDockWidth: fillsAvailableLength
        ? Math.max(naturalDockWidth, availableLength)
        : naturalDockWidth
    readonly property real distributionSlack: Math.max(0, restingComputedWidth
        - restingDockWidth)
    readonly property int itemSpacing: _layout.itemSpacing
    // End inset along the row: the unified content inset plus only the extra
    // room a rounded surface end needs.
    readonly property int edgeInset: _layout.edgeInset
    readonly property int dividerMargin: _layout.dividerMargin
    readonly property int pillRadius: Math.round(computedDockHeight
        * AppearanceTokens.dock.radiusRatio)
    // One effective radius for the outer Dock and all Stack card backgrounds.
    readonly property int surfaceRadius: stretched ? 0 : pillRadius
    // DockIcon reserves this invisible outer slot even when inactive. This
    // keeps the Row width stable while the active background appears/disappears.
    readonly property real activeBackgroundGap: _layout.activeBackgroundGap
    readonly property int iconUnits: _layout.iconUnits
    readonly property real infoUnits: _layout.infoUnits
    // Long press or starting a real drag enters the iPadOS-like edit state.
    // It ends on drop, a plain Dock-icon tap, or shortly after the pointer
    // leaves, while another direct drag can enter the state again.
    property bool editMode: false
    // This tracks only the in-progress source for reorder geometry; it must
    // not decide whether the user remains in persistent edit mode after drop.
    property var draggedPinnedLoader: null
    readonly property bool isEditing: editMode || draggedPinnedLoader !== null
    readonly property bool cardPopupsBlocked: isEditing || WindowService.xdgPopupBreaksShowingDesktop
        || (WidgetGalleryService.open && matchesActiveScreen())
    readonly property int sideEditButtonSize: vertical && editMode ? 26 : 0
    readonly property real draggedPointerX: draggedPinnedLoader
        ? draggedPinnedLoader.dragPointerX : -1

    // A stable native input parent is supplied by DockWindow. Its position
    // and bounds do not follow the expanding glass or transformed icons.
    property Item pointerInputItem: container
    property Item pointerEventRoot: container
    property bool _pointerOverApps: false
    property bool _pointerHeld: false
    readonly property bool pointerInside: _pointerHeld
        && pointerInputItem.contains(pointerInputItem.mapFromItem(null,
            _rawPointer.x, _rawPointer.y))
    readonly property point _livePointer: _dockPointerHover.point.scenePosition
    property point _lastPointer: Qt.point(-10000, -10000)
    readonly property point _rawPointer: _dockPointerHover.hovered ? _livePointer : _lastPointer
    on_LivePointerChanged: {
        if (_dockPointerHover.hovered)
            _lastPointer = _livePointer
    }
    property point magnificationPointer: Qt.point(-10000, -10000)
    property real hoverProgress: 0
    property point _rowPointer: Qt.point(-10000, -10000)
    // Reach about three neighbours on either side. Use slot pitch rather
    // than artwork size so crowded adaptive layouts retain the same reach.
    readonly property real magnificationRadius:
        (iconSize + activeBackgroundGap * 2 + itemSpacing)
        * (3 + 0.2 * Math.max(0, ConfigService.effectiveHoverScale - 1))
    readonly property bool magnificationEnabled:
        ConfigService.effectiveHoverScale > 1
        && (AppearanceTokens.dock.magnificationEnabled
            || ConfigService.hoverScale !== null)
    // Bounds use the resting Row, whose geometry excludes visual transforms.
    // Keep edge padding even at the largest configured peak scale.
    readonly property point magnificationBounds: Qt.point(
        (contentRow.width - availableLength) / 2 + edgeInset,
        (contentRow.width + availableLength) / 2 - edgeInset)
    readonly property real _hoverTarget: pointerInside && _pointerOverApps && !isEditing
        && magnificationEnabled ? 1 : 0
    property bool _hoverDirty: true
    on_RawPointerChanged: _hoverDirty = true
    onPointerInsideChanged: _hoverDirty = true
    on_SpreadStatesChanged: _hoverDirty = true
    onMagnificationRadiusChanged: _hoverDirty = true
    onMagnificationBoundsChanged: _hoverDirty = true
    on_HoverTargetChanged: _hoverDirty = true

    readonly property var _spreadStates: {
        // Startup and idle do not need a hover model. In particular, do not
        // subscribe to geometry while the Dock's children are being created.
        if (!pointerInside && hoverProgress === 0)
            return []
        const states = []
        if (!contentRow)
            return states
        function layoutCentre(item, crossAxis = false) {
            let centre = crossAxis ? item.y + item.height / 2 : item.x + item.width / 2
            let ancestor = item.parent
            while (ancestor && ancestor !== contentRow) {
                centre += crossAxis ? ancestor.y : ancestor.x
                ancestor = ancestor.parent
            }
            return centre
        }
        function addIcon(item) {
            if (!item || !item.visible || item.width <= 0
                    || item.iconSlotSize === undefined)
                return
            states.push({ item: item, cx: layoutCentre(item),
                cy: layoutCentre(item, true), halfHeight: item.height / 2,
                liftDirection: item._hoverDirection,
                half: item.iconSlotWidth / 2,
                artHalf: Math.max(item.iconSize, item.iconPaintedWidth) / 2,
                hoverGapReduction: item.hoverGapReduction,
                growable: true })
        }
        // Only pinned app groups expose nested icons. Stack and accessories
        // are rigid outer slots: never inspect their internal component trees.
        for (const child of contentRow.children) {
            if (!child || !child.visible || child.width <= 0)
                continue
            // User separators translate with the wave and never grow. They
            // also must not steal the app highlight or end the wave.
            if (child.separatorSlot === true) {
                states.push({ item: child, cx: layoutCentre(child),
                    half: child.width / 2, growable: false,
                    blocksMagnification: false, separatorSlot: true })
            } else if (child.iconSlotSize !== undefined) {
                addIcon(child)
            } else if (child.magnificationItems !== undefined) {
                for (const item of child.magnificationItems)
                    addIcon(item)
            } else {
                states.push({ item: child, cx: layoutCentre(child),
                    half: child.width / 2, growable: false,
                    flexible: child === distributionSpacer,
                    blocksMagnification: child.dividerWidth === undefined
                        && child !== distributionSpacer })
            }
        }
        return states
    }
    // All consumers read one snapshot. Pointer travel follows the raw input;
    // only the entry/exit amplitude needs to settle over subsequent frames.
    property var _hoverLayout: ({ entries: [], byItem: new Map(), total: 0, shift: 0 })
    FrameAnimation {
        running: container._hoverDirty
            || container.hoverProgress !== container._hoverTarget
        onTriggered: {
            container._hoverDirty = false
            if (!container.pointerInside && container.hoverProgress === 0) {
                container._pointerOverApps = false
                container.magnificationPointer = Qt.point(-10000, -10000)
                if (container._hoverLayout.entries.length > 0)
                    container._hoverLayout = { entries: [], byItem: new Map(), total: 0, shift: 0 }
                container.nameLabelTarget = null
                return
            }
            let hoverPoint = null
            if (container.pointerInside) {
                const raw = container._rawPointer
                const rowPoint = contentRow.mapFromItem(null, raw.x, raw.y)
                hoverPoint = rowPoint
                container.magnificationPointer = container.mapFromItem(null, raw.x, raw.y)
                container._pointerOverApps = Magnification.overApps(
                    container._spreadStates, container._hoverLayout, rowPoint.x)
                // Hold the last application position while leaving for Stack
                // or the tray, so the exit wave does not chase their controls.
                if (container._pointerOverApps)
                    container._rowPointer = rowPoint
            } else {
                container._pointerOverApps = false
                container.magnificationPointer = Qt.point(-10000, -10000)
            }
            const next = Magnification.advance(container.hoverProgress,
                container._hoverTarget, Math.min(frameTime, 1 / 30),
                DockAnimation.magnificationResponseSeconds,
                DockAnimation.magnificationEpsilon)
            container.hoverProgress = next
            const frame = Magnification.layout(container._spreadStates,
                container._rowPointer.x, next,
                ConfigService.effectiveHoverScale, container.magnificationRadius,
                container.itemSpacing, container.magnificationBounds)
            // Resolve ownership against the same input/layout snapshot used
            // for paint, not once on input and again against changed transforms.
            frame.pointer = hoverPoint
            container._hoverLayout = frame
            container.updateNameLabel()
        }
    }
    Connections {
        target: ConfigService
        function onEffectiveHoverScaleChanged() { container._hoverDirty = true }
    }
    property bool launchAnimationVisible: true
    property bool nameLabelsEnabled: true
    onNameLabelsEnabledChanged: updateNameLabel()
    property Item nameLabelHost: container
    property Item nameLabelTarget: null
    readonly property alias nameLabel: sharedNameLabel
    DockNameLabel {
        id: sharedNameLabel
        parent: container.nameLabelHost
        targetIcon: container.nameLabelTarget
        pointerRoot: container
        pointerPosition: container.magnificationPointer
    }
    // Label ownership bridges spacing, independently of exact click hits and
    // preview dwell. The normal envelope is bounded by resting + painted slots.
    function selectNameTarget(states, frame, point, coordinateRoot) {
        const item = Magnification.nameOwner(states, frame, point.x)
        if (!item || !item.dockNameEligible || !coordinateRoot) return null
        const restingTop = item.parent.mapToItem(coordinateRoot, item.x, item.y)
        const restingBottom = item.parent.mapToItem(coordinateRoot,
            item.x + item.width, item.y + item.height)
        const paintedTop = item.mapToItem(coordinateRoot, 0, 0)
        const paintedBottom = item.mapToItem(coordinateRoot, item.width, item.height)
        const top = Math.min(restingTop.y, restingBottom.y, paintedTop.y, paintedBottom.y)
        const bottom = Math.max(restingTop.y, restingBottom.y, paintedTop.y, paintedBottom.y)
        return point.y >= top && point.y <= bottom ? item : null
    }
    function updateNameLabel() {
        let target = null
        if (nameLabelsEnabled && pointerInside && !isEditing) {
            const point = _hoverLayout.pointer
            if (point) target = selectNameTarget(_spreadStates, _hoverLayout, point, contentRow)
        }
        nameLabelTarget = target
        if (sharedNameLabel) sharedNameLabel.updateGeometry()
    }
    function magnificationFor(item) {
        const entry = _hoverLayout.byItem.get(item)
        return entry ? entry.progress : 0
    }
    function spreadFor(item) {
        const entry = _hoverLayout.byItem.get(item)
        return entry ? entry.dx : 0
    }
    // One owner per pointer update/frame. Consumers do not independently map
    // through their animated transforms and compete for hover ownership.
    readonly property var hoveredApp: {
        if (!pointerInside) return null
        const point = _hoverLayout.pointer
        if (!point) return null
        let owner = null, nearest = Infinity
        for (const state of _spreadStates) {
            const entry = _hoverLayout.byItem.get(state.item)
            const cx = state.cx + (entry ? entry.dx : 0)
            const half = entry ? entry.half : state.half
            if (Math.abs(point.x - cx) > half) continue
            if (!state.growable) {
                // A separator owns no highlight. Section dividers and the
                // distribution spacer keep the previous "keep looking" rule.
                if (state.blocksMagnification || state.separatorSlot) return null
                continue
            }
            if (!state.item.interactive) continue
            const scale = entry ? entry.scale : 1
            const progress = entry ? entry.progress : 0
            const lift = (state.liftDirection ?? 1)
                * (-state.item.iconSize * ConfigService.effectiveHoverLift * progress
                    - state.halfHeight * (scale - 1))
            // Keep the resting vertical band while admitting elevated artwork:
            // lifting away from the pointer must not cancel and restart dwell.
            const top = Math.min(state.cy - state.halfHeight,
                state.cy + lift - state.halfHeight * scale)
            const bottom = Math.max(state.cy + state.halfHeight,
                state.cy + lift + state.halfHeight * scale)
            if (point.y < top || point.y > bottom) continue
            const distance = Math.abs(point.x - cx)
            if (distance < nearest) {
                nearest = distance
                owner = state.item
            }
        }
        return owner
    }
    function hoverFor(item) {
        return hoveredApp === item
    }
    readonly property var magnifiedHitEntries: _hoverLayout.entries.filter(entry =>
        entry.scale > 1 && entry.item.visible && entry.item.interactive)
    readonly property real hoverSpreadTotal: _hoverLayout.total
    readonly property real hoverGlassShift: fillsAvailableLength ? 0 : _hoverLayout.shift
    HoverHandler {
        id: _dockPointerHover
        parent: container.pointerEventRoot
        blocking: false
        enabled: true
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        // Editing is spatial: once the pointer leaves the dock the user is
        // done placing icons. A grace period keeps a fast diagonal crossing
        // of a dock corner from ending an in-progress session, and any
        // started drag cancels the pending exit.
        onHoveredChanged: {
            if (hovered) {
                container._lastPointer = container._livePointer
                container._pointerHeld = true
                hoverExitTimer.stop()
                editExitTimer.stop()
            } else {
                // A popup/input-region update can briefly revoke hover even
                // though the pointer has not moved. Retain its last position
                // for one short grace period, without restarting preview dwell.
                if (container._pointerHeld)
                    hoverExitTimer.restart()
                if (container.editMode && !container.draggedPinnedLoader)
                    editExitTimer.restart()
            }
        }
    }

    Timer {
        id: hoverExitTimer
        interval: DockAnimation.magnificationExitGrace
        repeat: false
        onTriggered: container._pointerHeld = _dockPointerHover.hovered
    }

    Timer {
        id: editExitTimer
        interval: 400
        repeat: false
        onTriggered: {
            if (container.editMode && !container.draggedPinnedLoader
                    && !_dockPointerHover.hovered)
                container.editMode = false
        }
    }

    function publishLauncherPresentation() {
        // Publish the resting length, never the live hover spread: the launcher
        // re-solves its icon grid from this width, so a per-frame spread would
        // reflow every tile while the pointer slides along the Dock.
        AppLauncherService.setDockPresentation(
            restingComputedWidth,
            computedDockHeight,
            ConfigService.position,
            ThemeService.backgroundColor,
            WallpaperColorSource.primary,
            WallpaperColorSource.secondary,
            ThemeService.foregroundColor,
            reservedBarHeight)
    }

    // Several layout and palette bindings can change in the same event-loop
    // turn. Publish the final presentation once instead of briefly sending
    // AppLauncher intermediate width/colour combinations.
    Timer {
        id: launcherPresentationTimer
        interval: 0
        repeat: false
        onTriggered: container.publishLauncherPresentation()
    }

    function scheduleLauncherPresentation() {
        launcherPresentationTimer.restart()
    }

    Component.onCompleted: scheduleLauncherPresentation()
    onComputedDockWidthChanged: scheduleLauncherPresentation()
    onComputedDockHeightChanged: scheduleLauncherPresentation()
    // Side flips change both dimensions anyway, but keep the anchor side
    // explicit so the launcher never lags behind a dock edge change.
    onVerticalChanged: scheduleLauncherPresentation()

    Connections {
        target: ThemeService
        function onBackgroundColorChanged() { container.scheduleLauncherPresentation() }
        function onForegroundColorChanged() { container.scheduleLauncherPresentation() }
    }
    Connections {
        target: WallpaperColorSource
        function onPrimaryChanged() { container.scheduleLauncherPresentation() }
        function onSecondaryChanged() { container.scheduleLauncherPresentation() }
    }
    // Pin actions may come from Dock, AppLauncher, QuickSearch, or future
    // shell surfaces. Dock remains the sole owner of Dock persistence.
    Connections {
        target: AppActionService
        function onPinRequested(appId) { DockModelService.pinApp(appId) }
        function onUnpinRequested(appId) { DockModelService.unpinApp(appId) }
    }

    // Nearest top-level slot for the in-progress reorder preview.
    readonly property int dragInsertIndex: {
        if (!draggedPinnedLoader)
            return -1
        let nearestIndex = draggedPinnedLoader.pinnedIndex
        let nearestDistance = Number.POSITIVE_INFINITY
        for (let i = 0; i < pinnedRepeater.count; i++) {
            const candidate = pinnedRepeater.itemAt(i)
            if (!candidate)
                continue
            const distance = Math.abs(draggedPointerX
                                      - (candidate.x + candidate.width / 2))
            if (distance < nearestDistance) {
                nearestDistance = distance
                nearestIndex = i
            }
        }
        return nearestIndex
    }

    // ═══════════════════════════════════════════════════════════
    // Size
    // ═══════════════════════════════════════════════════════════
    implicitWidth: vertical ? computedDockHeight : computedDockWidth
    implicitHeight: vertical ? computedDockWidth : computedDockHeight
    width: implicitWidth
    height: implicitHeight

    // Keep PR #2's size interpolation when app groups, accessories, or the
    // information carousel change the adaptive layout.
    Behavior on height {
        enabled: !container.pointerInside && container.hoverProgress === 0
        NumberAnimation {
            duration: DockAnimation.dockResizeDuration
            easing.type: DockAnimation.dockResizeEasing
        }
    }
    Behavior on width {
        enabled: !container.pointerInside && container.hoverProgress === 0
        NumberAnimation {
            // The hover spread retargets every frame; animating that would make
            // the glass trail the icons. Discrete layout changes keep the
            // interpolation.
            duration: container.hoverSpreadTotal > 0.5
                ? 0 : DockAnimation.dockResizeDuration
            easing.type: DockAnimation.dockResizeEasing
        }
    }

    // ═══════════════════════════════════════════════════════════
    // Content row
    // ═══════════════════════════════════════════════════════════

    opacity: iconUnits > 0 || accessoryCount > 0 || sideEditButtonSize > 0 ? 1.0 : 0.0
    Behavior on opacity {
        NumberAnimation {
            duration: DockAnimation.dockFadeDuration
            easing.type: DockAnimation.dockFadeEasing
        }
    }

    // This sits behind the delegates, so it only receives clicks in the Dock
    // gaps. It provides a natural way to leave the persistent edit state.
    MouseArea {
        anchors.fill: parent
        z: -1
        enabled: (container.editMode && !container.draggedPinnedLoader)
            || AppLauncherService.open
        onClicked: {
            if (AppLauncherService.open)
                AppLauncherService.hide()
            if (container.editMode && !container.draggedPinnedLoader)
                container.editMode = false
        }
    }

    // Behind app delegates so their own context actions remain available.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        z: -1
        onClicked: mouse => {
            if (AppLauncherService.open)
                AppLauncherService.hide()
            finishAnchor.x = container.vertical ? 0 : mouse.x
            finishAnchor.y = container.vertical ? mouse.y : 0
            finishMenu.setItems([
                { label: "Windows XP", cmd: "xp" },
                { label: "Windows 98", cmd: "classic" },
                { label: "Mac OS X · Aqua", cmd: "aqua" },
                { separator: true },
                { label: "NextKDE", cmd: "original" }
            ].map(item => item.separator ? item : ({
                label: item.label, cmd: item.cmd, checkable: true,
                checked: item.cmd === ConfigService.retroFinish
            })))
            DockModelService.openDockPopup(finishMenu)
        }
    }
    Item {
        id: finishAnchor
        width: container.vertical ? container.width : 1
        height: container.vertical ? 1 : container.height
    }
    ContextMenu {
        id: finishMenu
        anchorItem: finishAnchor
        position: ConfigService.position
        baseColor: ThemeService.backgroundColor
        foregroundColor: ThemeService.foregroundColor
        onAction: cmd => ConfigService.setRetroFinish(cmd)
        onAboutToHide: DockModelService.releaseDockPopup(finishMenu)
    }

    // The trash is a shell control too, so its menu uses the same self-drawn
    // liquid-glass ContextMenu as Dock apps and the launcher. A native
    // Platform.Menu rendered with the system Qt/KDE style and broke away
    // from the rest of the shell.
    ContextMenu {
        id: trashContextMenu
        capsuleReveal: true
        anchorItem: trashIcon
        position: ConfigService.position
        baseColor: ThemeService.backgroundColor
        foregroundColor: ThemeService.foregroundColor
        property bool hasBeenVisible: false

        Component.onCompleted: setItems([
            { icon: "dock.menu.trash.open", label: I18n.tr("Open Trash"), cmd: "open" },
            { icon: "dock.menu.trash.empty", label: I18n.tr("Empty Trash"), cmd: "empty" }
        ])

        onAboutToShow: hasBeenVisible = true
        onAboutToHide: {
            if (hasBeenVisible) {
                hasBeenVisible = false
                if (DockModelService.activeDockPopup === trashContextMenu)
                    DockModelService.releaseDockPopup(trashContextMenu)
            }
        }

        onAction: function(cmd) {
            if (cmd === "open")
                DockTrashService.open()
            else if (cmd === "empty")
                DockModelService.openDockPopup(trashConfirmPopup)
        }
    }

    // One menu for every user separator. Separators have no app actions.
    ContextMenu {
        id: separatorContextMenu
        capsuleReveal: true
        position: ConfigService.position
        baseColor: ThemeService.backgroundColor
        foregroundColor: ThemeService.foregroundColor
        property string separatorId: ""
        property bool hasBeenVisible: false

        onAboutToShow: hasBeenVisible = true
        onAboutToHide: {
            if (hasBeenVisible) {
                hasBeenVisible = false
                if (DockModelService.activeDockPopup === separatorContextMenu)
                    DockModelService.releaseDockPopup(separatorContextMenu)
            }
        }

        onAction: function(cmd) {
            if (cmd === "remove")
                DockModelService.removeSeparator(separatorId)
        }
    }

    function openSeparatorMenu(slot) {
        if (!slot || !slot.itemData || slot.itemData.type !== "separator")
            return
        separatorContextMenu.anchorItem = slot
        separatorContextMenu.separatorId = slot.itemData.id || ""
        separatorContextMenu.setItems([{
            icon: "dock.menu.separator.remove",
            label: I18n.tr("Remove separator"),
            cmd: "remove"
        }])
        DockModelService.openDockPopup(separatorContextMenu)
    }

    // The launcher is a shell control, so its mode picker must use the same
    // self-drawn liquid-glass menu as Dock apps and desktop icons. Keeping it
    // as a native Qt/KDE menu made this one right-click entry visually break
    // away from the rest of the shell.
    ContextMenu {
        id: appLauncherContextMenu
        capsuleReveal: true
        anchorItem: container.pictureStart ? startImage : appLauncherIcon
        position: ConfigService.position
        baseColor: ThemeService.backgroundColor
        foregroundColor: ThemeService.foregroundColor
        property bool hasBeenVisible: false

        function rebuildItems() {
            setItems([
                {
                    icon: "dock.menu.launcher.bottom",
                    label: I18n.tr("Dock to bottom"),
                    cmd: "bottom",
                    checkable: true,
                    checked: AppLauncherConfigService.displayMode === "bottom"
                },
                {
                    icon: "dock.menu.launcher.bottomWide",
                    label: I18n.tr("Compact bottom"),
                    cmd: "bottomWide",
                    checkable: true,
                    checked: AppLauncherConfigService.displayMode === "bottomWide"
                },
                {
                    icon: "dock.menu.launcher.center",
                    label: I18n.tr("Center on screen"),
                    cmd: "center",
                    checkable: true,
                    checked: AppLauncherConfigService.displayMode === "center"
                },
                {
                    icon: "dock.menu.launcher.fullscreen",
                    label: I18n.tr("Fullscreen"),
                    cmd: "fullscreen",
                    checkable: true,
                    checked: AppLauncherConfigService.displayMode === "fullscreen"
                },
                { separator: true },
                { icon: "dock.menu.launcher.settings", label: I18n.tr("Launcher settings…"), cmd: "settings" }
            ])
        }

        function setDockPopupVisible(shouldOpen) {
            if (shouldOpen) {
                rebuildItems()
                show()
            } else {
                hide()
            }
        }

        onAboutToShow: hasBeenVisible = true
        onAboutToHide: {
            if (hasBeenVisible) {
                hasBeenVisible = false
                if (DockModelService.activeDockPopup === appLauncherContextMenu)
                    DockModelService.releaseDockPopup(appLauncherContextMenu)
            }
        }

        onAction: function(cmd) {
            if (cmd === "settings") {
                DesktopAppLauncher.openSettings()
            } else if (cmd === "bottom" || cmd === "bottomWide"
                    || cmd === "center" || cmd === "fullscreen") {
                AppLauncherConfigService.updateDisplayMode(cmd)
            }
        }
    }

    DockTrashConfirmPopup {
        id: trashConfirmPopup
    }

    // A Dock panel cannot receive pointer events from the rest of the
    // desktop. WindowService does observe focus changes, which lets an edit
    // session end naturally when the user clicks any other application.
    Connections {
        target: WindowService
        function onActiveWindowIdChanged() {
            if (container.editMode)
                container.editMode = false
        }
    }

    // Keep the tray edge and its empty fill, never the screenshot's icons.
    Item {
        visible: container.windowsBar && container.hasInfo
        anchors.right: parent.right
        height: parent.height
        width: Math.min(parent.width, horizontalInfoCarousel.width + container.edgeInset
            + container.dividerMargin)
        readonly property url strip: container.luna ? "xp.png" : "classic.png"
        Image {
            id: trayEdge
            source: parent.visible ? parent.strip : ""
            sourceClipRect: container.luna ? Qt.rect(706, 0, 7, 30) : Qt.rect(556, 0, 4, 28)
            width: Math.round(parent.height * (container.luna ? 7 / 30 : 4 / 28))
            height: parent.height
            smooth: false
        }
        Image {
            source: parent.visible ? parent.strip : ""
            sourceClipRect: container.luna ? Qt.rect(714, 0, 2, 30) : Qt.rect(559, 0, 1, 28)
            anchors.left: trayEdge.right
            anchors.right: parent.right
            height: parent.height
            smooth: false
        }
        Image {
            visible: !container.luna
            source: parent.visible && visible ? parent.strip : ""
            sourceClipRect: Qt.rect(637, 0, 3, 28)
            width: Math.round(parent.height * 3 / 28)
            height: parent.height
            anchors.right: parent.right
            smooth: false
        }
    }

    Row {
        id: contentRow
        // Side docks rotate the whole row 90 degrees: the horizontal layout
        // becomes a vertical stack without duplicating the content tree.
        // DockIcon counter-rotates its image so the icons stay upright.
        rotation: container.vertical ? 90 : 0
        transformOrigin: Item.Center
        anchors.verticalCenter: parent.verticalCenter
        // Horizontal centre minus the glass's recentring shift, so the icons
        // stay exactly where the pointer pinned them while the glass moves to
        // hug the displaced row (see hoverGlassShift).
        x: (parent.width - width) / 2
            - (container.vertical ? 0 : container.hoverGlassShift)
        anchors.verticalCenterOffset: container.vertical ? -container.hoverGlassShift : 0
        spacing: container.itemSpacing
        leftPadding: container.pictureStart ? 0 : container.edgeInset
        rightPadding: container.edgeInset
        height: container.computedDockHeight

        Loader {
            id: leadingAccessoryLoader
            active: container.leadingAccessory !== null
            sourceComponent: container.leadingAccessory
            width: active && item ? item.implicitWidth : 0
            height: container.contentThickness
            anchors.verticalCenter: parent.verticalCenter
            visible: active
            transform: Translate {
                x: container.spreadFor(leadingAccessoryLoader)
            }
        }

        DockDivider {
            dockHeight: container.computedDockHeight
            contentThickness: container.contentThickness
            dividerWidth: 2
            sideMargin: container.dividerMargin
            visible: container.leadingAccessoryDividerVisible
        }

        Image {
            id: startImage
            objectName: "retroStart"
            transform: Translate { x: container.spreadFor(startImage) }
            visible: container.pictureStart
            width: container.startWidth
            height: container.computedDockHeight
            source: visible ? (container.luna ? "xp.png" : "classic.png") : ""
            sourceClipRect: container.luna ? Qt.rect(0, 0, 98, 30) : Qt.rect(0, 0, 68, 28)
            smooth: container.luna
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Applications")
            Accessible.onPressAction: appLauncherIcon.activate()
            Rectangle {
                anchors.fill: parent
                color: startPointer.pressed ? "#32000000" : startPointer.containsMouse ? "#14ffffff" : "transparent"
            }
            MouseArea {
                id: startPointer
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    if (mouse.button === Qt.LeftButton)
                        appLauncherIcon.activate()
                    else
                        DockModelService.openDockPopup(appLauncherContextMenu)
                }
            }
        }

        // ── Pinned apps ──
        // Fixed launcher slot. This project-owned image avoids icon-theme
        // lookup differences. Keeping it outside the Repeater makes it
        // immutable with respect to pinned-app ordering.
        DockIcon {
            id: appLauncherIcon
            visible: ConfigService.showLauncher && !container.pictureStart
            onVisibleChanged: {
                if (!visible)
                    DockModelService.setDockPopupVisible(appLauncherContextMenu, false)
            }
            magnificationRoot: container
            magnificationPointer: container.magnificationPointer
            targetScreen: container.targetScreen
            surfaceOriginX: container.surfaceOriginX
            surfaceOriginY: container.surfaceOriginY
            vertical: container.vertical
            dockEdge: ConfigService.position
            iconSize: container.iconSize
            slotThickness: container.contentThickness
            slotInset: container.contentInset
            activeBackgroundGap: container.activeBackgroundGap
            // 启动器使用仓库中的 SVG，避免系统图标主题改变这个固定入口。
            iconSource: BundledIcons.source("dock.launcher")
            displayName: I18n.tr("Applications")
            showContextMenu: false
            customContextMenu: true
            allowEdit: false
            dismissAppLauncherOnInteraction: false
            isPinnedItem: false
            onActivate: {
                if (container.isEditing) {
                    container.editMode = false
                    return
                }
                container.editMode = false
                if (DockModelService.activeDockPopup)
                    DockModelService.setDockPopupVisible(
                        DockModelService.activeDockPopup, false)
                AppLauncherService.toggle(container.targetScreen)
            }
            onContextRequested: DockModelService.openDockPopup(appLauncherContextMenu)
        }

        // Shell control, intentionally outside the pinned-app drag ordering.
        DockIcon {
            id: trashIcon
            visible: ConfigService.showTrash
            onVisibleChanged: {
                if (!visible) {
                    DockModelService.setDockPopupVisible(trashContextMenu, false)
                    DockModelService.setDockPopupVisible(trashConfirmPopup, false)
                }
            }
            magnificationRoot: container
            magnificationPointer: container.magnificationPointer
            targetScreen: container.targetScreen
            surfaceOriginX: container.surfaceOriginX
            surfaceOriginY: container.surfaceOriginY
            vertical: container.vertical
            dockEdge: ConfigService.position
            iconSize: container.iconSize
            slotThickness: container.contentThickness
            slotInset: container.contentInset
            activeBackgroundGap: container.activeBackgroundGap
            // 回收站是这条统一链路的例外：图案跟随系统图标主题。
            iconSource: SystemIconResolver.source("trash",
                DockTrashService.hasItems ? "full" : "empty")
            displayName: I18n.tr("Trash")
            showContextMenu: false
            customContextMenu: true
            allowEdit: false
            isPinnedItem: false
            onActivate: {
                if (container.isEditing) {
                    container.editMode = false
                    return
                }
                DockTrashService.open()
            }
            onContextRequested: DockModelService.openDockPopup(trashContextMenu)
        }

        Connections {
            target: DockTrashService
            enabled: ConfigService.showTrash
            function onDepositReceived() {
                trashIcon.acknowledgeAttention()
            }
        }

        Repeater {
            id: pinnedRepeater
            model: DockModelService.pinnedItems
            delegate: Item {
                id: pinnedItemLoader
                required property var modelData
                required property int index
                property var itemData: modelData
                readonly property bool isSeparator: itemData.type === "separator"
                // Marks this row child as a fixed-width magnification slot.
                readonly property bool separatorSlot: isSeparator
                readonly property int separatorWidth: AdaptiveMath.separatorSlotWidth(
                    container.itemSpacing)
                readonly property var magnificationItems: isSeparator
                    ? undefined : pinnedIconRow.children
                property int pinnedIndex: index
                property bool dragged: false
                property real lastDragOffsetX: 0
                // The DragHandler clears translation as soon as the pointer is
                // released. Keep a visual anchor for one layout frame so the
                // source never flashes back to its old slot before the reordered
                // Repeater geometry is ready.
                property bool settling: false
                property real releaseCenterX: 0
                // Separators move strictly along the dock. Clamp the drag so
                // the slot cannot leave the bar's length; perpendicular travel
                // is ignored (the y axis is disabled on separators).
                function clampDragX(dx) {
                    return Math.max(-pinnedItemLoader.x,
                        Math.min(contentRow.width - pinnedItemLoader.width
                            - pinnedItemLoader.x, dx))
                }
                readonly property real dragPointerX: reorderDrag.active
                    ? pinnedItemLoader.x + pinnedItemLoader.width / 2
                      + pinnedItemLoader.clampDragX(reorderDrag.translation.x) : -1
                // Keep the Row in charge of geometry while the visual item
                // follows the pointer above it. This leaves a clear gap at
                // the original position and avoids fighting Row's layout.
                property real dragOffsetX: {
                    if (reorderDrag.active)
                        return pinnedItemLoader.clampDragX(reorderDrag.translation.x)
                    if (settling)
                        return releaseCenterX - (pinnedItemLoader.x
                            + pinnedItemLoader.width / 2)
                    return 0
                }
                readonly property real reorderOffsetX: {
                    const source = container.draggedPinnedLoader
                    const destination = container.dragInsertIndex
                    if (!source || source === pinnedItemLoader || destination < 0)
                        return 0
                    // A separator is narrower than an icon. Neighbours move by
                    // the dragged slot so the preview gap matches the drop.
                    const slotStep = (source.isSeparator
                        ? source.width : pinnedItemLoader.width) + container.itemSpacing
                    if (destination < source.pinnedIndex
                            && pinnedItemLoader.pinnedIndex >= destination
                            && pinnedItemLoader.pinnedIndex < source.pinnedIndex)
                        return slotStep
                    if (destination > source.pinnedIndex
                            && pinnedItemLoader.pinnedIndex <= destination
                            && pinnedItemLoader.pinnedIndex > source.pinnedIndex)
                        return -slotStep
                    return 0
                }
                property real visualOffsetX: dragOffsetX + reorderOffsetX
                readonly property real iconSlotWidth: container.iconSize
                    + container.activeBackgroundGap * 2
                readonly property int extraWindowCount: itemData.type === "app"
                    ? (itemData.extraWindows?.length ?? 0) : 0
                width: isSeparator ? separatorWidth
                    : iconSlotWidth * (1 + extraWindowCount)
                    + container.itemSpacing * extraWindowCount
                // Row places delegates at y=0; keep the delegate dock-height
                // tall so the nested square icon can remain vertically centred.
                height: container.computedDockHeight
                z: reorderDrag.active || settling ? 10 : 0
                // Separators stay a fixed width, including while they are dragged.
                scale: !isSeparator && (reorderDrag.active || settling) ? 1.10 : 1.0
                opacity: reorderDrag.active || settling ? 0.88 : 1.0
                transformOrigin: Item.Center
                layer.enabled: reorderDrag.active || settling
                transform: Translate {
                    x: pinnedItemLoader.visualOffsetX
                        + (pinnedItemLoader.isSeparator
                            ? container.spreadFor(pinnedItemLoader) : 0)
                }
                Behavior on visualOffsetX {
                    // The dragged source follows immediately. Neighbours ease
                    // out of the way as the candidate insertion slot changes;
                    // after release, the source uses the same easing to land
                    // from its anchored pointer position into the new slot.
                    enabled: pinnedItemLoader !== container.draggedPinnedLoader
                        || pinnedItemLoader.settling
                    // motion-exception: Drag reordering settles into the committed slot before releasing the preview.
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                Behavior on scale {
                    NumberAnimation { duration: AppearanceTokens.motion.fast.duration; easing.type: AppearanceTokens.motion.enterCurve }
                }
                Behavior on opacity {
                    NumberAnimation { duration: AppearanceTokens.motion.fast.duration; easing.type: AppearanceTokens.motion.enterCurve }
                }
                // Releasing a drag commits the reordered top-level app.
                DragHandler {
                    id: reorderDrag
                    target: null
                    acceptedButtons: Qt.LeftButton
                    // Strictly along the dock: separators follow the same axis
                    // as icons, and the clamp below keeps the slot inside the
                    // bar. Removal is only from the separator's own menu.
                    xAxis.enabled: true
                    yAxis.enabled: false
                    onActiveChanged: {
                        if (active) {
                            // draggedPinnedLoader already drives isEditing. Entering persistent
                            // edit mode here would move the side row under the pointer.
                            editExitTimer.stop()
                            pinnedItemLoader.dragged = true
                            pinnedItemLoader.settling = false
                            pinnedItemLoader.lastDragOffsetX = 0
                            container.draggedPinnedLoader = pinnedItemLoader
                            return
                        }
                        if (!pinnedItemLoader.dragged)
                            return

                        // `translation` is measured from this Loader's start
                        // position, so it gives the actual visual centre in
                        // contentRow coordinates without centroid-space
                        // ambiguity.
                        const center = pinnedItemLoader.x
                                + pinnedItemLoader.width / 2
                                + pinnedItemLoader.lastDragOffsetX
                        let nearestIndex = pinnedItemLoader.pinnedIndex
                        let nearestDistance = Number.POSITIVE_INFINITY
                        for (let i = 0; i < pinnedRepeater.count; i++) {
                            const candidate = pinnedRepeater.itemAt(i)
                            if (!candidate)
                                continue
                            const candidateCenter = candidate.x + candidate.width / 2
                            const distance = Math.abs(center - candidateCenter)
                            if (distance < nearestDistance) {
                                nearestDistance = distance
                                nearestIndex = i
                            }
                        }
                        // Preserve the pointer-release position until Row has
                        // received the new model order. `settleTimer` then lets
                        // the visual source glide into its new, real slot.
                        pinnedItemLoader.releaseCenterX = center
                        pinnedItemLoader.settling = true
                        DockModelService.movePinnedItem(
                                    pinnedItemLoader.itemData.type,
                                    pinnedItemLoader.isSeparator
                                        ? pinnedItemLoader.itemData.id
                                        : pinnedItemLoader.itemData.appId,
                                    nearestIndex)
                        settleTimer.restart()
                    }
                    // DragHandler clears translation during deactivation,
                    // before onActiveChanged(false) runs. Keep the final
                    // non-zero value for the release transaction above.
                    onTranslationChanged: {
                        if (active)
                            pinnedItemLoader.lastDragOffsetX =
                                pinnedItemLoader.clampDragX(translation.x)
                    }
                }

                // Same hairline as the section dividers. The row rotation
                // turns it horizontal on a side dock; do not counter-rotate.
                DockDivider {
                    visible: pinnedItemLoader.isSeparator
                    anchors.horizontalCenter: parent.horizontalCenter
                    dockHeight: container.computedDockHeight
                    contentThickness: container.contentThickness
                    dividerWidth: 2
                    sideMargin: Math.max(0, (pinnedItemLoader.separatorWidth - 2) / 2)
                }

                MouseArea {
                    anchors.fill: parent
                    visible: pinnedItemLoader.isSeparator
                    enabled: pinnedItemLoader.isSeparator
                    acceptedButtons: Qt.RightButton
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton)
                            container.openSeparatorMenu(pinnedItemLoader)
                    }
                }

                Timer {
                    id: settleTimer
                    // A frame lets the Repeater/Row commit its new geometry;
                    // clearing the anchor sooner is the old-slot flash seen on
                    // pointer release.
                    interval: 16
                    repeat: false
                    onTriggered: {
                        pinnedItemLoader.settling = false
                        pinnedItemLoader.dragged = false
                        if (container.draggedPinnedLoader === pinnedItemLoader)
                            container.draggedPinnedLoader = null
                        // The drag session is complete; editing ends with the
                        // drop. Reordering again simply starts a new drag.
                        container.editMode = false
                    }
                }

                Row {
                            id: pinnedIconRow
                            visible: !pinnedItemLoader.isSeparator
                            anchors.centerIn: parent
                            spacing: container.itemSpacing

                            DockIcon {
                                magnificationRoot: container
                                magnificationPointer: container.magnificationPointer
                                targetScreen: container.targetScreen
                                surfaceOriginX: container.surfaceOriginX
                                surfaceOriginY: container.surfaceOriginY
                                vertical: container.vertical
                                dockEdge: ConfigService.position
                                iconSize: container.iconSize
                                slotThickness: container.contentThickness
                                slotInset: container.contentInset
                                activeBackgroundGap: container.activeBackgroundGap
                                iconSource: pinnedItemLoader.itemData.icon ?? ""
                                displayName: pinnedItemLoader.itemData.name ?? ""
                                isRunning: pinnedItemLoader.itemData.isRunning ?? false
                                windowCount: pinnedItemLoader.itemData.windowCount ?? 0
                                isActivated: DockModelService.isAppActivated(
                                    pinnedItemLoader.itemData.appId ?? "")
                                isUrgent: pinnedItemLoader.itemData.isUrgent ?? false
                                appId: pinnedItemLoader.itemData.appId ?? ""
                                newWindowEnabled: appId.length > 0
                                    && (pinnedItemLoader.itemData.hasDesktopEntry ?? false)
                                isWindowItem: false
                                isPinnedItem: true
                                editMode: container.isEditing
                                isDragging: reorderDrag.active || pinnedItemLoader.settling
                                onRequestEdit: container.editMode = true
                                onRequestEditExit: container.editMode = false
                                onActivate: {
                                    // DockIcon also guards this, but keeping the
                                    // action boundary defensive ensures pinned
                                    // apps can never launch while sorting.
                                    if (!container.isEditing)
                                        DockModelService.activateApp(appId)
                                }
                                onNewWindowRequested: container.launchNewWindowFor(appId)
                            }

                            Repeater {
                                model: pinnedItemLoader.itemData.extraWindows ?? []
                                delegate: DockIcon {
                                    required property var modelData
                                    magnificationRoot: container
                                    magnificationPointer: container.magnificationPointer
                                    targetScreen: container.targetScreen
                                    surfaceOriginX: container.surfaceOriginX
                                    surfaceOriginY: container.surfaceOriginY
                                    vertical: container.vertical
                                    dockEdge: ConfigService.position
                                    iconSize: container.iconSize
                                    slotThickness: container.contentThickness
                                    slotInset: container.contentInset
                                    activeBackgroundGap: container.activeBackgroundGap
                                    iconSource: modelData.iconSource
                                        ?? modelData.identity.iconSource ?? ""
                                    displayName: modelData.title ?? ""
                                    isRunning: true
                                    windowCount: 1
                                    isActivated: modelData.toplevel.activated ?? false
                                    isUrgent: modelData.isUrgent ?? false
                                    appId: modelData.identity.desktopId ?? ""
                                    newWindowEnabled: appId.length > 0
                                        && (modelData.identity.hasDesktopEntry ?? false)
                                    windowId: modelData.windowId ?? ""
                                    animationWindowId: modelData.provider === "kwin"
                                        ? String(modelData.handleId ?? "") : ""
                                    isWindowItem: true
                                    isPinnedItem: false
                                    onActivate: {
                                        container.editMode = false
                                        DockModelService.toggleWindow(windowId)
                                    }
                                    onNewWindowRequested: container.launchNewWindowFor(appId)
                                }
                            }
                        }

            }
        }

        // ── Divider: persistent launchers | temporary windows ──
        DockDivider {
            dockHeight: container.computedDockHeight
            contentThickness: container.contentThickness
            // Section boundaries share the dock's single divider ink so no
            // hairline reads lighter or darker than its neighbours.
            dividerWidth: 2
            sideMargin: container.dividerMargin
            visible: container.pinnedCount > 0 && container.windowCount > 0
        }

        // ── Unpinned window tasks ──
        Repeater {
            id: windowsRepeater
            model: DockModelService.windowModel
            delegate: DockIcon {
                magnificationRoot: container
                magnificationPointer: container.magnificationPointer
                targetScreen: container.targetScreen
                surfaceOriginX: container.surfaceOriginX
                surfaceOriginY: container.surfaceOriginY
                vertical: container.vertical
                dockEdge: ConfigService.position
                iconSize: container.iconSize
                slotThickness: container.contentThickness
                slotInset: container.contentInset
                activeBackgroundGap: container.activeBackgroundGap
                iconSource: model.icon ?? ""
                displayName: model.title ?? ""
                isRunning: true
                windowCount: model.windowCount ?? 1
                isActivated: model.isActivated ?? false
                isUrgent: model.isUrgent ?? false
                appId: model.appId ?? ""
                newWindowEnabled: appId.length > 0
                    && (model.hasDesktopEntry ?? false)
                windowId: model.isWindowItem ? (model.windowId ?? "") : ""
                animationWindowId: model.effectWindowId ?? ""
                isWindowItem: model.isWindowItem ?? false
                isPinnedItem: false
                onActivate: {
                    container.editMode = false
                    if (model.isWindowItem)
                        DockModelService.toggleWindow(model.windowId)
                    else
                        DockModelService.activateApp(model.appId)
                }
                onNewWindowRequested: container.launchNewWindowFor(appId)
            }
        }

        // ── Stretch slack: push the information slot to the far end ──
        // Relaxed content spends available slack between the window
        // tasks and the information slot keeps launchers and running windows
        // against the starting edge while the clock, weather and the trailing
        // status area sit at the opposite one — a taskbar-style split. The
        // spacer carries no content, so an auto-width dock collapses it to 0
        // and the row keeps its historical compact layout.
        Item {
            id: distributionSpacer
            width: container.relaxed ? container.distributionSlack : 0
            height: 1
            visible: width > 0
            transform: Translate {
                x: container.spreadFor(distributionSpacer)
            }
        }

        // ── Divider 2: windows | information slot (conditional) ──
        DockDivider {
            dockHeight: container.computedDockHeight
            contentThickness: container.contentThickness
            dividerWidth: 2
            sideMargin: container.dividerMargin
            visible: container.hasInfo && (container.pinnedCount + container.windowCount > 0)
        }

        // ── Shared music / weather / clock / temperature + package info slot ──
        DockInfoCarousel {
            id: horizontalInfoCarousel
            taskbarFinish: container.windowsBar ? ConfigService.retroFinish : ""
            cornerRadius: container.surfaceRadius
            iconSize: container.iconSize
            contentThickness: container.contentThickness
            cardGap: container.activeBackgroundGap * 2
            dockHeight: container.computedDockHeight
            edgePadding: container.edgeInset
            surfaceOriginX: container.surfaceOriginX
            surfaceOriginY: container.surfaceOriginY
            widthUnits: container.infoUnits
            cardOrder: container.vertical ? [] : ConfigService.infoCardOrder
            dockPackages: container.dockPackages
            expanded: container.infoExpanded
            autoRotate: ConfigService.infoCardAutoRotate
            dockRevealed: container.nameLabelsEnabled
            allowCallouts: container.matchesActiveScreen() && !WindowService.xdgPopupBreaksShowingDesktop
            popupsBlocked: container.cardPopupsBlocked || !visible
            onEditRequested: {
                container.editMode = true
                WidgetGalleryService.show(container.targetScreen, "dock")
            }
            visible: container.hasInfo && !container.vertical
        }

        // Counter-rotated, one-line counterpart for side Docks. The parent
        // Row rotates 90 degrees, so this component keeps text upright while
        // reserving only two icon lengths along the edge.
        DockSideInfoCarousel {
            id: verticalInfoCarousel
            dockEdge: ConfigService.position
            cornerRadius: container.surfaceRadius
            iconSize: container.iconSize
            contentThickness: container.contentThickness
            cardGap: container.activeBackgroundGap * 2
            dockHeight: container.computedDockHeight
            edgePadding: container.edgeInset
            surfaceOriginX: container.surfaceOriginX
            surfaceOriginY: container.surfaceOriginY
            widthUnits: container.infoUnits
            cardOrder: container.vertical ? ConfigService.infoCardOrder : []
            dockPackages: container.dockPackages
            expanded: container.infoExpanded
            autoRotate: ConfigService.infoCardAutoRotate
            dockRevealed: container.nameLabelsEnabled
            allowCallouts: container.matchesActiveScreen() && !WindowService.xdgPopupBreaksShowingDesktop
            popupsBlocked: container.cardPopupsBlocked || !visible
            onEditRequested: {
                container.editMode = true
                WidgetGalleryService.show(container.targetScreen, "dock")
            }
            visible: container.hasInfo && container.vertical
        }

        // Reserve a real slot before the status area, even with no info cards.
        Item {
            id: sideEditSlot
            width: Math.min(container.iconSize, container.sideEditButtonSize)
            height: width
            visible: width > 0
            anchors.verticalCenter: parent.verticalCenter
            transform: Translate { x: container.spreadFor(sideEditSlot) }
        }

        DockDivider {
            dockHeight: container.computedDockHeight
            contentThickness: container.contentThickness
            dividerWidth: 2
            sideMargin: container.dividerMargin
            visible: container.trailingAccessoryDividerVisible
        }

        Loader {
            id: trailingAccessoryLoader
            active: container.trailingAccessory !== null
            sourceComponent: container.trailingAccessory
            width: active && item ? item.implicitWidth : 0
            height: container.contentThickness
            anchors.verticalCenter: parent.verticalCenter
            visible: active
            transform: Translate {
                x: container.spreadFor(trailingAccessoryLoader)
            }
        }
    }

    Rectangle {
        id: componentEditButton
        z: 80
        visible: container.editMode
        parent: container.vertical ? sideEditSlot : container
        anchors { top: parent.top; right: parent.right; margins: container.vertical ? 0 : 4 }
        width: container.vertical ? sideEditSlot.width : componentEditLabel.implicitWidth + 22
        height: container.vertical ? width : 26
        rotation: container.vertical ? -90 : 0
        radius: AppearanceTokens.isMaterial ? height / 2 : 9
        Accessible.role: Accessible.Button
        readonly property string label: I18n.tr("+ Widgets")
        Accessible.name: label
        Accessible.onPressAction: componentEditButton.openGallery()

        function openGallery() {
            WidgetGalleryService.show(container.targetScreen, "dock")
        }

        color: AppearanceTokens.surface.pick(
            AppearanceTokens.colors.primaryContainer,
            ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.16)
                : Qt.rgba(1, 1, 1, 0.92))
        border.width: 1
        border.color: AppearanceTokens.surface.pick(
            AppearanceTokens.colors.primary,
            Qt.rgba(ThemeService.foregroundColor.r,
                ThemeService.foregroundColor.g,
                ThemeService.foregroundColor.b, 0.18))

        Text {
            id: componentEditLabel
            anchors.centerIn: parent
            text: container.vertical ? "+" : componentEditButton.label
            color: AppearanceTokens.surface.pick(
                AppearanceTokens.colors.primaryContainerForeground,
                ThemeService.foregroundColor)
            font {
                pixelSize: container.vertical ? 16 : AppearanceTokens.typography.px(10)
                weight: Font.DemiBold
            }
        }

        TapHandler {
            onTapped: componentEditButton.openGallery()
        }
    }

    DockWidgetSettingsWindow {
        id: dockWidgetSettingsWindow
        targetScreen: ScreenLifecycle.activeScreen || container.targetScreen
    }

    DockWidgetCenterOverlay {
        id: dockWidgetCenterOverlay
        targetScreen: ScreenLifecycle.activeScreen || container.targetScreen
    }

    Connections {
        target: WidgetHostService
        function onDockSettingsRequested(req) {
            if (container.matchesActiveScreen())
                dockWidgetSettingsWindow.openFor(req)
        }
        function onDockOverlayRequested(payload) {
            if (container.matchesActiveScreen())
                dockWidgetCenterOverlay.showPayload(payload)
        }
        function onDockOverlayDismissRequested(targetCardId) {
            if ((dockWidgetCenterOverlay.visible || dockWidgetCenterOverlay.requestedOpen || dockWidgetCenterOverlay.pendingOpen)
                    && (targetCardId.length === 0 || dockWidgetCenterOverlay.cardId === targetCardId))
                dockWidgetCenterOverlay.dismissPayload()
        }
    }
}
