import QtQuick
import "../../../shared/qml/foundation" as Foundation
import QtQuick.Controls
import QtQuick.Dialogs as Platform
import QtQuick.Layouts
import Kos.Demo as Demo
import "../components" as Controls
import "../../../shared/qml/i18n"

Demo.LiquidDialog {
    id: dialog
    objectName: "developmentAppDialog"
    required property var page
    property bool editing: false
    property url iconFile
    property string errorText: ""

    function openEditor(app) {
        editing = !!app;
        nameField.text = app ? app.name : "";
        idField.text = app ? app.appId : "";
        iconFile = app ? app.iconSource : "";
        versionField.text = app ? app.catalogVersion : "";
        releaseField.text = app ? app.releaseUrl : "";
        digestField.text = app ? app.sha256 : "";
        errorText = "";
        open();
        Qt.callLater(nameField.focusInput);
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    title: editing ? I18n.tr("Edit developer app") : I18n.tr("Add developer app")
    width: Math.min(520, parent ? parent.width - 32 : 520)
    height: Math.min(implicitHeight, parent ? parent.height - 32 : implicitHeight)
    reduceTransparency: true

    component FormField: Controls.SettingsItem {
        id: row
        property alias text: input.text
        property alias placeholderText: input.placeholderText
        allowStacking: false
        Controls.SettingsTextField {
            id: input
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            Layout.preferredWidth: 258
            Accessible.name: row.title
        }
        function focusInput() { input.forceActiveFocus(); }
    }

    Platform.FileDialog {
        id: iconPicker
        title: I18n.tr("Choose icon")
        fileMode: Platform.FileDialog.OpenFile
        nameFilters: [I18n.tr("PNG images (*.png)")]
        onAccepted: dialog.iconFile = selectedFile
    }

    contentItem: Flickable {
        implicitHeight: form.implicitHeight
        contentWidth: width
        contentHeight: form.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: form
            width: parent.width
            spacing: 10
            Controls.SettingsGroup {
                backgroundColor: "transparent"
                FormField {
                    id: nameField
                    objectName: "developerAppName"
                    title: I18n.tr("Name")
                    placeholderText: "Notes"
                }
                FormField {
                    id: idField
                    objectName: "developerAppId"
                    title: I18n.tr("Application ID")
                    placeholderText: "org.example.Notes"
                    enabled: !dialog.editing
                }
                Controls.SettingsItem {
                    title: I18n.tr("Icon")
                    description: String(dialog.iconFile).split("/").pop()
                    Demo.LiquidDialogButton {
                        text: I18n.tr("Choose PNG…")
                        onClicked: iconPicker.open()
                    }
                }
                FormField {
                    id: versionField
                    objectName: "developerAppVersion"
                    title: I18n.tr("Version")
                    placeholderText: "1.0.0"
                }
                FormField {
                    id: releaseField
                    objectName: "developerAppReleaseUrl"
                    title: I18n.tr("Release download URL")
                    placeholderText: "https://github.com/…/app.flatpak"
                }
                FormField {
                    id: digestField
                    objectName: "developerAppSha256"
                    title: "SHA-256"
                    placeholderText: I18n.tr("64 hexadecimal characters")
                }
            }
            Text {
                id: errorLabel
                visible: text.length > 0
                Layout.fillWidth: true
                text: dialog.page.developmentError(dialog.errorText)
                textFormat: Text.PlainText
                color: Demo.AppTheme.destructive
                font.pixelSize: Foundation.AppTheme.px(12)
                wrapMode: Text.Wrap
                Controls.SettingsTextRendering { target: errorLabel }
            }
        }
    }

    footer: DialogButtonBox {
        padding: 24
        topPadding: 12
        spacing: 8
        alignment: Qt.AlignRight
        buttonLayout: DialogButtonBox.MacLayout
        background: Item {}
        Demo.LiquidDialogButton {
            text: I18n.tr("Cancel")
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
        Demo.LiquidDialogButton {
            objectName: "saveDevelopmentApp"
            text: I18n.tr("Save")
            primaryAction: true
            enabled: !!dialog.page.store && dialog.page.developmentEnabled && !dialog.page.store.anyBusy
                && !!nameField.text.trim() && !!idField.text.trim() && !!versionField.text.trim()
                && !!releaseField.text.trim() && !!digestField.text.trim() && !!dialog.iconFile.toString()
            onClicked: {
                const result = dialog.page.store.saveDevelopmentApp({
                    appId: idField.text.trim(),
                    name: nameField.text.trim(),
                    icon: dialog.iconFile,
                    version: versionField.text.trim(),
                    releaseUrl: releaseField.text.trim(),
                    sha256: digestField.text.trim()
                });
                dialog.errorText = result;
                if (!result) dialog.accept();
            }
        }
    }
}
