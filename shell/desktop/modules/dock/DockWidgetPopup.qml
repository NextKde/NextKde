import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import "../../../Kos/Ui"
import "DockInfoCardOrder.mjs" as DockInfoCardOrder

// Unified hover detail popup shell for third-party and package-backed Dock widgets.
// The host owns the glass/Material surface, fixed 300px width, clamped 72..480px
// height, internal scroll when overflowing, blur region, dwell motion and edge
// anchoring across bottom, left and right Docks. Package `Popup.qml` only defines
// foreground layout and `implicitHeight` (or `popupHeight`).
AnimatedPopupWindow {
    id: popup

    property Item anchorItem: null
    property string dockEdge: "bottom" // "bottom" | "left" | "right"
    property var packageEntry: null
    property var _latchedEntry: null
    readonly property var effectiveEntry: packageEntry ?? _latchedEntry
    readonly property string effectiveCardId: DockInfoCardOrder.cardIdOf(effectiveEntry)

    onPackageEntryChanged: {
        if (packageEntry) _latchedEntry = packageEntry
    }
    onVisibleChanged: {
        if (!visible && !requestedOpen) _latchedEntry = null
    }

    readonly property bool pointerInside: popupHover.hovered
    readonly property int fixedPopupWidth: 300
    readonly property int minPopupHeight: 72
    readonly property int maxPopupHeight: 480
    readonly property real rawDesiredHeight: popupHost.preferredContentHeight > 0
        ? popupHost.preferredContentHeight : 160
    readonly property int clampedHeight: Math.round(
        Math.max(minPopupHeight, Math.min(maxPopupHeight, rawDesiredHeight)))
    readonly property int reservedHeight: maxPopupHeight
    readonly property var popupAppearance: {
        const base = WidgetHostService.widgetAppearance
        return Object.assign({}, base, {
            foreground: ThemeService.foregroundColor,
            palette: AppearanceTokens.isMaterial ? (base.palette ?? ({})) : ({})
        })
    }

    motionOrigin: dockEdge === "bottom"
        ? Item.Bottom : (dockEdge === "left" ? Item.Left : Item.Right)
    openDuration: DockAnimation.infoPopupEntranceDuration
    implicitWidth: fixedPopupWidth
    // The surface is reserved at one stable height and the card is anchored to the
    // Dock-side edge inside it, mirroring BatteryPanel and NetworkTrafficPanel.
    // Resizing a *mapped* surface is what used to strand the popup on its previous
    // card: while a real pointer sits on the Dock the hover spread moves this
    // popup's anchor every frame, and a height change issued in that window stops
    // the window committing frames, so the compositor keeps painting the old card
    // even though the scene graph already holds the new one. Switching package now
    // only repaints. The reserve above the card is transparent and cut out of the
    // input mask, so it cannot swallow clicks meant for the windows behind it.
    implicitHeight: reservedHeight
    color: "transparent"
    grabFocus: false
    mask: popup.interactive ? panelInputRegion : panelEmptyRegion
    Region { id: panelInputRegion; item: panel }
    Region { id: panelEmptyRegion }
    BackgroundEffect.blurRegion: popup.visible && popup.revealProgress > 0
        && AppearanceTokens.surface.usesKwinBlur ? popupSurface.blurRegion : null

    PopupAnchorBinding { popupAnchor: popup.anchor; sourceItem: popup.anchorItem }

    anchor {
        edges: popup.dockEdge === "bottom" ? Edges.Top
            : (popup.dockEdge === "left" ? Edges.Right : Edges.Left)
        gravity: popup.dockEdge === "bottom" ? Edges.Top
            : (popup.dockEdge === "left" ? Edges.Right : Edges.Left)
        margins.top: popup.dockEdge === "bottom" ? -8 : 0
        margins.right: popup.dockEdge === "left" ? -8 : 0
        margins.left: popup.dockEdge === "right" ? -8 : 0
    }

    Connections {
        target: WidgetHostService
        function onDockSettingsRequested() {
            if (popup.visible)
                popup.requestClose()
        }
    }

    // Check before entering the coordinator: opening a blocked card would
    // dismiss another Dock popup even if this window never became visible.
    property bool blocked: false
    signal dwellElapsed()

    onBlockedChanged: {
        if (blocked) {
            cancelPendingOpen()
            if (requestedOpen || visible)
                dismissDockPopupImmediately()
        }
    }

    function requestOpen() {
        if (!blocked)
            DockModelService.openDockPopup(popup)
    }

    function scheduleOpen(delay) {
        if (blocked || openDelay.running)
            return
        openDelay.interval = delay
        openDelay.start()
    }

    function cancelPendingOpen() { openDelay.stop() }

    Timer {
        id: openDelay
        onTriggered: popup.dwellElapsed()
    }

    function requestClose() { hide() }

    Item {
        id: panel
        // The card hugs the Dock-side edge of the reserved surface, so it sits
        // exactly where a full-height popup used to, while the surface itself never
        // changes size. A side Dock keeps the card centred instead, because there
        // the reserve grows in both directions.
        anchors {
            left: parent.left
            right: parent.right
            bottom: popup.dockEdge === "bottom" ? parent.bottom : undefined
            verticalCenter: popup.dockEdge === "bottom" ? undefined : parent.verticalCenter
        }
        height: clampedHeight
        transformOrigin: popup.motionOrigin

        LiquidGlassPanel {
            id: popupSurface
            anchors.fill: parent
            radius: 18
            cornerExponent: AppearanceTokens.shape.cornerExponent
            baseColor: ThemeService.backgroundColor
            surfaceOpacity: 1.0
            tonalOpacity: AppearanceTokens.isMaterial ? 0.94 : -1
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: "subtle"

            Flickable {
                id: popupFlick
                anchors.fill: parent
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: Math.max(height, Math.round(popup.rawDesiredHeight))
                interactive: contentHeight > height + 1
                onInteractiveChanged: if (!interactive) contentY = 0

                WidgetPackageHost {
                    id: popupHost
                    x: 0
                    y: 0
                    width: popupFlick.width
                    height: popupFlick.contentHeight
                    useImplicitHeight: true
                    packageId: String(popup.effectiveEntry?.id ?? "")
                    cardId: popup.effectiveCardId
                    packageTitle: {
                        const e = popup.effectiveEntry
                        if (!e) return ""
                        const loc = String(WidgetHostService.locale || "")
                        const base = loc.split(/[-_]/)[0]
                        return String(e.i18n?.[loc]?.name ?? e.i18n?.[base]?.name ?? e.name ?? "")
                    }
                    instanceId: "dock:" + popup.effectiveCardId
                    legacySettingsKeys: (popup.effectiveEntry && popup.effectiveEntry.id
                            && String(popup.effectiveEntry.id) !== popup.effectiveCardId)
                        ? ["dock:" + String(popup.effectiveEntry.id)] : []
                    widgetEntry: (popup.visible || popup.requestedOpen) && popup.effectiveEntry?.hasPopup
                        ? String(popup.effectiveEntry?.popupEntry ?? "") : ""
                    settingsEntry: String(popup.effectiveEntry?.settingsEntry ?? "")
                    packageRevision: String(popup.effectiveEntry?.revision ?? "")
                    hasSettings: Boolean(popup.effectiveEntry?.hasSettings)
                    containerType: "dock"
                    containerOrientation: popup.dockEdge === "bottom" ? "horizontal" : "vertical"
                    hostActive: popup.visible
                    widgetSize: [4, 1]
                    appearance: popup.popupAppearance
                    onPackageIdChanged: popupFlick.contentY = 0
                }
            }

            HoverHandler {
                id: popupHover
            }
        }
    }
}
