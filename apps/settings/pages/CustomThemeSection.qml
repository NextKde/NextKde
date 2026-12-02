import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as Platform
import QtQuick.Layouts
import Kos.Demo as Demo
import "../../../shared/qml/i18n"
import "../components" as Controls

// Installed KDE theme catalog: a grid of global (LookAndFeel) and icon themes
// with the currently applied one highlighted, plus import from a local archive
// or a GitHub release asset. All work goes through the SettingsBridge to the
// platform daemon (see CustomThemeIpcClient); this section owns no IPC state.
ColumnLayout {
    id: customTheme

    required property var colors
    property bool materialForm: false
    property var bridge: null
    property bool suppressInitialRequest: false

    // The installed themes as delivered by customThemeSnapshotChanged: a list
    // of {kind, id, name, preview, current, removable}. `preview` is a file URL
    // or ""; `removable` is true only for a user-installed, non-active theme.
    property var themes: []
    property bool loading: false
    // A theme import is running (download + install); the import rows show a
    // spinner and reject a second concurrent import while it is in flight.
    // Applying an already-installed theme stays independent.
    property bool installing: false
    // The theme waiting in the remove-confirmation dialog, and whether the
    // removal request it started is still in flight.
    property var pendingRemoval: null
    property bool removing: false
    property string errorText: ""
    readonly property int columns: width >= 560 ? 4 : (width >= 380 ? 3 : 2)

    Layout.fillWidth: true
    spacing: 12

    function refresh() {
        if (bridge && typeof bridge.customThemeSnapshot === "function") {
            loading = true;
            bridge.customThemeSnapshot();
        }
    }

    function applyTheme(theme) {
        if (!bridge || typeof bridge.applyCustomTheme !== "function")
            return;
        errorText = "";
        bridge.applyCustomTheme(String(theme.kind), String(theme.id));
    }

    // Opens the confirmation dialog; the actual removal happens on confirm.
    function requestRemove(theme) {
        if (!theme || theme.removable !== true || !bridge
                || typeof bridge.removeCustomTheme !== "function")
            return;
        pendingRemoval = theme;
        removeDialog.open();
    }

    function confirmRemove() {
        if (!pendingRemoval)
            return;
        removing = true;
        errorText = "";
        bridge.removeCustomTheme(String(pendingRemoval.kind), String(pendingRemoval.id));
        pendingRemoval = null;
        removeDialog.close();
    }

    function startUrlImport() {
        const url = urlField.text.trim();
        if (!url) {
            errorText = I18n.tr("Enter a GitHub release asset URL first.");
            return;
        }
        if (!bridge || typeof bridge.installCustomThemeUrl !== "function")
            return;
        errorText = "";
        installing = true;
        bridge.installCustomThemeUrl(url);
    }

    function startFileImport(path) {
        if (!path || !bridge || typeof bridge.installCustomThemeFile !== "function")
            return;
        errorText = "";
        installing = true;
        bridge.installCustomThemeFile(path);
    }

    // The bridge takes a local path; the dialog hands us a file:// URL.
    function localPathFromUrl(url) {
        if (url.startsWith("file://"))
            return decodeURIComponent(url.slice(7));
        return url;
    }

    Connections {
        target: customTheme.bridge
        enabled: customTheme.bridge !== null
        function onCustomThemeSnapshotChanged(list) {
            customTheme.themes = list || [];
            customTheme.loading = false;
        }
        function onCustomThemeInstallFinished(theme) {
            customTheme.installing = false;
            urlField.text = "";
            customTheme.errorText = "";
            // Re-list so the new theme appears in the grid.
            customTheme.refresh();
        }
        function onCustomThemeApplied(applied) {
            // No local busy state: the daemon applies synchronously enough.
            if (applied)
                customTheme.refresh();
        }
        function onCustomThemeRemoved(removed) {
            customTheme.removing = false;
            if (removed)
                customTheme.refresh();
        }
        function onCustomThemeErrorChanged() {
            if (customTheme.bridge && customTheme.bridge.customThemeError) {
                customTheme.errorText = String(customTheme.bridge.customThemeError);
                customTheme.installing = false;
                customTheme.removing = false;
                // A failed listing would otherwise leave the grid showing
                // "Loading installed themes…" forever beside the error.
                customTheme.loading = false;
            }
        }
    }

    Component.onCompleted: if (!suppressInitialRequest)
        refresh()

    Demo.SettingsGroup {
        title: I18n.tr("Custom theme")
        backgroundColor: customTheme.colors.card

        Demo.SettingsItem {
            title: I18n.tr("Installed KDE themes")
            description: I18n.tr(
                "Global themes restyle the whole desktop; icon themes replace the icon set only.")
            separator: false
        }

        // ── Preserve-built-in-effects toggle ─────────────────────
        // Global themes rewrite the window decoration; this switch decides
        // whether KOS's own window buttons/effects win (default) or the
        // theme's do.
        Demo.SettingsItem {
            objectName: "customThemePreserveEffects"
            title: I18n.tr("Preserve NextKDE built-in effects")
            description: I18n.tr(
                "Window buttons and glass effects stay NextKDE's; turn off to let a global theme override them.")
            separator: false
            Controls.SettingsSwitch {
                objectName: "customThemePreserveEffectsSwitch"
                checked: customTheme.bridge ? customTheme.bridge.customThemePreserveEffects : true
                accentColor: customTheme.colors.accent
                onToggled: checked => {
                    if (customTheme.bridge)
                        customTheme.bridge.customThemePreserveEffects = checked
                }
            }
        }

        // ── Theme grid ─────────────────────────────────────────────
        // A short caption so the two independent "current" markers (one for the
        // global theme, one for the icon theme) are not mistaken for a single
        // selection gone wrong.
        Text {
            objectName: "customThemeCurrentMarkerCaption"
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.bottomMargin: 2
            text: I18n.tr(
                "The checkmark marks the currently applied theme: one for the global theme and one for the icon theme.")
            color: customTheme.colors.secondaryText
            font.pixelSize: 10
            wrapMode: Text.Wrap
        }

        Flow {
            id: grid
            objectName: "customThemeGrid"
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.topMargin: 2
            Layout.bottomMargin: 2
            spacing: 10
            visible: customTheme.themes.length > 0
            readonly property real cellWidth: (width - spacing * (columns - 1)) / columns

            Repeater {
                objectName: "customThemeTiles"
                model: customTheme.themes
                delegate: CustomThemeTile {
                    required property int index
                    required property var modelData
                    width: grid.cellWidth
                    height: 104
                    previewPath: String(modelData.preview || "")
                    title: String(modelData.name || modelData.id || "")
                    detail: modelData.kind === "icon"
                        ? I18n.tr("Icon theme") : I18n.tr("Global theme")
                    accent: customTheme.colors.accent
                    textColor: customTheme.colors.primaryText
                    secondaryColor: customTheme.colors.secondaryText
                    surroundingColor: customTheme.colors.card
                    selected: modelData.current === true
                    removable: modelData.removable === true
                    onActivated: customTheme.applyTheme(modelData)
                    onRemoveRequested: customTheme.requestRemove(modelData)
                }
            }
        }

        // Busy/empty feedback for the grid.
        Text {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            visible: customTheme.themes.length === 0
            text: customTheme.loading
                ? I18n.tr("Loading installed themes…")
                : I18n.tr("No custom KDE themes installed yet.")
            color: customTheme.colors.secondaryText
            font.pixelSize: 10
            wrapMode: Text.Wrap
        }

        // ── GitHub release import ──────────────────────────────────
        Demo.SettingsItem {
            objectName: "customThemeUrlEntry"
            // The error text below must sit above this row's separator, so the
            // separator is drawn manually after it instead.
            separator: false
            title: I18n.tr("Install from GitHub release")
            description: I18n.tr(
                "Paste a release asset download link (the \".../releases/download/...\" URL).")
        }

        // The URL field gets its own full-width row: inside SettingsItem's
        // controls column it was squeezed next to the title and too narrow.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.topMargin: 2
            // Keep breathing room above the separator even when the error text
            // is hidden (ColumnLayout then collapses it away).
            Layout.bottomMargin: 8
            spacing: 8
            Demo.SettingsTextField {
                id: urlField
                objectName: "customThemeUrlField"
                filled: true
                placeholderText: "https://github.com/.../releases/download/..."
                Layout.fillWidth: true
                enabled: !customTheme.installing
                onAccepted: customTheme.startUrlImport()
            }
            Controls.SettingsTextButton {
                objectName: "customThemeUrlImport"
                label: I18n.tr("Import")
                colors: customTheme.colors
                loading: customTheme.installing
                enabled: !customTheme.installing && urlField.text.trim().length > 0
                onClicked: customTheme.startUrlImport()
            }
        }

        // Import errors sit next to the URL row that triggers them, above the
        // row separator and with breathing room on both sides.
        Text {
            objectName: "customThemeError"
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.bottomMargin: 8
            visible: customTheme.errorText.length > 0
            text: customTheme.errorText
            color: "#ff453a"
            font.pixelSize: 10
            wrapMode: Text.Wrap
        }

        // The row separator, drawn after the error text so the error reads as
        // part of the URL row rather than a line above the next row.
        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            height: 1
            color: customTheme.colors.separator
        }

        // ── Local file import ──────────────────────────────────────
        Demo.SettingsItem {
            objectName: "customThemeFileEntry"
            title: I18n.tr("Install from local file")
            description: I18n.tr("Choose a downloaded .tar.gz/.zip theme archive.")
            Controls.SettingsTextButton {
                objectName: "customThemeFileImport"
                label: I18n.tr("Choose file...")
                colors: customTheme.colors
                loading: customTheme.installing
                enabled: !customTheme.installing
                onClicked: filePicker.open()
            }
        }
    }

    Platform.FileDialog {
        id: filePicker
        title: I18n.tr("Choose a KDE theme archive")
        fileMode: Platform.FileDialog.OpenFile
        nameFilters: [I18n.tr("Theme archives (*.tar.gz *.tgz *.zip)"), I18n.tr("All files (*)")]
        onAccepted: {
            // The bridge takes a local path, not a file:// URL.
            customTheme.startFileImport(
                customTheme.localPathFromUrl(String(selectedFile || "")));
        }
    }

    // Removal confirmation. Deleting package files is irreversible, so the
    // tile's × opens this instead of acting immediately.
    SettingsDialogBase {
        id: removeDialog
        objectName: "customThemeRemoveDialog"
        colors: customTheme.colors
        title: I18n.tr("Remove theme")
        width: Math.min(420, parent ? parent.width - 32 : 420)
        closePolicy: customTheme.removing
            ? Popup.NoAutoClose
            : Popup.CloseOnEscape | Popup.CloseOnPressOutside
        onClosed: if (!customTheme.removing)
            customTheme.pendingRemoval = null

        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: customTheme.colors.primaryText
                text: customTheme.pendingRemoval
                    ? I18n.tr("Delete the installed files for “%1”? This cannot be undone.")
                        .arg(String(customTheme.pendingRemoval.name
                                    || customTheme.pendingRemoval.id || ""))
                    : ""
            }
        }
        footer: Item {
            implicitHeight: 56
            RowLayout {
                anchors {
                    right: parent.right; bottom: parent.bottom
                    rightMargin: 20; bottomMargin: 16
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Cancel")
                    colors: customTheme.colors
                    enabled: !customTheme.removing
                    onClicked: removeDialog.close()
                }
                Controls.SettingsTextButton {
                    objectName: "customThemeRemoveConfirm"
                    label: I18n.tr("Remove")
                    colors: customTheme.colors
                    emphasized: true
                    loading: customTheme.removing
                    enabled: !customTheme.removing
                        && customTheme.pendingRemoval !== null
                    onClicked: customTheme.confirmRemove()
                }
            }
        }
    }
}
