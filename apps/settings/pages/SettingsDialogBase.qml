import QtQuick
import "../../../shared/qml/foundation" as Foundation
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic

// Shared modal dialog surface for Applications and Services pages.
Basic.Dialog {
    id: dialog
    property var colors: null
    readonly property bool isDark: !!(colors && colors.dark)
    readonly property color cardColor: colors && colors.card !== undefined ? colors.card : (isDark ? "#25282e" : "#ffffff")
    readonly property color primaryTextColor: colors && colors.primaryText !== undefined ? colors.primaryText : "#1c1c1e"
    readonly property color secondaryTextColor: colors && colors.secondaryText !== undefined ? colors.secondaryText : "#6d6d72"
    readonly property color accentColor: colors && colors.accent !== undefined ? colors.accent : "#0a84ff"
    readonly property color dividerColor: Qt.rgba(secondaryTextColor.r, secondaryTextColor.g, secondaryTextColor.b, 0.16)
    readonly property color surfaceTint: Qt.rgba(secondaryTextColor.r, secondaryTextColor.g, secondaryTextColor.b, isDark ? 0.10 : 0.06)
    readonly property color borderColor: isDark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.09)

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 20
    topPadding: 8
    bottomPadding: 0
    spacing: 12

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, dialog.isDark ? 0.50 : 0.28)
    }

    header: Item {
        implicitHeight: dialog.title.length > 0 ? 48 : 0
        visible: dialog.title.length > 0
        Text {
            textFormat: Text.PlainText
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                leftMargin: 24
                rightMargin: 24
                topMargin: 20
            }
            text: dialog.title
            color: dialog.primaryTextColor
            font.pixelSize: Foundation.AppTheme.px(15)
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }
    }

    background: Rectangle {
        radius: 18
        color: dialog.cardColor
        border.width: 1
        border.color: dialog.borderColor
    }
}
