import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Dialogs as Platform
import QtQuick.Layouts
import "../../../shared/qml/i18n"
import "../components" as Controls

SettingsDialogBase {
    id: sourceDialog
    property var page: null
    property alias sourceErrorMessage: sourceError.message
    property bool refreshRequested: false
    property bool wasCatalogBusy: false
    property bool upToDateFlash: false
    property bool addSourceExpanded: false
    property bool devOptionsExpanded: false
    readonly property color errorColor: sourceDialog.isDark ? "#ff6961" : "#d92d20"

    Timer {
        id: upToDateTimer
        interval: 2500
        repeat: false
        onTriggered: sourceDialog.upToDateFlash = false
    }

    onOpened: {
        sourceDialog.refreshRequested = false;
        sourceDialog.wasCatalogBusy = false;
        sourceDialog.upToDateFlash = false;
        sourceDialog.addSourceExpanded = false;
        sourceDialog.devOptionsExpanded = !!(page && page.store && page.store.testMode);
        upToDateTimer.stop();
    }

    Connections {
        target: page ? page.store : null
        ignoreUnknownSignals: true
        function onChanged() {
            if (!sourceDialog.opened || !sourceDialog.refreshRequested || !page || !page.store) return;
            if (page.store.catalogBusy) {
                sourceDialog.wasCatalogBusy = true;
                return;
            }
            if (sourceDialog.wasCatalogBusy || !page.store.catalogBusy) {
                sourceDialog.refreshRequested = false;
                sourceDialog.wasCatalogBusy = false;
                if (!page.store.catalogError) {
                    sourceDialog.upToDateFlash = true;
                    upToDateTimer.restart();
                }
            }
        }
    }

    signal removeSourceRequested(string sourceId)
    signal testModeDialogRequested()

    width: Math.min(640, parent ? parent.width - 32 : 640)
    height: Math.min(700, parent ? parent.height - 32 : 700)
    padding: 20
    topPadding: 8
    bottomPadding: 0
    spacing: 10
    title: I18n.tr("Manage app sources")

    Platform.FileDialog {
        id: gpgKeyPicker
        title: I18n.tr("Local path to exported public key (.gpg)")
        fileMode: Platform.FileDialog.OpenFile
        nameFilters: ["GPG public keys (*.gpg *.asc)", "All files (*)"]
        onAccepted: {
            const url = String(selectedFile || "");
            sourceKeyField.text = url.startsWith("file://") ? decodeURIComponent(url.slice(7)) : url;
        }
    }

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
                            text: page && page.store && page.store.testMode
                                ? I18n.tr("Scheduled checks are paused in test mode")
                                : I18n.tr("Automatically check for updates")
                            color: !(page && page.store && page.store.testMode)
                                ? sourceDialog.primaryTextColor
                                : sourceDialog.secondaryTextColor
                            font.pixelSize: 12
                            wrapMode: Text.Wrap
                        }
                        Controls.SettingsSwitch {
                            enabled: !!(page && page.store) && !page.store.testMode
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
                            color: !(page && page.store && page.store.testMode)
                                ? sourceDialog.primaryTextColor
                                : sourceDialog.secondaryTextColor
                            font.pixelSize: 12
                            wrapMode: Text.Wrap
                        }
                        Controls.SettingsSwitch {
                            enabled: !!(page && page.store) && !page.store.testMode
                            checked: page && page.store ? !!page.store.updateNotifications : true
                            accentColor: sourceDialog.accentColor
                            trackColor: sourceDialog.dividerColor
                            onToggled: checked => { if (page && page.store) page.store.updateNotifications = checked }
                        }
                    }
                }
            }

            // Configured sources list.
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: I18n.tr("SOURCE")
                        color: sourceDialog.secondaryTextColor
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.6
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: sourceDialog.upToDateFlash
                        text: I18n.tr("Up to date")
                        color: sourceDialog.secondaryTextColor
                        font.pixelSize: 11
                    }
                    Controls.SettingsTextButton {
                        loading: !!(page && page.store && page.store.catalogBusy)
                        label: page && page.store && page.store.catalogBusy
                            ? I18n.tr("Checking…")
                            : I18n.tr("Refresh app sources")
                        colors: sourceDialog.colors
                        implicitHeight: 26
                        cornerRadius: 13
                        enabled: !!(page && page.store) && !page.store.catalogBusy && !page.store.anyBusy && !page.store.hasActiveMutation
                        onClicked: {
                            sourceDialog.upToDateFlash = false;
                            upToDateTimer.stop();
                            sourceDialog.refreshRequested = true;
                            sourceDialog.wasCatalogBusy = !!page.store.catalogBusy;
                            page.store.refreshCatalog();
                            if (page.store.catalogBusy) sourceDialog.wasCatalogBusy = true;
                        }
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    visible: !!(page && page.store && page.store.catalogError)
                    implicitHeight: sourceCatalogErrorText.implicitHeight + 18
                    radius: 10
                    color: Qt.rgba(sourceDialog.errorColor.r, sourceDialog.errorColor.g, sourceDialog.errorColor.b, 0.12)
                    border.width: 1
                    border.color: Qt.rgba(sourceDialog.errorColor.r, sourceDialog.errorColor.g, sourceDialog.errorColor.b, 0.35)
                    Text {
                        id: sourceCatalogErrorText
                        textFormat: Text.PlainText
                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 12; rightMargin: 12 }
                        text: page ? page.catalogMessage(page.store ? (page.store.catalogError || "") : "") : ""
                        color: sourceDialog.errorColor
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        wrapMode: Text.Wrap
                    }
                }
                Repeater {
                    model: page && page.store && page.store.sources ? page.store.sources : []
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: srcCol.implicitHeight + 20
                        radius: 10
                        color: sourceDialog.surfaceTint
                        border.width: 1
                        border.color: sourceDialog.dividerColor
                        ColumnLayout {
                            id: srcCol
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                            spacing: 6
                            Text {
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                text: modelData.id + " · " + modelData.repository
                                color: sourceDialog.primaryTextColor
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                wrapMode: Text.WrapAnywhere
                            }
                            Text {
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                text: modelData.fingerprint || ""
                                color: sourceDialog.secondaryTextColor
                                font.pixelSize: 10
                                elide: Text.ElideMiddle
                            }
                            Text {
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                text: page ? page.catalogMessage(modelData.error) : ""
                                visible: text.length > 0
                                color: sourceDialog.errorColor
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                wrapMode: Text.Wrap
                            }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 8
                                Controls.SettingsTextButton {
                                    visible: !!(page && page.store && page.store.testMode)
                                    label: I18n.tr("Catalog Release: %1").arg(modelData.releaseTag || I18n.tr("Latest stable release"))
                                    colors: sourceDialog.colors
                                    enabled: !!(page && page.store) && !page.store.catalogBusy && !page.store.anyBusy && !page.store.releasesBusy
                                    onClicked: if (page) page.chooseRelease("source", modelData.id, modelData.repository, modelData.releaseTag)
                                }
                                Controls.SettingsTextButton {
                                    label: I18n.tr("Remove source")
                                    colors: sourceDialog.colors
                                    enabled: !!(page && page.store) && !page.store.catalogBusy && !page.store.hasActiveMutation
                                    onClicked: sourceDialog.removeSourceRequested(modelData.id)
                                }
                            }
                        }
                    }
                }
            }

            // Add signed catalog source (collapsed by default).
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: addSrcCol.implicitHeight + 20
                radius: 12
                color: sourceDialog.surfaceTint
                ColumnLayout {
                    id: addSrcCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 8
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            text: I18n.tr("Add source")
                            color: sourceDialog.primaryTextColor
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: sourceDialog.addSourceExpanded = !sourceDialog.addSourceExpanded
                            }
                        }
                        Controls.SettingsTextButton {
                            label: sourceDialog.addSourceExpanded ? "▴" : "▾"
                            colors: sourceDialog.colors
                            implicitWidth: 28
                            implicitHeight: 24
                            cornerRadius: 12
                            onClicked: sourceDialog.addSourceExpanded = !sourceDialog.addSourceExpanded
                        }
                    }
                    ColumnLayout {
                        visible: sourceDialog.addSourceExpanded
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            text: I18n.tr("Add a signed GitHub Release catalog. Verify the full key fingerprint with the source maintainer before trusting it.")
                            color: sourceDialog.secondaryTextColor
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                        Basic.TextField {
                            id: sourceIdField
                            Layout.fillWidth: true
                            placeholderText: I18n.tr("Source ID (lowercase letters and hyphens)")
                            color: sourceDialog.primaryTextColor
                            placeholderTextColor: sourceDialog.secondaryTextColor
                            background: Rectangle {
                                radius: 8
                                color: sourceDialog.cardColor
                                border.width: 1
                                border.color: sourceIdField.activeFocus ? sourceDialog.accentColor : sourceDialog.dividerColor
                            }
                        }
                        Basic.TextField {
                            id: sourceRepoField
                            Layout.fillWidth: true
                            placeholderText: I18n.tr("GitHub owner/repository")
                            color: sourceDialog.primaryTextColor
                            placeholderTextColor: sourceDialog.secondaryTextColor
                            background: Rectangle {
                                radius: 8
                                color: sourceDialog.cardColor
                                border.width: 1
                                border.color: sourceRepoField.activeFocus ? sourceDialog.accentColor : sourceDialog.dividerColor
                            }
                        }
                        Basic.TextField {
                            id: sourceFingerprintField
                            Layout.fillWidth: true
                            placeholderText: I18n.tr("Full signing key fingerprint")
                            color: sourceDialog.primaryTextColor
                            placeholderTextColor: sourceDialog.secondaryTextColor
                            background: Rectangle {
                                radius: 8
                                color: sourceDialog.cardColor
                                border.width: 1
                                border.color: sourceFingerprintField.activeFocus ? sourceDialog.accentColor : sourceDialog.dividerColor
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Basic.TextField {
                                id: sourceKeyField
                                Layout.fillWidth: true
                                placeholderText: I18n.tr("Local path to exported public key (.gpg)")
                                color: sourceDialog.primaryTextColor
                                placeholderTextColor: sourceDialog.secondaryTextColor
                                background: Rectangle {
                                    radius: 8
                                    color: sourceDialog.cardColor
                                    border.width: 1
                                    border.color: sourceKeyField.activeFocus ? sourceDialog.accentColor : sourceDialog.dividerColor
                                }
                            }
                            Controls.SettingsTextButton {
                                label: "…"
                                colors: sourceDialog.colors
                                implicitHeight: sourceKeyField.implicitHeight
                                onClicked: gpgKeyPicker.open()
                            }
                        }
                        Basic.CheckBox {
                            id: sourceTrust
                            Layout.fillWidth: true
                            text: I18n.tr("I trust this source to choose applications and release repositories")
                            contentItem: Text {
                                textFormat: Text.PlainText
                                text: sourceTrust.text
                                font: sourceTrust.font
                                color: sourceDialog.primaryTextColor
                                leftPadding: sourceTrust.indicator.width + sourceTrust.spacing
                                verticalAlignment: Text.AlignVCenter
                                wrapMode: Text.Wrap
                            }
                        }
                        Text {
                            textFormat: Text.PlainText
                            id: sourceError
                            property string message: ""
                            visible: text.length > 0
                            text: page ? page.catalogMessage(message) : message
                            Layout.fillWidth: true
                            color: sourceDialog.primaryTextColor
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                        Controls.SettingsTextButton {
                            label: I18n.tr("Add source")
                            colors: sourceDialog.colors
                            emphasized: true
                            implicitHeight: 28
                            cornerRadius: 14
                            enabled: !!(page && page.store) && sourceTrust.checked && !page.store.catalogBusy && !page.store.hasActiveMutation
                                && !!sourceIdField.text && !!sourceRepoField.text && !!sourceFingerprintField.text && !!sourceKeyField.text
                            onClicked: {
                                sourceError.message = page.store.addSource(sourceIdField.text, sourceRepoField.text, sourceFingerprintField.text, sourceKeyField.text);
                                if (!sourceError.message) {
                                    sourceTrust.checked = false;
                                    sourceIdField.clear();
                                    sourceRepoField.clear();
                                    sourceFingerprintField.clear();
                                    sourceKeyField.clear();
                                    sourceDialog.addSourceExpanded = false;
                                }
                            }
                        }
                    }
                }
            }

            // Developer testing section (collapsed unless expanded or test mode active).
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: devCol.implicitHeight + 20
                radius: 12
                color: sourceDialog.surfaceTint
                ColumnLayout {
                    id: devCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 8
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            text: I18n.tr("Developer testing")
                            color: page && page.store && page.store.testMode ? sourceDialog.accentColor : sourceDialog.secondaryTextColor
                            font.pixelSize: 12
                            wrapMode: Text.Wrap
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: sourceDialog.devOptionsExpanded = !sourceDialog.devOptionsExpanded
                            }
                        }
                        Controls.SettingsTextButton {
                            label: (sourceDialog.devOptionsExpanded || !!(page && page.store && page.store.testMode)) ? "▴" : "▾"
                            colors: sourceDialog.colors
                            implicitWidth: 28
                            implicitHeight: 24
                            cornerRadius: 12
                            onClicked: sourceDialog.devOptionsExpanded = !sourceDialog.devOptionsExpanded
                        }
                    }
                    Controls.SettingsTextButton {
                        visible: sourceDialog.devOptionsExpanded || !!(page && page.store && page.store.testMode)
                        objectName: "catalogTestModeButton"
                        label: page && page.store && page.store.testMode ? I18n.tr("Exit test mode") : I18n.tr("Enter test mode")
                        colors: sourceDialog.colors
                        enabled: !!(page && page.store) && !page.store.anyBusy && !page.store.catalogBusy && !page.store.releasesBusy
                        onClicked: sourceDialog.testModeDialogRequested()
                    }
                }
            }
        }
    }
}
