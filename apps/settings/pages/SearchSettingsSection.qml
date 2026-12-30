import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import Kos.Demo as Demo
import "../../../shared/qml/foundation" as Foundation
import "../../../shared/qml/i18n"
import "../components" as Controls

ColumnLayout {
    id: section
    required property var colors
    property var bridge: null
    property bool materialForm: false
    property int requestId: 0
    property bool pending: false
    property bool ready: false
    property bool dirty: false
    property bool useDefaultRoots: true
    property var folders: []
    property var defaultFolders: []
    property var status: ({})
    property string errorText: ""
    property bool diagnosticsExpanded: false
    readonly property bool compatible: bridge !== null
        && typeof bridge.searchSettingsSnapshot === "function"
        && typeof bridge.setSearchFolders === "function"
    Layout.fillWidth: true
    spacing: 8

    function rootReason(reason) {
        if (reason === "unsupported-kernel") return I18n.tr("The kernel does not support secure file search");
        if (reason === "excluded") return I18n.tr("Folder is outside the allowed search scope");
        if (reason === "unreadable") return I18n.tr("Folder cannot be read");
        return I18n.tr("Folder is missing or disconnected");
    }
    function refresh() {
        if (!compatible || pending) return;
        pending = true;
        errorText = "";
        bridge.searchSettingsSnapshot(++requestId);
    }
    function save() {
        if (!compatible || pending || !ready) return;
        pending = true;
        errorText = "";
        bridge.setSearchFolders(++requestId, useDefaultRoots, folders.slice());
    }
    function addFolder(url) {
        const value = String(url);
        if (!value.startsWith("file:///")) return;
        const path = decodeURIComponent(value.slice(7));
        if (folders.includes(path)) return;
        folders = folders.concat([path]);
        dirty = true;
    }
    Connections {
        target: section.compatible ? section.bridge : null
        function onSearchSettingsChanged(replyId, snapshot, error) {
            if (!section.pending || replyId !== section.requestId) return;
            section.pending = false;
            section.errorText = I18n.tr(error || snapshot.configurationError || "");
            if (error) return;
            section.ready = true;
            section.useDefaultRoots = snapshot.useDefaultRoots === true;
            section.folders = snapshot.folders || [];
            section.defaultFolders = snapshot.defaultFolders || [];
            section.status = snapshot.status || ({});
            section.dirty = false;
        }
    }
    Timer {
        interval: 12000
        running: section.pending
        onTriggered: {
            section.pending = false;
            ++section.requestId;
            section.errorText = I18n.tr("Search settings timed out. Try refreshing.");
        }
    }
    Component.onCompleted: refresh()
    onCompatibleChanged: if (compatible) refresh()

    Demo.SettingsGroup {
        title: I18n.tr("Quick Search")
        backgroundColor: section.colors.card
        Demo.SettingsItem {
            title: I18n.tr("Search standard folders")
            description: section.useDefaultRoots ? section.defaultFolders.join(" · ")
                : I18n.tr("Only the folders listed below are searched")
            Controls.SettingsSwitch {
                objectName: "searchDefaultFoldersToggle"
                checked: section.useDefaultRoots
                enabled: section.ready && !section.pending
                accentColor: section.colors.accent
                trackColor: section.colors.divider
                Accessible.name: I18n.tr("Search standard folders")
                onToggled: checked => {
                    section.useDefaultRoots = checked;
                    section.dirty = true;
                }
            }
        }
        Repeater {
            model: section.folders
            delegate: Demo.SettingsItem {
                required property string modelData
                required property int index
                title: modelData
                Demo.LiquidActionButton {
                    text: I18n.tr("Remove")
                    materialForm: true
                    enabled: !section.pending
                    Accessible.name: I18n.tr("Remove search folder %1").arg(modelData)
                    onClicked: {
                        section.folders = section.folders.filter((_, i) => i !== index);
                        section.dirty = true;
                    }
                }
            }
        }
        Demo.SettingsItem {
            title: I18n.tr("Additional folders")
            description: !section.useDefaultRoots && !section.folders.length
                ? I18n.tr("File search is disabled; apps and windows remain searchable")
                : I18n.tr("Choose folders on this computer, including other disks")
            Demo.LiquidActionButton {
                objectName: "searchAddFolderButton"
                text: I18n.tr("Add folder…")
                materialForm: true
                enabled: section.ready && !section.pending && section.folders.length < 32
                onClicked: folderDialog.open()
            }
            Demo.LiquidActionButton {
                objectName: "searchSaveButton"
                text: section.pending ? I18n.tr("Saving…") : I18n.tr("Save")
                materialForm: true
                enabled: section.ready && section.dirty && !section.pending
                onClicked: section.save()
            }
        }
        Demo.SettingsItem {
            title: I18n.tr("Search scope and status")
            description: I18n.tr("Searches file names and metadata. Hidden files, build folders, links inside folders and nested mounts are skipped.")
            Demo.LiquidActionButton {
                text: section.diagnosticsExpanded ? I18n.tr("Hide details") : I18n.tr("Show details")
                materialForm: true
                onClicked: section.diagnosticsExpanded = !section.diagnosticsExpanded
            }
        }
        Demo.SettingsItem {
            visible: section.diagnosticsExpanded
            title: section.status.started === true
                ? I18n.tr("Indexed items: %1").arg(section.status.entries || 0)
                : I18n.tr("The index starts when file search is opened")
            description: (section.status.skippedRoots || []).map(item => item.path + " — " + section.rootReason(item.reason)).join("\n")
                || (section.status.watching === false
                    ? I18n.tr("Folder watching is limited; searches periodically refresh the index")
                    : section.status.incomplete === true
                        ? I18n.tr("Some folders could not be indexed. Check access and search scope.") : "")
            Demo.LiquidActionButton {
                text: I18n.tr("Refresh")
                materialForm: true
                enabled: section.compatible && !section.pending && !section.dirty
                onClicked: section.refresh()
            }
            Demo.LiquidActionButton {
                text: I18n.tr("Search help")
                materialForm: true
                onClicked: Qt.openUrlExternally("https://github.com/NextKde/NextKde/blob/main/docs/QuickSearch.md")
            }
        }
    }
    Text {
        Layout.fillWidth: true
        Layout.leftMargin: 16
        Layout.rightMargin: 16
        visible: text.length > 0
        text: section.errorText || (!section.compatible
            ? I18n.tr("Update the platform service to configure file search.") : "")
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: "#ff453a"
        font.pixelSize: Foundation.AppTheme.px(12)
    }
    Dialogs.FolderDialog {
        id: folderDialog
        title: I18n.tr("Choose a search folder")
        onAccepted: section.addFolder(selectedFolder)
    }
}
