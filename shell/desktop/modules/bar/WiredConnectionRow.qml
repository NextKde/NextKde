import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.common

// The wired connection above the network list, in the layout of a Wi-Fi row:
// checkmark, glyph, name. It only reports state; the settings footer leads to
// the wired profiles.
Item {
    id: row

    // NetworkService.wired: null while no cable is plugged in.
    property var connection: null
    property color foregroundColor: "#ffffff"
    property color secondaryColor: foregroundColor
    readonly property bool connected: row.connection?.deviceState === "connected"

    visible: row.connection !== null
    height: 46
    Accessible.role: Accessible.StaticText
    Accessible.name: name.text + ", " + (row.connected ? I18n.tr("Connected") + ", " : "") + details.text

    BundledIcon {
        objectName: "wired-connected"
        visible: row.connected
        anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
        name: "network.connected"
        color: row.foregroundColor
        size: 19
    }
    BundledIcon {
        anchors { left: parent.left; leftMargin: 36; verticalCenter: parent.verticalCenter }
        name: "network.ethernet"
        color: row.foregroundColor
        size: 16
    }
    Column {
        anchors {
            left: parent.left; leftMargin: 64
            right: parent.right; rightMargin: 12
            verticalCenter: parent.verticalCenter
        }
        spacing: 1

        GlassText {
            id: name
            objectName: "wired-name"
            width: parent.width
            text: row.connection?.connectionName || I18n.tr("Wired network")
            color: row.foregroundColor
            elide: Text.ElideRight
            font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
        }
        GlassText {
            id: details
            objectName: "wired-details"
            width: parent.width
            text: [row.connected ? "" : row.connection?.deviceState === "connecting"
                    ? I18n.tr("Connecting to network…") : I18n.tr("Not connected"),
                row.connection?.deviceName ?? "", row.connection?.ipv4 ?? ""]
                .filter(part => part.length > 0).join(" · ")
            color: row.secondaryColor
            elide: Text.ElideRight
            font.pixelSize: AppearanceTokens.typography.px(10)
        }
    }
}
