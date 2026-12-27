import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../../shared/qml/i18n"
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.platform
import "../../../Kos/Ui"

// First Bluetooth picker stage: known/paired devices can be connected or
// disconnected here. Pairing discovery and PIN workflows stay out of this
// compact popup until their full interaction can be implemented safely.
AnimatedPopupWindow {
    id: panel

    property Item anchorItem: null
    property bool dockHosted: false
    property string dockEdge: "bottom"
    implicitWidth: 300 + 15 * AppearanceTokens.typography.extra(12)
    implicitHeight: 340
    color: "transparent"
    grabFocus: true
    motionOrigin: !dockHosted ? Item.Top
        : dockEdge === "left" ? Item.Left
        : dockEdge === "right" ? Item.Right : Item.Bottom
    PopupAnchorBinding { popupAnchor: panel.anchor; sourceItem: panel.anchorItem }

    anchor {
        edges: !panel.dockHosted ? Edges.Bottom
            : panel.dockEdge === "left" ? Edges.Right
            : panel.dockEdge === "right" ? Edges.Left : Edges.Top
        gravity: !panel.dockHosted ? Edges.Bottom
            : panel.dockEdge === "left" ? Edges.Right
            : panel.dockEdge === "right" ? Edges.Left : Edges.Top
        margins.top: panel.dockHosted
            && panel.dockEdge === "bottom" ? -6 : 0
        margins.bottom: panel.dockHosted ? 0 : -6
        margins.left: panel.dockHosted
            && panel.dockEdge === "right" ? -6 : 0
        margins.right: panel.dockHosted
            && panel.dockEdge === "left" ? -6 : 0
    }

    // Real liquid glass: compositor blur region so windows behind the device
    // list are visible through the glass. The panel owns the rounded mask and
    // its exact SurfaceShape below; a hand-written stepped region would only
    // approximate the corner and drop the shape declaration.
    readonly property int blurRadius: Math.max(1, Math.min(20, Math.floor(300 / 2)))
    BackgroundEffect.blurRegion: (panel.visible && panel.revealProgress > 0
        && (AppearanceConfigService.effectiveBarBlur > 0.005
            || AppearanceConfigService.effectiveBarLiquid > 0.005))
        ? surface.blurRegion : null

    function open(item) {
        anchorItem = item
        show()
        ControlCenterService.refresh()
        ControlCenterService.refreshBluetoothDevices()
    }

    function close() {
        hide()
    }

    onClosed: if (requestedOpen) close()

    Connections {
        target: ScreenLifecycle
        function onOutputAvailableChanged() {
            if (!ScreenLifecycle.outputAvailable)
                panel.close()
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: panel.requestedOpen
        onActivated: panel.close()
    }

    function openBluetoothSettings() {
        close()
        PlatformClient.request("settings.open", { module: "kcm_bluetooth" },
            function(response) {
                if (!response?.ok)
                    console.warn("[Bluetooth] settings unavailable: "
                        + (response?.error?.message || "platform unavailable"))
            })
    }

    Connections {
        target: ControlCenterService
        function onBluetoothPoweredChanged() {
            if (panel.visible && ControlCenterService.bluetoothPowered)
                ControlCenterService.refreshBluetoothDevices()
        }
    }

    LiquidGlassPanel {
        id: surface
        anchors.fill: parent
        radius: panel.blurRadius
        cornerExponent: AppearanceTokens.shape.cornerExponent
        baseColor: ThemeService.backgroundColor
        surfaceOpacity: 1.0
        ambientPrimary: WallpaperColorSource.primary
        ambientSecondary: WallpaperColorSource.secondary
        ambientStrength: 0.35 * AppearanceTokens.glass.ambientMultiplier
        material: "thick"
        // The bar popups all carry the control-center card's scrim
        // posture. Without it this panel was one of the only bar surfaces whose
        // glass never darkened over a bright backdrop, so its white labels sat
        // on raw glass while every neighbouring panel was scrimmed.
        scrimEnabled: AppearanceTokens.surface.usesBackdrop
        scrimLevel: AppearanceTokens.bar.popupScrimLevel
        adaptiveDarkScrim: true

        ListView {
            id: deviceList
            anchors { left: parent.left; right: parent.right; top: parent.top; bottom: settingsFooter.top; leftMargin: 8; rightMargin: 8; topMargin: 8; bottomMargin: 0 }
            clip: true
            spacing: 2
            model: ControlCenterService.bluetoothPowered ? ControlCenterService.bluetoothDevices : []
            delegate: Rectangle {
                required property var modelData
                width: deviceList.width
                height: 46
                radius: 11
                color: devicePointer.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"
                Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.fast.duration; easing.type: AppearanceTokens.motion.enterCurve } }
                BundledIcon {
                    width: 18; height: 18
                    size: 18
                    anchors { left: parent.left; leftMargin: 31; verticalCenter: parent.verticalCenter }
                    name: BundledIcons.bluetoothDeviceRole(modelData.icon)
                    color: surface.foregroundColor
                }
                BundledIcon {
                    visible: modelData.connected
                    anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    name: "bluetooth.connected"
                    color: surface.foregroundColor
                    outlined: true; outlineColor: Qt.rgba(0, 0, 0, 0.50)
                    size: 18
                }
                Text {
                    anchors {
                        left: parent.left
                        right: panelBatteryArea.left
                        leftMargin: 58
                        rightMargin: panelBatteryArea.hasBattery ? 8 : 0
                        verticalCenter: parent.verticalCenter
                        verticalCenterOffset: panelDeviceStatus.visible ? -8 : 0
                    }
                    text: modelData.name
                    elide: Text.ElideRight
                    color: surface.foregroundColor
                    style: Text.Outline; styleColor: Qt.rgba(0, 0, 0, 0.50)
                    font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                    textFormat: Text.PlainText
                }
                Item {
                    id: panelBatteryArea
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    readonly property bool hasBattery: modelData.battery !== undefined && modelData.battery !== null
                    readonly property int percent: hasBattery ? Math.max(0, Math.min(100, Number(modelData.battery) || 0)) : 0
                    readonly property color levelColor: percent <= 20 ? "#ff453a" : surface.foregroundColor
                    width: hasBattery ? panelBatteryRow.implicitWidth : 0
                    height: 18
                    visible: hasBattery

                    Row {
                        id: panelBatteryRow
                        anchors.centerIn: parent
                        spacing: 4

                        ShellBatteryIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            size: 15
                            level: panelBatteryArea.percent / 100
                            color: panelBatteryArea.levelColor
                            fillColor: panelBatteryArea.levelColor
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: panelBatteryArea.percent + "%"
                            color: panelBatteryArea.levelColor
                            style: Text.Outline; styleColor: Qt.rgba(0, 0, 0, 0.50)
                            font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.Medium }
                        }
                    }
                }
                Text {
                    id: panelDeviceStatus
                    readonly property bool failed: ControlCenterService.bluetoothDeviceFailed(modelData)
                    // The connected mark covers the settled states.
                    visible: failed || modelData.address === ControlCenterService.bluetoothChangingAddress
                    anchors {
                        left: parent.left
                        right: panelBatteryArea.left
                        leftMargin: 58
                        rightMargin: panelBatteryArea.hasBattery ? 8 : 0
                        verticalCenter: parent.verticalCenter
                        verticalCenterOffset: 9
                    }
                    text: ControlCenterService.bluetoothDeviceStatus(modelData)
                    elide: Text.ElideRight
                    color: failed ? "#ff6b61" : surface.foregroundColor
                    style: Text.Outline; styleColor: Qt.rgba(0, 0, 0, 0.50)
                    font.pixelSize: AppearanceTokens.typography.px(10)
                }
                MouseArea {
                    id: devicePointer
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !ControlCenterService.bluetoothDeviceChangeInProgress
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: ControlCenterService.setBluetoothDeviceConnected(modelData, !modelData.connected)
                }
            }
            GlassText {
                anchors.centerIn: parent
                visible: ControlCenterService.bluetoothPowered
                    && !ControlCenterService.bluetoothDevicesRefreshInProgress
                    && ControlCenterService.bluetoothDevices.length === 0
                text: I18n.tr("No paired devices found")
                color: surface.secondaryForegroundColor
                opacity: 0.52
                font.pixelSize: AppearanceTokens.typography.px(12)
            }
            GlassText {
                anchors.centerIn: parent
                // Devices already listed stay readable during a refresh.
                visible: ControlCenterService.bluetoothDevicesRefreshInProgress
                    && deviceList.count === 0
                text: I18n.tr("Refreshing…")
                color: surface.secondaryForegroundColor
                opacity: 0.52
                font.pixelSize: AppearanceTokens.typography.px(12)
            }
            GlassText {
                anchors.centerIn: parent
                visible: !ControlCenterService.bluetoothPowered
                text: I18n.tr("Bluetooth is off")
                color: surface.secondaryForegroundColor
                opacity: 0.52
                font.pixelSize: AppearanceTokens.typography.px(12)
            }
        }

        Item {
            id: settingsFooter
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 50
            Rectangle {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 1
                color: Qt.rgba(1, 1, 1, 0.16)
            }
            Text {
                anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
                text: I18n.tr("Bluetooth settings…")
                color: surface.foregroundColor
                style: Text.Outline
                styleColor: Qt.rgba(0, 0, 0, 0.50)
                font { pixelSize: AppearanceTokens.typography.px(14); weight: Font.DemiBold }
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: panel.openBluetoothSettings()
            }
        }
    }
}
