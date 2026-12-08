import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import "../../../shared/qml/i18n"
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../Kos/Ui"

// Passive first-stage network indicator. Wi-Fi uses the same live signal
// glyph as the power controls; Ethernet keeps its dedicated cable icon.
Item {
    id: root

    signal panelToggleRequested()
    property bool panelOpen: false
    property bool sharedPanelOpen: false
    property bool dockHosted: false
    property string dockEdge: "bottom"
    property bool verticalDock: false
    property real iconSize: 18
    rotation: verticalDock ? -90 : 0

    // Reserve the same visual footprint as the adjacent status glyphs while
    // allowing differently proportioned system-theme icons to stay centred.
    implicitWidth: Math.max(24, iconSize + 4)
    implicitHeight: 24
    width: implicitWidth
    height: implicitHeight
    visible: NetworkService.available

    // A local TUN/proxy can make NetworkManager's internet probe return
    // "limited" despite a working Wi-Fi connection. Keep connection state
    // authoritative and warn only for captive/no-route states.
    readonly property bool hasIssue: NetworkService.connectivity === "portal"
        || (NetworkService.deviceState === "connected"
            && NetworkService.connectivity === "none")
    readonly property bool connected: NetworkService.deviceState === "connected"
    readonly property color statusIconColor: ThemeService.barInk
    // The readability edge both glyphs carry is dropped while the mac-style
    // ground paints a plate under them.
    readonly property bool outlined: AppearanceTokens.isDarkTheme
        && !AppearanceTokens.bar.macStyle

    SelectionHighlight {
        objectName: "network-status-selection-highlight"
        anchors.fill: parent
        cornerRadius: 8
        enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
        hovered: hoverArea.containsMouse || hoverArea.activeFocus
        pressed: hoverArea.pressed
        selected: root.panelOpen
        dark: AppearanceTokens.isDarkTheme
    }

    BundledIcon {

        // Same readability edge the bar text carries (Text.Outline).

        outlined: root.outlined

        outlineColor: Qt.rgba(0, 0, 0, 0.40)
        id: networkGlyph
        visible: NetworkService.connectionType === "ethernet"
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize
        size: root.iconSize
        name: "network.ethernet"
        color: root.statusIconColor
        opacity: root.connected ? 1.0 : 0.68
        scale: hoverArea.pressed ? 0.90 : hoverArea.containsMouse ? 1.06 : 1
        Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
    }

    WifiSignalIcon {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 2
        visible: NetworkService.connectionType !== "ethernet"
        width: root.iconSize
        height: root.iconSize
        wifiEnabled: NetworkService.wifiEnabled
        connected: root.connected
            && NetworkService.connectionType === "wifi"
        signalStrength: NetworkService.signalStrength
        glyphColor: root.statusIconColor
        opacity: root.connected ? 1.0 : 0.68
        scale: hoverArea.pressed ? 0.90 : hoverArea.containsMouse ? 1.06 : 1
        Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: root.outlined
            shadowColor: Qt.rgba(0, 0, 0, 0.82)
            shadowOpacity: 0.62
            shadowBlur: 0.32
            shadowVerticalOffset: 0.7
            shadowScale: 1.04
        }
    }

    Rectangle {
        // Preserve the connection medium icon and add only a tiny warning
        // badge; replacing it with a generic offline mark hides useful info.
        visible: root.hasIssue
        width: 6
        height: 6
        radius: width / 2
        anchors { right: parent.right; bottom: parent.bottom }
        color: NetworkService.connectivity === "none" ? "#ff9f0a" : "#ffb340"
        border.width: 1
        border.color: Qt.rgba(0, 0, 0, 0.35)
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: root.panelToggleRequested()
    }

    StatusTooltip {
        anchorItem: root
        shown: hoverArea.containsMouse && !root.sharedPanelOpen
        dockHosted: root.dockHosted
        dockEdge: root.dockEdge
        minimumWidth: 150
        primaryText: root.connected
            ? (NetworkService.connectionType === "ethernet"
                ? I18n.tr("Wired network") : (NetworkService.ssid || "Wi‑Fi"))
            : (NetworkService.deviceState === "connecting"
                ? I18n.tr("Connecting to network…") : I18n.tr("Network disconnected"))
        secondaryText: !root.connected ? "" : (root.hasIssue
            ? (NetworkService.connectivity === "portal"
                ? I18n.tr("Web sign-in required")
                : I18n.tr("Limited connectivity, no internet access"))
            : ((NetworkService.ipv4.length > 0
                ? I18n.tr("Connected · %1").arg(NetworkService.ipv4)
                : I18n.tr("Connected to the internet"))
                // The rate snapshot comes from NetworkService's own sampling,
                // so this stays live in both the top Bar and the Dock host.
                + (NetworkService.deviceName
                    ? " · ↓" + NetworkService.formatRate(NetworkService.downloadBytesPerSecond)
                    + " ↑" + NetworkService.formatRate(NetworkService.uploadBytesPerSecond)
                    : "")))
    }

}
