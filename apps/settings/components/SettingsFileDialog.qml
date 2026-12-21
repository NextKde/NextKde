import QtQuick
import QtQuick.Dialogs as Platform

// Non-visual file/directory chooser preferring the native xdg-desktop-portal
// FileChooser (KDE's KFileWidget on Plasma) and falling back seamlessly to
// QtQuick.Dialogs when the portal service is unavailable or headless.
QtObject {
    id: root

    property string title: ""
    property var nameFilters: []
    property bool selectMultiple: false
    property bool selectFolder: false
    property url selectedFile: ""
    property var selectedFiles: []
    property url selectedFolder: ""
    property string _activeRequestId: ""

    signal accepted()
    signal rejected()

    function _openFallback() {
        if (root.selectFolder)
            _fallbackFolder.open();
        else
            _fallbackFile.open();
    }

    function open() {
        if (typeof portalFileDialog !== "undefined" && portalFileDialog !== null
                && typeof portalFileDialog.open === "function") {
            const filters = Array.isArray(root.nameFilters) ? root.nameFilters : [];
            const id = portalFileDialog.open(root.title, filters, root.selectMultiple, root.selectFolder);
            if (id && String(id).length > 0) {
                root._activeRequestId = String(id);
                return;
            }
        }
        root._openFallback();
    }

    property Connections _portalConn: Connections {
        target: typeof portalFileDialog !== "undefined" ? portalFileDialog : null
        enabled: target !== null
        function onAccepted(requestId, urls) {
            if (requestId !== root._activeRequestId)
                return;
            root._activeRequestId = "";
            const list = Array.isArray(urls) ? urls.slice() : [];
            root.selectedFiles = list;
            root.selectedFile = list.length > 0 ? list[0] : "";
            root.selectedFolder = (root.selectFolder && list.length > 0) ? list[0] : "";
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
        nameFilters: Array.isArray(root.nameFilters) ? root.nameFilters : []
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
