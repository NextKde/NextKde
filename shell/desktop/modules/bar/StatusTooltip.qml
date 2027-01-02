import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Edge-aware tooltip shared by built-in status items. A PopupWindow is used
// instead of Qt Quick Controls ToolTip because tray items can live in separate
// layer-shell windows on any Dock edge.
AnimatedPopupWindow {
    id: root

    property Item anchorItem: null
    property bool shown: false
    property bool dockHosted: false
    property string dockEdge: "bottom"
    property string primaryText: ""
    property string secondaryText: ""
    property int minimumWidth: 0

    requestedOpen: root.shown && ScreenLifecycle.outputAvailable && root.anchorItem !== null
        && !WindowService.xdgPopupBreaksShowingDesktop
    motionOrigin: !root.dockHosted ? Item.Top
        : root.dockEdge === "left" ? Item.Left
        : root.dockEdge === "right" ? Item.Right : Item.Bottom
    implicitWidth: Math.max(root.minimumWidth, tooltipColumn.implicitWidth + 18)
    implicitHeight: tooltipColumn.implicitHeight + 12
    color: "transparent"
    // motion-exception: retain near-instant tooltip fades (both directions).
    openDuration: 70
    closeDuration: 70
    mask: Region { item: null }

    PopupAnchorBinding { popupAnchor: root.anchor; sourceItem: root.anchorItem }

    anchor {
        edges: !root.dockHosted ? Edges.Bottom
            : root.dockEdge === "left" ? Edges.Right
            : root.dockEdge === "right" ? Edges.Left : Edges.Top
        gravity: !root.dockHosted ? Edges.Bottom
            : root.dockEdge === "left" ? Edges.Right
            : root.dockEdge === "right" ? Edges.Left : Edges.Top
        margins.top: root.dockHosted && root.dockEdge === "bottom" ? 4 : 0
        margins.bottom: root.dockHosted ? 0 : 4
        margins.left: root.dockHosted && root.dockEdge === "right" ? 4 : 0
        margins.right: root.dockHosted && root.dockEdge === "left" ? 4 : 0
    }

    BackgroundEffect.blurRegion: root.visible && AppearanceTokens.surface.usesBackdrop
        ? tooltipSurface.blurRegion : null

    ControlCenterGlass {
        id: tooltipSurface
        anchors.fill: parent
        radius: 7

        Column {
            id: tooltipColumn
            anchors.centerIn: parent
            spacing: 3

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.primaryText
                color: tooltipSurface.foregroundColor
                font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                textFormat: Text.PlainText
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.secondaryText.length > 0
                text: root.secondaryText
                color: tooltipSurface.secondaryForegroundColor
                font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(10); weight: Font.Medium }
                textFormat: Text.PlainText
            }
        }
    }
}
