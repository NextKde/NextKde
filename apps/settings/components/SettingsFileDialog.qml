import QtQuick
import QtQuick.Dialogs as Platform

// Non-visual file/directory chooser preferring the native xdg-desktop-portal
// FileChooser (KDE's KFileWidget on Plasma) and falling back seamlessly to
// QtQuick.Dialogs when the portal service is unavailable or headless.
QtObject {
    id: root

    property string title: ""
    property list<string> nameFilters: []
    property bool selectMultiple: false
    property bool selectFolder: false
    property url selectedFile: ""
    property list<url> selectedFiles: []
    property url selectedFolder: ""
    property string _activeRequestId: ""
    readonly property var portal: typeof portalFileDialog !== "undefined" ? portalFileDialog : null

    signal accepted()
    signal rejected()

    function _openFallback() {
        if (root.selectFolder)
            _fallbackFolder.open();
        else
            _fallbackFile.open();
    }

    function open() {
        if (_activeRequestId || _fallbackFile.visible || _fallbackFolder.visible)
            return;
        if (root.portal) {
            root._activeRequestId = root.portal.open(root, root.title, root.nameFilters,
                root.selectMultiple, root.selectFolder);
            if (root._activeRequestId)
                return;
        }
        root._openFallback();
    }

    property Connections _portalConn: Connections {
        target: root.portal
        enabled: target !== null
        function onAccepted(requestId, urls) {
            if (requestId !== root._activeRequestId)
                return;
            root._activeRequestId = "";
            root.selectedFiles = urls;
            root.selectedFile = urls[0];
            root.selectedFolder = root.selectFolder ? urls[0] : "";
            root.accepted();
        }
        function onRejected(requestId) {
            if (requestId !== root._activeRequestId)
                return;
            root._activeRequestId = "";
            root.rejected();
        }
        function onUnavailable(requestId) {
            if (requestId !== root._activeRequestId)
                return;
            root._activeRequestId = "";
            root._openFallback();
        }
    }

    property Platform.FileDialog _fallbackFile: Platform.FileDialog {
        title: root.title
        fileMode: root.selectMultiple ? Platform.FileDialog.OpenFiles : Platform.FileDialog.OpenFile
        options: Platform.FileDialog.DontUseNativeDialog
        nameFilters: root.nameFilters
        onAccepted: {
            const list = selectedFiles && selectedFiles.length > 0
                ? selectedFiles : (selectedFile ? [selectedFile] : []);
            root.selectedFiles = list;
            root.selectedFile = selectedFile || (list.length > 0 ? list[0] : "");
            root.accepted();
        }
        onRejected: root.rejected()
    }

    property Platform.FolderDialog _fallbackFolder: Platform.FolderDialog {
        options: Platform.FolderDialog.DontUseNativeDialog
        title: root.title
        onAccepted: {
            root.selectedFolder = selectedFolder;
            root.selectedFile = selectedFolder;
            root.selectedFiles = selectedFolder ? [selectedFolder] : [];
            root.accepted();
        }
        onRejected: root.rejected()
    }
}
