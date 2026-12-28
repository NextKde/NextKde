import QtQuick
import "../../../shared/qml/foundation" as Foundation
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Layouts
import "../../../shared/qml/i18n"
import "../components" as Controls

SettingsDialogBase {
    id: planDialog
    objectName: "flatpakPlanDialog"
    property var page: null
    property string planAppId: ""
    property string planId: ""
    property var planData: ({})

    width: Math.min(440, parent ? parent.width - 32 : 440)
    implicitHeight: header.implicitHeight + topPadding + planContent.implicitHeight
        + bottomPadding + footer.implicitHeight + spacing * 2
    height: Math.min(implicitHeight, parent ? parent.height - 32 : implicitHeight)
    padding: 24
    topPadding: 8
    bottomPadding: 0
    spacing: 16
    closePolicy: Popup.CloseOnEscape
    title: plan.operation === "update" ? I18n.tr("Confirm update") : I18n.tr("Confirm installation")

    readonly property var app: {
        if (!page || !planDialog.planAppId) return ({});
        return (page.appById && page.appById[planDialog.planAppId]) || ({});
    }
    readonly property var plan: planDialog.planData || ({})

    onAboutToHide: if (page) page.pendingPlanRequest = null
    onClosed: {
        planDialog.planId = "";
        planDialog.planAppId = "";
        planDialog.planData = ({});
    }

    contentItem: Flickable {
        implicitHeight: planContent.implicitHeight
        contentWidth: width
        contentHeight: planContent.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        ColumnLayout {
            id: planContent
            width: parent.width
            spacing: 16
            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Image {
                    Layout.preferredWidth: 44
                    Layout.preferredHeight: 44
                    source: planDialog.app.iconSource || ""
                    sourceSize: Qt.size(88, 88)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: I18n.tr(planDialog.app.name || planDialog.planAppId)
                        color: planDialog.primaryTextColor
                        font.pixelSize: Foundation.AppTheme.px(17)
                        font.weight: Font.DemiBold
                        wrapMode: Text.Wrap
                    }
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: I18n.tr("Version %1").arg(planDialog.plan.version || I18n.tr("Unknown version"))
                        color: planDialog.secondaryTextColor
                        font.pixelSize: Foundation.AppTheme.px(12)
                        wrapMode: Text.Wrap
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: planDialog.dividerColor
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 12
                Repeater {
                    model: planDialog.plan.operationSet || []
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 12
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            text: modelData.role === "application" ? I18n.tr("App download")
                                : modelData.role === "runtime" ? I18n.tr("Shared app components") : I18n.tr("Additional app components")
                            color: planDialog.secondaryTextColor
                            font.pixelSize: Foundation.AppTheme.px(12)
                            wrapMode: Text.Wrap
                        }
                        Text {
                            textFormat: Text.PlainText
                            Layout.maximumWidth: planContent.width * 0.5
                            text: modelData.action === "reuse" ? I18n.tr("Already installed")
                                : modelData.sizeKnown === false ? I18n.tr("Unknown") : (page ? page.formatBytes(modelData.downloadBytes) : "")
                            color: planDialog.primaryTextColor
                            font.pixelSize: Foundation.AppTheme.px(12)
                            horizontalAlignment: Text.AlignRight
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 48
                radius: 10
                color: Qt.rgba(planDialog.accentColor.r, planDialog.accentColor.g, planDialog.accentColor.b, 0.08)
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 12
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: I18n.tr("Total download")
                        color: planDialog.primaryTextColor
                        font.pixelSize: Foundation.AppTheme.px(12)
                    }
                    Text {
                        textFormat: Text.PlainText
                        text: page ? page.formatBytes(page.planDownloadBytes(planDialog.plan)) : ""
                        color: planDialog.primaryTextColor
                        font.pixelSize: Foundation.AppTheme.px(15)
                        font.weight: Font.DemiBold
                    }
                }
            }
            Text {
                visible: !!(planDialog.plan.discovery && planDialog.plan.discovery.testPackage)
                objectName: "testInstallWarning"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.tr("This test package keeps the original app ID. It may replace an installed app and share its data. Exiting test mode will not restore the previous version.")
                color: planDialog.primaryTextColor
                wrapMode: Text.Wrap
            }
            Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                text: I18n.tr("Installed components are reused. Only missing components are downloaded.")
                color: planDialog.secondaryTextColor
                font.pixelSize: Foundation.AppTheme.px(11)
                wrapMode: Text.Wrap
            }
        }
    }

    footer: Item {
        implicitHeight: 58
        RowLayout {
            anchors { right: parent.right; bottom: parent.bottom; rightMargin: 24; bottomMargin: 20 }
            spacing: 8
            Controls.SettingsTextButton {
                objectName: "flatpakPlanCancel"
                label: I18n.tr("Cancel")
                colors: planDialog.colors
                implicitHeight: 30
                cornerRadius: 15
                onClicked: planDialog.close()
            }
            Controls.SettingsTextButton {
                objectName: "flatpakPlanConfirm"
                label: planDialog.plan.operation === "update" ? I18n.tr("Download and update") : I18n.tr("Download and install")
                colors: planDialog.colors
                implicitHeight: 30
                cornerRadius: 15
                emphasized: true
                enabled: !!(page && page.store) && !!planDialog.planId && !page.store.anyBusy
                onClicked: {
                    const id = planDialog.planAppId;
                    const planId = planDialog.planId;
                    planDialog.close();
                    if (page && page.store && !page.store.anyBusy) page.store.confirmPlan(id, planId);
                }
            }
        }
    }
}
