import QtQuick
import Kos.SurfaceShape 1.0
import "../../../shared/Icons" as Symbols
import qs.desktop.modules.common
import qs.desktop.modules.dock

// macOS-style traffic lights hosted directly on the top Bar whenever the
// active window on this screen is maximized or fullscreen. Uses
// WindowControlSlot (kos_window_controls_v1 v2) so kos_bridge paints the
// exact same 4x supersampled HDR-vivid dots as windowed controls, with QML
// self-drawing as an automatic fallback.
Item {
    id: root

    property var targetScreen: null
    property string side: "left"
    readonly property bool isRightSide: side === "right"

    readonly property var activeRecord: {
        // WindowService mutates isMaximized / screenName in-place and bumps
        // placementRevision without reassigning records or activeWindowId.
        const _rev = WindowService.revision
        const _placementRev = WindowService.placementRevision
        const _records = WindowService.records
        if (!AppearanceConfigService.barMaximizedControls) return null
        if (AppearanceConfigService.windowButtonPosition !== root.side) return null
        const id = WindowService.activeWindowId
        if (!id) return null
        const record = WindowService.windowById(id)
        if (!record || record.toplevel?.minimized) return null
        if (!record.isMaximized && !record.toplevel?.fullscreen) return null
        if (root.targetScreen && record.screenName
                && record.screenName !== String(root.targetScreen.name))
            return null
        return record
    }
    readonly property bool shown: activeRecord !== null
    readonly property real expandedWidth: dotsRow.implicitWidth
    readonly property bool compositorActive: slotLoader.item?.active ?? false
    readonly property var buttonLayout: {
        if (!root.shown || dotsRow.height < 14) return []
        const y = Math.round((dotsRow.height - 14) / 2)
        // Exact 14px dots with 28px center-to-center pitch (14px gap),
        // matching StandardButtonSize / StandardButtonSpacing in kos_bridge.
        if (root.isRightSide) {
            return [
                { action: "minimize", x: 5, y: y, width: 14, height: 14 },
                { action: "maximize", x: 33, y: y, width: 14, height: 14 },
                { action: "close", x: 61, y: y, width: 14, height: 14 }
            ]
        }
        return [
            { action: "close", x: 5, y: y, width: 14, height: 14 },
            { action: "minimize", x: 33, y: y, width: 14, height: 14 },
            { action: "maximize", x: 61, y: y, width: 14, height: 14 }
        ]
    }

    // Only one WindowControlSlot may bind kos_window_controls_v1 on BarWindow's
    // wl_surface at a time; otherwise the inactive side overwrites the active
    // side with an empty layout and disables HDR compositor painting.
    Loader {
        id: slotLoader
        active: AppearanceConfigService.barMaximizedControls
            && AppearanceConfigService.windowButtonPosition === root.side
        sourceComponent: Component {
            WindowControlSlot {
                target: dotsRow
                enabled: root.shown
                buttons: root.buttonLayout
            }
        }
    }

    implicitWidth: shown ? expandedWidth : 0
    implicitHeight: 32
    width: expandedWidth
    height: parent ? parent.height : implicitHeight
    opacity: shown ? 1 : 0
    visible: opacity > 0.01

    Behavior on opacity {
        NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
    }

    Row {
        id: dotsRow
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        height: parent.height
        spacing: 4

        HoverHandler { id: clusterHover }

        Repeater {
            model: root.isRightSide
                ? [
                    { action: "minimize", fill: "#ffbc14", border: "#de9800", glyph: "minus" },
                    { action: "restore", fill: "#22d442", border: "#14b030", glyph: "square" },
                    { action: "close", fill: "#ff4d45", border: "#e0322b", glyph: "xmark" }
                ]
                : [
                    { action: "close", fill: "#ff4d45", border: "#e0322b", glyph: "xmark" },
                    { action: "minimize", fill: "#ffbc14", border: "#de9800", glyph: "minus" },
                    { action: "restore", fill: "#22d442", border: "#14b030", glyph: "square" }
                ]

            delegate: Item {
                id: btn
                required property var modelData
                width: 24
                height: dotsRow.height

                // Minimal invisible damage trigger on hover so KWin repaints
                // the HDR hover ring / glyphs immediately over the dock surface.
                Rectangle {
                    anchors.fill: parent
                    color: Qt.rgba(1, 1, 1, btnMouse.containsMouse ? 0.004 : 0.0)
                }

                Rectangle {
                    id: halo
                    visible: !root.compositorActive
                    anchors.centerIn: parent
                    width: 18
                    height: 18
                    radius: 9
                    color: "transparent"
                    border.width: 1.2
                    border.color: btnMouse.containsMouse ? btn.modelData.border : "transparent"
                    opacity: btnMouse.containsMouse ? 0.6 : 0
                    Behavior on opacity { NumberAnimation { duration: 100 } }
                }

                Rectangle {
                    id: dot
                    visible: !root.compositorActive
                    anchors.centerIn: parent
                    width: 14
                    height: 14
                    radius: 7
                    color: btn.modelData.fill
                    border.width: 0.75
                    border.color: btn.modelData.border
                    opacity: btnMouse.pressed ? 0.78 : 1.0
                    scale: btnMouse.pressed ? 0.90 : btnMouse.containsMouse ? 1.05 : 1.0
                    Behavior on scale { NumberAnimation { duration: 100 } }

                    Symbols.Icon {
                        anchors.centerIn: parent
                        size: 9
                        name: btn.modelData.glyph
                        color: "#000000"
                        opacity: clusterHover.hovered ? 0.72 : 0
                        Behavior on opacity { NumberAnimation { duration: 100 } }
                    }
                }

                MouseArea {
                    id: btnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const rec = root.activeRecord
                        if (!rec) return
                        if (btn.modelData.action === "close")
                            WindowService.closeWindow(rec.windowId)
                        else if (btn.modelData.action === "minimize")
                            WindowService.minimizeWindow(rec.windowId, true)
                        else if (btn.modelData.action === "restore")
                            WindowService.setMaximizedWindow(rec.windowId, false)
                    }
                }
            }
        }
    }
}
