import QtQuick
import "../../../shared/qml/foundation" as Foundation
import QtQuick.Layouts
import QtQuick.Controls.Basic as Basic
import "../../../shared/qml/controls" as LiquidControls
import "../../../shared/qml/i18n"

// App Store list row: artwork, identity with hover highlight, and one primary capsule action.
Item {
    id: entry
    required property var colors
    property string title: ""
    property string description: ""
    property string category: ""
    property string iconName: "grid"
    property url iconSource: ""
    property real iconInset: 0
    property color iconColor: "#5b7cfa"
    property string actionText: ""
    property bool actionEnabled: true
    // A brief inventory read can lock input without changing availability.
    property bool actionAvailable: actionEnabled
    property bool actionLoading: false
    property string actionObjectName: ""
    readonly property color accentColor: colors && colors.accent !== undefined ? colors.accent : "#0a84ff"
    readonly property color secondaryColor: colors && colors.secondaryText !== undefined ? colors.secondaryText : "#6d6d72"
    signal detailsRequested
    signal activated
    implicitWidth: 300
    implicitHeight: body.implicitHeight

    data: [MouseArea {
        anchors.fill: parent
        onClicked: mouse => {
            const actionPoint = action.mapFromItem(entry, mouse.x, mouse.y);
            // Leave action buttons and locked cards inert for detail requests,
            // including when the action button is disabled.
            if (!identity.enabled || action.contains(actionPoint)) return;
            entry.detailsRequested();
        }
    }, ColumnLayout {
        id: body
        x: 0
        y: 0
        width: entry.width
        spacing: 12
        RowLayout {
            Layout.fillWidth: true
            spacing: 0
            Basic.Button {
                id: identity
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 60 + 2 * Foundation.AppTheme.extra(13)
                leftPadding: 8
                rightPadding: 8
                topPadding: 8
                bottomPadding: 8
                hoverEnabled: identity.enabled
                objectName: entry.actionObjectName + "Details"
                Accessible.name: entry.title + ": " + I18n.tr("Details")
                onClicked: entry.detailsRequested()
                background: Rectangle {
                    radius: 10
                    color: !identity.enabled
                        ? "transparent"
                        : identity.down
                        ? Qt.rgba(entry.secondaryColor.r, entry.secondaryColor.g, entry.secondaryColor.b, 0.14)
                        : identity.hovered
                        ? Qt.rgba(entry.secondaryColor.r, entry.secondaryColor.g, entry.secondaryColor.b, 0.08)
                        : "transparent"
                    border.width: identity.visualFocus ? 2 : 0
                    border.color: entry.accentColor
                    Behavior on color { ColorAnimation { duration: 120 } }
                }
                contentItem: RowLayout {
                    spacing: 12
                    Item {
                        id: artwork
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 44
                        Layout.alignment: Qt.AlignVCenter
                        Image {
                            anchors.centerIn: parent
                            width: parent.width / (1 - 2 * entry.iconInset)
                            height: width
                            source: entry.iconSource
                            sourceSize: Qt.size(132, 132)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                        }
                        Rectangle {
                            visible: !entry.iconSource.toString().length
                            anchors.fill: parent
                            radius: 10
                            color: entry.iconColor
                            LiquidControls.VectorIcon {
                                anchors.centerIn: parent
                                size: 24
                                name: entry.iconName
                                color: "white"
                            }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 2
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            text: entry.title
                            color: entry.colors.primaryText
                            font.pixelSize: Foundation.AppTheme.px(13)
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            text: entry.description
                            color: entry.colors.secondaryText
                            font.pixelSize: Foundation.AppTheme.px(11)
                            elide: Text.ElideRight
                        }
                    }
                }
            }
            Basic.Button {
                id: action
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 10
                Layout.preferredWidth: Math.max(54, actionContent.implicitWidth + 22)
                implicitHeight: 26 + Foundation.AppTheme.extra(11)
                padding: 0
                objectName: entry.actionObjectName
                text: entry.actionText
                enabled: entry.actionEnabled
                hoverEnabled: action.enabled
                Accessible.name: entry.title + ": " + text
                onClicked: entry.activated()
                contentItem: Item {
                    implicitWidth: actionContent.implicitWidth
                    implicitHeight: actionContent.implicitHeight
                    Row {
                        id: actionContent
                        anchors.centerIn: parent
                        spacing: 5
                        LoadingSpinner {
                            objectName: entry.actionObjectName + "Spinner"
                            visible: entry.actionLoading
                            running: entry.actionLoading
                            size: 12
                            color: entry.accentColor
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            textFormat: Text.PlainText
                            id: actionLabel
                            text: action.text
                            color: entry.actionLoading
                                ? entry.accentColor
                                : (action.enabled && entry.actionAvailable)
                                ? entry.accentColor
                                : Qt.rgba(entry.secondaryColor.r, entry.secondaryColor.g, entry.secondaryColor.b, 0.6)
                            font.pixelSize: Foundation.AppTheme.px(11)
                            font.weight: Font.DemiBold
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
                background: Rectangle {
                    radius: height / 2
                    color: entry.actionLoading
                        ? Qt.rgba(entry.accentColor.r, entry.accentColor.g, entry.accentColor.b, 0.12)
                        : (action.enabled && entry.actionAvailable)
                        ? Qt.rgba(entry.accentColor.r, entry.accentColor.g, entry.accentColor.b,
                            action.down ? 0.24 : action.hovered ? 0.18 : 0.12)
                        : Qt.rgba(entry.secondaryColor.r, entry.secondaryColor.g, entry.secondaryColor.b, 0.10)
                    border.width: action.visualFocus ? 2 : 0
                    border.color: entry.accentColor
                    Behavior on color { ColorAnimation { duration: 120 } }
                }
            }
        }
    }]
}
