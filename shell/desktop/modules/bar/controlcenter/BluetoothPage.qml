import QtQuick
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../../shared/qml/i18n"
import "../../../../Kos/Ui"

Item {
    id: bluetoothSubmenuView
    objectName: "control-center-bluetoothpage"
    required property var service
    signal settingsRequested(string module)
    Item {
        anchors.fill: parent
        visible: !bluetoothSubmenuView.service.bluetoothPowered

        Column {
            anchors.centerIn: parent
            spacing: 8
            GlassText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.tr("Bluetooth is off")
                color: AppearanceTokens.content.glassInk()
                font { pixelSize: AppearanceTokens.typography.px(13); weight: Font.Bold; family: AppearanceTokens.typography.textFamily }
            }
            GlassText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.tr("Turn on the switch above to connect devices")
                color: AppearanceTokens.content.glassInk()
                font { pixelSize: AppearanceTokens.typography.px(11); family: AppearanceTokens.typography.textFamily }
            }
        }
    }

    Item {
        anchors.fill: parent
        visible: bluetoothSubmenuView.service.bluetoothPowered

        Item {
            id: btSectionHeader
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                leftMargin: 14
                rightMargin: 14
            }
            height: 22

            GlassText {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                text: I18n.tr("Devices")
                color: AppearanceTokens.content.glassInk()
                font { pixelSize: AppearanceTokens.typography.px(10); weight: Font.DemiBold; family: AppearanceTokens.typography.textFamily }
            }

            GlassText {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                visible: bluetoothSubmenuView.service.bluetoothDevicesRefreshInProgress
                text: I18n.tr("Refreshing…")
                color: AppearanceTokens.content.glassInk()
                font { pixelSize: AppearanceTokens.typography.px(9); family: AppearanceTokens.typography.textFamily }
            }
        }

        ListView {
            id: submenuBtList
            anchors {
                top: btSectionHeader.bottom
                topMargin: 2
                left: parent.left
                right: parent.right
                // btFooter is a sibling of this state container; use
                // local geometry rather than an invalid cross-parent
                // anchor so paired devices receive a real list height.
                bottom: parent.bottom
                leftMargin: 8
                rightMargin: 8
                bottomMargin: 46
            }
            clip: true
            spacing: 2
            model: bluetoothSubmenuView.service.bluetoothDevices

            delegate: Rectangle {
                required property var modelData
                required property int index
                width: submenuBtList.width
                height: 42
                radius: 10
                color: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                    && btRowMouse.containsMouse
                    ? (AppearanceTokens.surface.pick(AppearanceTokens.colors.surfaceContainerHigh, ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.06)))
                    : "transparent"
                Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve } }

                BundledIcon {
                    visible: !!modelData.connected
                    anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    name: "bluetooth.connected"
                    color: AppearanceTokens.content.glassInk()
                    size: 13
                }

                BundledIcon {
                    anchors { left: parent.left; leftMargin: 26; verticalCenter: parent.verticalCenter }
                    width: 16; height: 16
                    size: 16
                    name: BundledIcons.bluetoothDeviceRole(modelData.icon)
                    color: modelData.connected ? "#0a84ff" : AppearanceTokens.content.glassInk()
                }

                Column {
                    anchors {
                        left: parent.left
                        right: btBatteryArea.left
                        leftMargin: 50
                        rightMargin: btBatteryArea.hasBattery ? 8 : 0
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 1

                    GlassText {
                        width: parent.width
                        text: modelData.name || I18n.tr("Unknown device")
                        elide: Text.ElideRight
                        color: AppearanceTokens.content.glassInk()
                        font { pixelSize: AppearanceTokens.typography.px(11); weight: modelData.connected ? Font.DemiBold : Font.Normal; family: AppearanceTokens.typography.textFamily }
                    }

                    GlassText {
                        objectName: "bluetoothDeviceStatus"
                        width: parent.width
                        text: bluetoothSubmenuView.service.bluetoothDeviceStatus(modelData)
                        elide: Text.ElideRight
                        color: bluetoothSubmenuView.service.bluetoothDeviceFailed(modelData)
                            ? "#ff6b61" : AppearanceTokens.content.glassInk()
                        font { pixelSize: AppearanceTokens.typography.px(9); family: AppearanceTokens.typography.textFamily }
                    }
                }

                Item {
                    id: btBatteryArea
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    readonly property bool hasBattery: modelData.battery !== undefined && modelData.battery !== null
                    readonly property int percent: hasBattery ? Math.max(0, Math.min(100, Number(modelData.battery) || 0)) : 0
                    readonly property color levelColor: percent <= 20 ? "#ff453a" : AppearanceTokens.content.glassInk(0.85)
                    width: hasBattery ? btBatteryRow.implicitWidth : 0
                    height: 16
                    visible: hasBattery

                    Row {
                        id: btBatteryRow
                        anchors.centerIn: parent
                        spacing: 4

                        ShellBatteryIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            size: 14
                            level: btBatteryArea.percent / 100
                            color: btBatteryArea.levelColor
                            fillColor: btBatteryArea.levelColor
                        }

                        GlassText {
                            id: btBatteryText
                            anchors.verticalCenter: parent.verticalCenter
                            text: btBatteryArea.percent + "%"
                            color: btBatteryArea.percent <= 20 ? "#ff453a" : AppearanceTokens.content.glassInk()
                            font { pixelSize: AppearanceTokens.typography.px(10); weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
                        }
                    }
                }

                ControlCenterSelection {
                    pointer: btRowMouse
                    cornerRadius: 10
                    selected: !!modelData.connected
                }
                MouseArea {
                    id: btRowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !bluetoothSubmenuView.service.bluetoothDeviceChangeInProgress
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: bluetoothSubmenuView.service.setBluetoothDeviceConnected(modelData, !modelData.connected)
                }
            }

            GlassText {
                anchors.centerIn: parent
                visible: submenuBtList.count === 0 && !bluetoothSubmenuView.service.bluetoothDevicesRefreshInProgress
                text: I18n.tr("No paired devices found")
                color: AppearanceTokens.content.glassInk()
                font { pixelSize: AppearanceTokens.typography.px(11); family: AppearanceTokens.typography.textFamily }
            }

            KosKineticScroll { flickable: submenuBtList }
        }
    }

    SubmenuSettingsFooter {
        id: btFooter
        text: I18n.tr("Bluetooth settings…")
        iconName: "bluetooth.settings"
        onClicked: bluetoothSubmenuView.settingsRequested("kcm_bluetooth")
    }
}
