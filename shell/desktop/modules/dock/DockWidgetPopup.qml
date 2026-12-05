import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import "../../../Kos/Ui"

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
    readonly property bool traceEnabled: Quickshell.env("KOS_DOCK_HOVER_DEBUG") === "1"

    function traceState(event) {
        if (!traceEnabled)
            return
        Qt.callLater(() => {
            const item = popupHost.widgetItem
            console.warn("[DockHover] popup-" + event + " " + JSON.stringify({
                edge: popup.dockEdge,
                selectedPackage: popup.packageEntry?.id ?? "",
                effectivePackage: popup.effectiveEntry?.id ?? "",
                requestedOpen: popup.requestedOpen,
                effectiveOpen: popup.effectiveOpen,
                visible: popup.visible,
                revealProgress: popup.revealProgress,
                contentOpacity: popup.contentItem.opacity,
                loadEntry: popupHost.widgetEntry,
                hasError: popupHost.hasError,
                error: popupHost.errorMessage,
                itemPresent: Boolean(item),
                itemSource: popupHost.widgetItemSource,
                itemIdentity: item ? String(item) : "",
                itemParent: item?.parent ? String(item.parent) : "",
                itemInContainer: popupHost.widgetItemInContainer,
                itemGeometry: item ? {
                    x: item.x, y: item.y, width: item.width, height: item.height,
                    implicitHeight: item.implicitHeight,
                    visible: item.visible, opacity: item.opacity
                } : null,
                hostWidth: popupHost.width,
                hostHeight: popupHost.height,
                preferredHeight: popupHost.preferredContentHeight,
                viewportWidth: popupFlick.width,
                viewportHeight: popupFlick.height,
                contentHeight: popupFlick.contentHeight,
                contentY: popupFlick.contentY
            }))
        })
    }

    Component.onCompleted: traceState("ready")
    Connections {
        target: popup.traceEnabled ? popup : null
        function onRevealProgressChanged() {
            if (popup.revealProgress === 0 || popup.revealProgress === 1)
                popup.traceState("reveal-settled")
        }
    }
    onPackageEntryChanged: {
        if (packageEntry) _latchedEntry = packageEntry
        traceState("selection")
    }
    onVisibleChanged: {
        if (!visible && !requestedOpen) _latchedEntry = null
        traceState("visibility")
    }

    readonly property bool pointerInside: popupHover.hovered
    readonly property int fixedPopupWidth: 300
    readonly property int minPopupHeight: 72
    readonly property int maxPopupHeight: 480
    readonly property real rawDesiredHeight: popupHost.preferredContentHeight > 0
        ? popupHost.preferredContentHeight : 160
    readonly property int clampedHeight: Math.round(
        Math.max(minPopupHeight, Math.min(maxPopupHeight, rawDesiredHeight)))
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
    implicitHeight: clampedHeight
    color: "transparent"
    grabFocus: false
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

    function requestClose() { hide() }

    Item {
        id: panel
        anchors.fill: parent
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
                    instanceId: "dock:" + String(popup.effectiveEntry?.id ?? "")
                    widgetEntry: (popup.visible || popup.requestedOpen) && popup.effectiveEntry?.hasPopup
                        ? String(popup.effectiveEntry?.popupEntry ?? "") : ""
                    packageRevision: String(popup.effectiveEntry?.revision ?? "")
                    containerType: "dock"
                    containerOrientation: popup.dockEdge === "bottom" ? "horizontal" : "vertical"
                    hostActive: popup.visible
                    widgetSize: [4, 1]
                    appearance: popup.popupAppearance
                    onPackageIdChanged: popupFlick.contentY = 0
                }

                Connections {
                    target: popup.traceEnabled ? popupHost : null
                    function onWidgetEntryChanged() { popup.traceState("load-entry") }
                    function onWidgetItemChanged() { popup.traceState("load-item") }
                    function onHasErrorChanged() { popup.traceState("load-error") }
                }
            }

            HoverHandler {
                id: popupHover
            }
        }
    }
}
