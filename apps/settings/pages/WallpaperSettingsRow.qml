import QtQuick
import "../components" as Controls
import Kos.Icons as Symbols

// Compatibility adapter: all label, spacing and trailing-slot geometry is canonical.
Controls.SettingsItem {
    id: row
    property var colors
    property alias label: row.title
    property bool actionable: false
    signal activated
    height: implicitHeight
    property Item activationArea: MouseArea {
        parent: row
        anchors.fill: parent
        enabled: row.actionable
        cursorShape: Qt.PointingHandCursor
        onClicked: row.activated()
    }
    Symbols.Icon {
        visible: row.actionable
        name: "chevron_right"
        color: row.colors ? row.colors.secondaryText : row.titleColor
        size: 18
    }
}
