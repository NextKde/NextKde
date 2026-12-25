import QtQuick
import "../../../shared/qml/foundation" as Foundation
import Kos.Demo as Demo

// Compact text action shared by settings pages.
Demo.LiquidActionButton {
    id: button
    property alias label: button.text
    property var colors
    property bool emphasized: false
    property bool loading: false
    materialForm: true
    implicitHeight: 24 + Foundation.AppTheme.extra(11)
    cornerRadius: 6
    highlighted: emphasized
    hoverEnabled: button.enabled
    contentItem: Item {
        implicitWidth: contentRow.implicitWidth
        implicitHeight: contentRow.implicitHeight
        Row {
            id: contentRow
            anchors.centerIn: parent
            spacing: 6
            LoadingSpinner {
                visible: button.loading
                running: button.loading
                size: 13
                color: button.accentColor || button.textColor
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                id: buttonLabel
                textFormat: Text.PlainText
                text: button.text
                font.family: button.font.family
                font.weight: button.font.weight
                font.pixelSize: Foundation.AppTheme.px(11)
                color: button.textColor
                elide: Text.ElideRight
                SettingsTextRendering { target: buttonLabel }
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
