import QtQuick
import qs.desktop.modules.common

// 22 px status row: muted 12 px label, 50x14 pill on the trailing edge. The
// pill grows with a longer translation and with the text scale.
// The pill keeps white text in every appearance and falls back to a 16 %
// white plate when the state is unknown, matching the native scene.
Item {
    id: root
    property string title: ""
    // "up", "down" or "unknown"
    property string state: "unknown"
    property string upText: "UP"
    property string downText: "DOWN"
    property color ink: "white"
    property color mutedInk: Qt.rgba(1, 1, 1, 0.7)
    property color upColor: "#34c759"
    property color downColor: "#ff3b40"
    property string pillObjectName: ""

    implicitHeight: Math.max(22 + AppearanceTokens.typography.extra(12), pill.height + 4)

    readonly property string label: state === "up" ? upText
        : state === "down" ? downText : "—"

    Text {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, parent.width - pill.width - 4)
        text: root.title
        color: root.mutedInk
        font.pixelSize: AppearanceTokens.typography.px(12)
        elide: Text.ElideRight
        textFormat: Text.PlainText
    }
    Rectangle {
        id: pill
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(Math.max(0, root.width), Math.max(50, Math.ceil(pillLabel.implicitWidth) + 8))
        height: Math.max(14, Math.ceil(pillLabel.implicitHeight) + 2)
        radius: 4
        color: root.state === "up" ? root.upColor
            : root.state === "down" ? root.downColor : Qt.rgba(1, 1, 1, 0.16)
        Text {
            id: pillLabel
            objectName: root.pillObjectName
            anchors.centerIn: parent
            width: Math.max(0, pill.width - 8)
            elide: Text.ElideRight
            text: root.label
            color: "white"
            font.pixelSize: AppearanceTokens.typography.px(10)
            font.weight: Font.DemiBold
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
        }
    }
}
