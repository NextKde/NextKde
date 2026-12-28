import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.common

// Takes the place of the network list while the Wi-Fi radio is off. An empty
// list looks the same as "nothing found", and the panel has no radio switch of
// its own, so this both says why it is empty and offers the way back.
Column {
    id: notice

    // NetworkService, or a stand-in for it in tests.
    required property var network
    property color foregroundColor: "#ffffff"
    property color secondaryColor: foregroundColor

    visible: !notice.network.wifiEnabled
    spacing: 10

    GlassText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: I18n.tr("Wi‑Fi is off")
        color: notice.foregroundColor
        font { pixelSize: AppearanceTokens.typography.px(13); weight: Font.DemiBold }
    }

    Rectangle {
        id: turnOnButton
        objectName: "wifi-turn-on"
        anchors.horizontalCenter: parent.horizontalCenter
        width: turnOnLabel.implicitWidth + 28
        height: 28 + AppearanceTokens.typography.extra(12)
        radius: height / 2
        color: turnOnMouse.pressed ? "#0069d1" : "#0a84ff"
        opacity: notice.network.wifiToggleInProgress ? 0.6 : 1.0

        Accessible.role: Accessible.Button
        Accessible.name: turnOnLabel.text
        Accessible.onPressAction: notice.network.setWifiEnabled(true)

        ShellText {
            id: turnOnLabel
            anchors.centerIn: parent
            text: I18n.tr("Turn on")
            color: "#ffffff"
            font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
        }

        MouseArea {
            id: turnOnMouse
            anchors.fill: parent
            enabled: !notice.network.wifiToggleInProgress
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: notice.network.setWifiEnabled(true)
        }
    }

    GlassText {
        objectName: "wifi-turn-on-error"
        anchors.horizontalCenter: parent.horizontalCenter
        visible: text.length > 0
        width: notice.width
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: notice.network.wifiToggleError
        color: notice.secondaryColor
        font.pixelSize: AppearanceTokens.typography.px(11)
    }
}
