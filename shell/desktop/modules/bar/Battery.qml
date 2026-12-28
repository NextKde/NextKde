import Quickshell
import Quickshell.Services.UPower
import QtQuick
import QtQuick.Effects
import "../../../shared/qml/i18n"
import qs.desktop.modules.dock
import qs.desktop.modules.common
import "../../../Kos/Ui"

// Compact battery indicator using the same monochrome ink as other status cells.
Item {
    id: root

    signal panelToggleRequested()
    property bool panelOpen: false
    property bool dockHosted: false
    property string dockEdge: "bottom"
    property bool verticalDock: false
    property real iconSize: 18
    rotation: verticalDock ? -90 : 0
    readonly property color dockTintColor: ThemeService.barInk
    // Keep the existing contrast treatment over the wallpaper.
    readonly property bool iconOutlined: AppearanceTokens.isDarkTheme && !AppearanceTokens.bar.macStyle

    implicitWidth: Math.max(24, iconSize + 4)
    implicitHeight: Math.max(24, iconSize + 3)
    width: implicitWidth
    height: implicitHeight

    SelectionHighlight {
        objectName: "battery-status-selection-highlight"
        anchors.fill: parent
        cornerRadius: 8
        enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
        hovered: hoverArea.containsMouse || hoverArea.activeFocus
        pressed: hoverArea.pressed
        selected: root.panelOpen
        dark: AppearanceTokens.isDarkTheme
    }

    ShellBatteryIcon {
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize
        size: root.iconSize
        level: root.batteryDevice.ready ? root.level : 0
        charging: root.isCharging
        color: root.dockTintColor
        fillColor: root.fillColor
        chargeColor: root.boltColor
        scale: hoverArea.pressed ? 0.90 : hoverArea.containsMouse ? 1.06 : 1
        Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
        layer.enabled: root.iconOutlined
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Qt.rgba(0, 0, 0, 0.40)
            shadowBlur: 0.22
        }
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.panelToggleRequested()
    }

    StatusTooltip {
        anchorItem: root
        shown: hoverArea.containsMouse && batteryDevice.ready && !root.panelOpen
        dockHosted: root.dockHosted
        dockEdge: root.dockEdge
        primaryText: root.statusText
    }

    // Injectable, like the device of the panel.
    property var batteryDevice: UPower.displayDevice
    readonly property real level: batteryDevice.ready
        ? Math.max(0, Math.min(1, batteryDevice.percentage))
        : 0
    readonly property int percent: Math.round(level * 100)
    // Plugged in below a charge limit is not charging. Same words as the panel.
    readonly property string statusText: (batteryDevice.state === UPowerDeviceState.Charging
            ? I18n.tr("Charging · %1%")
        : batteryDevice.state === UPowerDeviceState.PendingCharge ? I18n.tr("On hold · %1%")
        : batteryDevice.state === UPowerDeviceState.FullyCharged ? I18n.tr("Fully charged · %1%")
        : I18n.tr("Battery · %1%")).arg(percent)
    // The bolt also stands for a charger that is connected but on hold.
    readonly property bool isCharging: batteryDevice.ready
        && (batteryDevice.state === UPowerDeviceState.Charging
            || batteryDevice.state === UPowerDeviceState.PendingCharge)
    readonly property color fillColor: ThemeService.barInk
    readonly property color boltColor: ThemeService.barInk
}
