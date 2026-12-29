import QtQuick
import qs.desktop.modules.deskcenter

// Official package view for the grouped desktop view. The shell-owned
// DesktopGroupsContent draws the header, type tabs, search bubble and member
// grid; this wrapper maps the package host's desktop snapshot and actions onto
// it. Live desktop data comes from host.desktop; gallery previews use the
// Snapshot.qml sample passed through `snapshot`.
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance
    property var host: null

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var emptyDesktop: ({
        entries: [],
        showExtensions: true,
        iconSize: 56,
        selectedCategory: "shortcuts",
        folderCustomizations: ({})
    })
    readonly property var desktopData: root.liveMode
        ? (root.host.desktop ?? root.emptyDesktop)
        : (root.snapshot ?? root.emptyDesktop)

    function beginRename(path) {
        if (path)
            groupsContent.beginRename(path)
    }

    DesktopGroupsContent {
        id: groupsContent
        anchors.fill: parent
        entries: root.desktopData.entries ?? []
        initialCategory: String(root.desktopData.selectedCategory ?? "shortcuts")
        editing: root.liveMode ? Boolean(root.host.editing) : false
        showExtensions: root.desktopData.showExtensions !== false
        folderCustomizations: root.desktopData.folderCustomizations ?? ({})
        iconSize: Number(root.desktopData.iconSize) || 56
        renameCallback: function(entry, name) {
            if (!root.liveMode) return false
            const result = root.host.invokeAction("desktop.rename-entry", {
                path: entry?.path ?? "",
                name: name
            })
            return Boolean(result?.ok)
        }
        onCategorySelected: function(category) {
            if (root.liveMode)
                root.host.invokeAction("desktop.set-category", { category: category })
        }
        onOpenEntryRequested: function(entry) {
            if (root.liveMode)
                root.host.invokeAction("desktop.open-entry", { path: entry?.path ?? "" })
        }
        onContextMenuRequested: function(entry, x, y) {
            if (root.liveMode)
                root.host.invokeAction("desktop.show-entry-menu", {
                    path: entry?.path ?? "",
                    x: x,
                    y: y
                })
        }
    }
}
