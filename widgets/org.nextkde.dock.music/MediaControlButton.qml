import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic

// Package-local counterpart of the Shell's MediaControlButton. Keep the Dock
// desktop and SDK example copies identical; packages work outside Quickshell.
AbstractButton {
    id: root
    property string iconName: "play"
    property bool primary: false
    property bool busy: false
    property real iconSize: primary ? 18 : 16
    property color ink: "white"
    property color fill: Qt.rgba(1, 1, 1, primary ? 0.20 : 0.09)
    property real discInset: primary ? 2 : 6

    implicitWidth: 36
    implicitHeight: 36
    padding: 0
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    Accessible.name: text
    opacity: enabled ? 1 : 0.32
    Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
    background: Item {}
    contentItem: Item {
        Item {
            id: disc
            objectName: "media-control-disc"
            anchors.centerIn: parent
            width: Math.max(16, root.width - root.discInset)
            height: Math.max(16, root.height - root.discInset)
            scale: root.down ? 0.94 : 1
            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutCubic } }
            Rectangle {
                anchors.fill: parent
                radius: Math.min(width, height) / 2
                color: root.fill
                border.width: root.visualFocus ? 2 : 0
                border.color: root.ink
                Rectangle {
                    objectName: "media-control-feedback"
                    anchors.fill: parent
                    radius: parent.radius
                    color: root.ink
                    opacity: root.down ? 0.14 : root.hovered ? 0.08 : 0
                    Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                }
            }
            Basic.BusyIndicator {
                anchors.centerIn: parent
                width: parent.height; height: width
                running: root.busy
                visible: running
            }
            MediaIcon {
                objectName: "media-control-icon"
                anchors.centerIn: parent
                width: root.iconSize; height: width
                name: root.iconName
                color: root.ink
                visible: !root.busy
            }
        }
    }
    HoverHandler { cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }
    ToolTip.visible: hovered && enabled
    ToolTip.delay: 650
    ToolTip.text: text
}
