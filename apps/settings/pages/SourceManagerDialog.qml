import QtQuick
import "../../../shared/qml/foundation" as Foundation
import QtQuick.Controls
import QtQuick.Layouts
import "../../../shared/qml/i18n"
import "../components" as Controls

SettingsDialogBase {
    id: sourceDialog
    objectName: "appUpdateSettingsDialog"
    property var page: null
    property string modeError: ""

    onOpened: modeError = ""

    width: Math.min(640, parent ? parent.width - 32 : 640)
    implicitHeight: header.implicitHeight + topPadding + contentItem.implicitHeight
        + bottomPadding + footer.implicitHeight + spacing * 2
    height: Math.min(implicitHeight, parent ? parent.height - 32 : 700)
    padding: 20
    topPadding: 8
    bottomPadding: 0
    spacing: 10
    title: I18n.tr("Update settings")

    footer: Item {
        implicitHeight: 58
        Controls.SettingsTextButton {
            anchors {
                right: parent.right
                bottom: parent.bottom
                rightMargin: 20
                bottomMargin: 16
            }
            label: I18n.tr("Close")
            colors: sourceDialog.colors
            implicitHeight: 30
            cornerRadius: 15
            onClicked: sourceDialog.reject()
        }
    }

    contentItem: Flickable {
        implicitHeight: contentHeight
        clip: true
        contentWidth: width
        contentHeight: sourceContent.implicitHeight + 16
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: sourceContent
            width: parent.width
            spacing: 14

            // Update preferences card.
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: prefsCol.implicitHeight + 20
                radius: 12
                color: sourceDialog.surfaceTint
                ColumnLayout {
                    id: prefsCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 10
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: I18n.tr("Automatically check for updates")
                            color: sourceDialog.primaryTextColor
                            font.pixelSize: Foundation.AppTheme.px(12)
                            wrapMode: Text.Wrap
                        }
                        Controls.SettingsSwitch {
                            enabled: !!(page && page.store)
                            checked: page && page.store ? !!page.store.automaticUpdates : true
                            accentColor: sourceDialog.accentColor
                            trackColor: sourceDialog.dividerColor
                            onToggled: checked => { if (page && page.store) page.store.automaticUpdates = checked }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: I18n.tr("Show update notifications")
                            color: sourceDialog.primaryTextColor
                            font.pixelSize: Foundation.AppTheme.px(12)
                            wrapMode: Text.Wrap
                        }
                        Controls.SettingsSwitch {
                            enabled: !!(page && page.store)
                            checked: page && page.store ? !!page.store.updateNotifications : true
                            accentColor: sourceDialog.accentColor
                            trackColor: sourceDialog.dividerColor
                            onToggled: checked => { if (page && page.store) page.store.updateNotifications = checked }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Text {
                            Layout.fillWidth: true
                            text: I18n.tr("Local development mode")
                            textFormat: Text.PlainText
                            color: sourceDialog.primaryTextColor
                            font.pixelSize: Foundation.AppTheme.px(12)
                            wrapMode: Text.Wrap
                        }
                        Controls.SettingsTextButton {
                            objectName: "localDevelopmentToggle"
                            label: page && page.developmentEnabled ? I18n.tr("Turn off") : I18n.tr("Turn on")
                            colors: sourceDialog.colors
                            enabled: !!(page && page.store) && !page.store.hasActiveMutation
                            onClicked: sourceDialog.modeError = page.store.setDevelopmentEnabled(!page.developmentEnabled)
                        }
                    }
                }
            }

            Text {
                visible: text.length > 0
                Layout.fillWidth: true
                text: page ? page.developmentError(sourceDialog.modeError) : ""
                textFormat: Text.PlainText
                color: sourceDialog.isDark ? "#ff6961" : "#d92d20"
                font.pixelSize: Foundation.AppTheme.px(12)
                wrapMode: Text.Wrap
            }
        }
    }
}
