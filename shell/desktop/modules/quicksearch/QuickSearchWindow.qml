import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.inputmethod
import qs.desktop.modules.platform
import "SearchRanking.mjs" as Ranking
import "../../../Kos/Ui"
import "ClipboardPlacement.mjs" as ClipboardPlacement
import "ClipboardHistory.mjs" as ClipboardHistory
import "GridSelection.mjs" as GridSelection

// Focusable full-screen layer containing search or anchored clipboard history.
PanelWindow {
    id: root

    // The namespace gives search its special window type in KWin. Top floats
    // above applications while leaving the input method's Overlay clickable.
    WlrLayershell.namespace: "on-screen-display"
    WlrLayershell.layer: WlrLayer.Top

    property bool open: false
    property string mode: "all"
    property string viewMode: "list"
    property var clipboardAnchor: null
    readonly property var placementScreen: ({ x: screen?.x || 0, y: screen?.y || 0,
        width: width, height: height })
    readonly property var placementBounds: ClipboardPlacement.bounds(placementScreen,
        mode === "clipboard" ? clipboardAnchor : null)
    readonly property var clipboardPosition: ClipboardPlacement.place(placementScreen,
        clipboardAnchor, dialog.width, dialog.height)
    property string query: ""
    property int selectedIndex: 0
    // Keep this deliberately minimal: QuickSearch is a high-frequency
    // shortcut surface, so a brief fade is clearer and faster than a sheet
    // transition or scale animation.
    readonly property real revealProgress: popupMotion.progress
    PopupMotion {
        id: popupMotion
        openDuration: AppearanceTokens.motion.instant.duration
        closeDuration: AppearanceTokens.motion.instant.duration
    }

    signal closeRequested
    signal modeRequested(string modeName)
    signal modeCycleRequested
    signal viewModeToggleRequested
    // The controller turns this into "copy, then inject Ctrl+V into the window
    // that had focus before the panel opened". copyOnly stops after the copy.
    // The item is passed whole so a pinned row and a history row share one path.
    signal pasteRequested(var item, bool copyOnly)

    readonly property string modeTitle: mode === "app" ? I18n.tr("Apps")
        : mode === "file" ? I18n.tr("Files") : mode === "all" ? I18n.tr("All")
        : mode === "clipboard" ? I18n.tr("Clipboard") : I18n.tr("Windows")
    readonly property string placeholder: mode === "app" ? I18n.tr("Search installed apps")
        : mode === "all" ? I18n.tr("Search apps, windows and files")
        : mode === "file" ? I18n.tr("File name, path or filter")
        : mode === "clipboard" ? I18n.tr("Search clipboard history") : I18n.tr("Search open windows")

    // Cache the presentation records, not a freshly allocated catalogue for
    // every keystroke. Never mix the private clipboard into general search.
    readonly property var windows: {
        if (!open || (mode !== "all" && mode !== "window"))
            return [];
        WindowService.revision;
        return (WindowService.records || []).map(record => ({
            kind: "window", windowId: record.windowId, title: record.title,
            subtitle: record.identity?.name ?? record.identity?.desktopId ?? "",
            desktopId: record.identity?.desktopId ?? "", icon: record.iconSource ?? "",
            lastActive: WindowService.lastActivatedAtOf(record.windowId)
        }));
    }
    readonly property bool includesApps: open && (mode === "app" || (mode === "all" && query.trim().length > 0))
    readonly property var apps: {
        if (!includesApps)
            return [];
        AppPresentationService.catalogRevision;
        AppPresentationService.revision;
        return AppPresentationService.catalog().map(item => ({
            kind: "app", title: item.displayName, subtitle: item.desktopId,
            icon: item.iconSource, desktopId: item.desktopId
        }));
    }

    // Keep a small session-only history; don't persist filenames or queries.
    property var usage: ({})
    function remember(item) {
        const key = Ranking.keyOf(item);
        const choices = {};
        choices[key] = { count: (usage[key]?.count || 0) + 1, last: Date.now() };
        for (const prior of Object.keys(usage).slice(0, 127)) {
            if (prior !== key)
                choices[prior] = usage[prior];
        }
        usage = choices;
    }

    readonly property var localResults: Ranking.rankLocal(windows, apps, query, usage)
    readonly property bool includesFiles: open && (mode === "all" || mode === "file")
    property var fileResults: []
    property int searchSerial: 0
    property int sentSerial: -1
    property int inFlight: 0
    property bool searching: false
    property bool unavailable: false
    readonly property bool searchUnsupported: PlatformClient.capabilityProbeComplete
        && !PlatformClient.supports("file.search")
    property bool limited: false
    property bool watching: true
    property bool searchEnabled: true
    property string actionError: ""
    property bool actionPending: false
    property int actionSerial: 0
    property string selectedKey: ""
    property string previousMode: ""
    readonly property string home: Quickshell.env("HOME") || ""

    function fileRow(item) {
        let folder = item.path.slice(0, item.path.lastIndexOf("/")) || "/";
        if (home && folder.startsWith(home + "/"))
            folder = "~" + folder.slice(home.length);
        const size = item.directory ? I18n.tr("Folder") : Qt.locale().formattedDataSize(item.size, 1);
        const date = Qt.formatDateTime(new Date(item.modified * 1000), "yyyy-MM-dd");
        return { kind: "file", title: item.name, path: item.path, directory: item.directory,
            subtitle: folder, detail: size + "  ·  " + date, score: item.score,
            icon: AppPresentationService.iconSource(item.icon)
                || AppPresentationService.iconSource("text-x-generic") };
    }

    function scheduleSearch(clear) {
        ++searchSerial;
        if (clear) {
            if (fileResults.length)
                fileResults = [];
            unavailable = false;
            limited = false;
            watching = true;
            searchEnabled = true;
        }
        searching = includesFiles;
        if (includesFiles)
            Qt.callLater(root.sendSearch);
    }
    function sendSearch() {
        // Coalesce input during the first directory walk. Keep room for a
        // new query to overtake an older one, without filling the IPC queue.
        if (!includesFiles || inFlight >= 2 || sentSerial === searchSerial)
            return;
        if (!PlatformClient.connected) {
            searching = false;
            unavailable = true;
            return;
        }
        if (!PlatformClient.capabilityProbeComplete)
            return;
        if (searchUnsupported) {
            searching = false;
            unavailable = true;
            fileResults = [];
            return;
        }
        const serial = searchSerial;
        sentSerial = serial;
        ++inFlight;
        const needle = query.trim();
        // Opening the panel warms the index even before the first character.
        const warmup = !needle && mode === "all";
        PlatformClient.request("file.search", { query: needle, limit: warmup ? 1 : 40 }, response => {
            --root.inFlight;
            if (serial !== root.searchSerial || !root.includesFiles) {
                if (root.includesFiles && root.sentSerial !== root.searchSerial)
                    Qt.callLater(root.sendSearch);
                return;
            }
            root.searching = false;
            root.unavailable = !response?.ok;
            root.limited = response?.result?.limited === true || response?.result?.incomplete === true;
            root.watching = response?.result?.watching !== false;
            root.searchEnabled = response?.result?.enabled !== false;
            root.fileResults = warmup || root.unavailable ? []
                : (response.result.items || []).map(item => root.fileRow(item));
        });
    }
    Connections {
        target: PlatformClient
        function onCapabilityProbeCompleteChanged() {
            if (PlatformClient.capabilityProbeComplete && root.includesFiles)
                root.scheduleSearch(true);
        }
        function onTransportChanged(connected) {
            if (root.includesFiles)
                root.scheduleSearch(true);
        }
        function onEventReceived(eventName, payload) {
            if (eventName === "file.search-changed" && root.includesFiles
                    && (root.mode === "file" || root.query.trim()))
                root.scheduleSearch(false);
        }
    }

    readonly property var clipboardResults: {
        if (mode !== "clipboard")
            return [];
        ClipboardService.revision;
        ClipboardService.pinnedRevision;
        const needle = query.trim().toLowerCase();
        const matches = [];

        if (root.clipboardPinnedOnly) {
            const pinned = ClipboardService.pinned || [];
            for (let i = 0; i < pinned.length; i++) {
                const item = pinned[i];
                const title = item.isImage ? I18n.tr("Image") : item.preview;
                if (needle && !title.toLowerCase().includes(needle))
                    continue;
                matches.push({
                    kind: "clipboard",
                    title: title,
                    subtitle: item.isImage ? I18n.tr("Pinned image · Enter to copy") : I18n.tr("Pinned text · Enter to copy"),
                    icon: BundledIcons.source(item.isImage
                        ? "clipboard.image" : "clipboard.text"),
                    isImage: item.isImage,
                    preview: item.preview,
                    selectionRecord: "",
                    pinId: item.pinId,
                    pinned: true,
                    thumbnailSource: item.thumbnailPath
                        ? "file://" + item.thumbnailPath : ""
                });
            }
            return matches;
        }

        const entries = ClipboardService.entries || [];
        for (let i = 0; i < entries.length; i++) {
            const entry = entries[i];
            if (!needle || entry.preview.toLowerCase().includes(needle)) {
                const pinId = ClipboardService.pinIdFor(entry);
                matches.push({
                    kind: "clipboard",
                    title: entry.isImage ? I18n.tr("Image") : entry.preview,
                    subtitle: entry.isImage ? I18n.tr("Image clipboard · %1").arg(entry.preview.slice(2, -2).trim()) : I18n.tr("Text clipboard · Enter to copy"),
                    icon: BundledIcons.source(entry.isImage
                        ? "clipboard.image" : "clipboard.text"),
                    isImage: entry.isImage,
                    preview: entry.preview,
                    selectionRecord: entry.record,
                    pinId: pinId,
                    pinned: pinId !== "",
                    thumbnailSource: ""
                });
            }
        }
        return matches;
    }
    readonly property var results: mode === "clipboard" ? clipboardResults
        : includesFiles ? Ranking.merge(localResults, fileResults, usage) : localResults
    readonly property int resultCount: results.length
    readonly property int visibleResultCount: Math.min(6, resultCount)
    // Keep the translated newest badge clear of the 28 px delete target,
    // its 2 px inset, the badge padding and its 7 px trailing margin.
    TextMetrics {
        id: newestMetrics
        text: I18n.tr("Newest")
        font.pixelSize: AppearanceTokens.typography.px(8)
        font.weight: Font.DemiBold
    }
    // Short translations still occupy a 34 px badge.
    readonly property real clipboardCellMinimum: 38 + Math.max(34, newestMetrics.advanceWidth + 10)
    readonly property int gridColumnCount: mode === "clipboard"
        ? Math.max(1, Math.min(5, Math.floor(gridView.width / clipboardCellMinimum)))
        : 5
    readonly property int visibleGridRowCount: Math.min(3, Math.ceil(resultCount / gridColumnCount))

    visible: popupMotion.mapped
    color: "transparent"
    // Cover the output without reserving space or moving the foreground app.
    // Clipboard placement already accounts for KWin's reserved areas.
    exclusionMode: ExclusionMode.Ignore
    focusable: open
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    // Only a transition from focused to unfocused should dismiss search.
    // Window.active also emits during creation of the backing surface.
    // Leave the clipboard's confirmation dialog and paste handoff alone.
    readonly property bool hasKeyboardFocus: contentItem.Window.active
    onHasKeyboardFocusChanged: {
        if (!hasKeyboardFocus && open && mode !== "clipboard")
            closeRequested();
    }
    contentItem.enabled: open
    mask: open ? null : emptyInputRegion
    Region { id: emptyInputRegion }
    // Blur only the compact search card; the rest of the screen remains an
    // untouched, transparent Spotlight-style surface.
    BackgroundEffect.blurRegion: (root.visible && dialog.radius > 0)
        ? dialogSurface.blurRegion : null
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    // QuickSearch result icon with the same appearance settings as Dock.
    // Unlike the shared AppIcon component, this samples IconImage's backing
    // texture directly. It deliberately avoids ShaderEffectSource: QuickSearch
    // repeatedly hides and re-shows its PanelWindow, and a source-item capture
    // can retain the old QQuickWindow across that transition.
    component ResultIcon: Item {
        id: resultIcon
        property string iconSource: ""
        readonly property bool fontGlyph: iconSource.startsWith("kos-icon:")
        BundledIcon {
            anchors.fill: parent
            visible: resultIcon.fontGlyph
            name: resultIcon.fontGlyph ? resultIcon.iconSource.substring(9) : ""
            color: ThemeService.foregroundColor
        }

        // Color mode with no tint/desaturation renders the icon unchanged, so
        // draw it directly and skip the ShaderEffect pass entirely.
        readonly property bool needsEffect: IconAppearanceService.mode !== "color"
            || IconAppearanceService.saturation !== 1.0
            || IconAppearanceService.tintEnabled !== 0.0

        IconImage {
            id: sourceImage
            anchors.fill: parent
            source: resultIcon.fontGlyph ? "" : resultIcon.iconSource
            smooth: true
            // Theme icon: synchronous, see AppIcon.qml.
            asynchronous: false
            // Match AppIcon: cache the overwhelmingly common direct-color
            // path, but leave the live ShaderEffect source uncached.
            backer.cache: !resultIcon.needsEffect
                && IconThemeReloadService.pixmapCacheAllowed
            visible: !resultIcon.fontGlyph && !resultIcon.needsEffect
        }

        ShaderEffect {
            anchors.fill: parent
            visible: !resultIcon.fontGlyph && resultIcon.needsEffect
            property variant source: sourceImage.backer
            property real opacityMult: IconAppearanceService.mode === "color"
                ? 1.0 : IconAppearanceService.opacity
            property real sat: IconAppearanceService.mode === "color"
                ? 1.0 : IconAppearanceService.saturation
            property real iconTintEnabled: IconAppearanceService.tintEnabled
            property color iconTintColor: IconAppearanceService.tintColor
            fragmentShader: Qt.resolvedUrl("../../shaders/icon_effect.frag.qsb")
        }
    }

    property bool clipboardSettingsOpen: false
    // Clipboard list is narrowed to the pin store.
    property bool clipboardPinnedOnly: false

    readonly property string clearAction: open ? ClipboardHistory.clearAction(mode, resultCount,
        clipboardPinnedOnly, query, ClipboardService.historyTruncated) : "hidden"
    onClearActionChanged: {
        if (clearAction !== "confirm" && clearDialog?.requestedOpen)
            clearDialog.close();
    }

    function requestClearHistory() {
        if (clearAction === "confirm") {
            clipboardSettingsOpen = false;
            clearDialog.open();
        } else if (clearAction === "clear") {
            ClipboardService.clearAll();
        }
    }

    readonly property DesktopConfirmDialog clearDialog: DesktopConfirmDialog {
        targetScreen: root.screen
        iconName: "clipboard.text"
        titleText: I18n.tr("Clear clipboard history?")
        bodyText: I18n.tr("This will delete all history, including entries not shown here. Pinned items will be kept.")
        confirmText: I18n.tr("Clear all")
        confirmEnabled: requestedOpen && root.clearAction === "confirm"
        onAccepted: {
            if (confirmEnabled)
                ClipboardService.clearAll();
        }
    }

    // Star toggles the pin; the platform owns both the payload and its preview
    // file, so unpinning is also what deletes them from disk.
    function togglePin(item) {
        if (!item)
            return;
        if (item.pinId)
            ClipboardService.unpinById(item.pinId);
        else if (item.selectionRecord)
            ClipboardService.pinEntry(item.selectionRecord, item.preview);
    }

    // Removing a row: in the pin view it drops the pin, in the history view it
    // drops the history entry (the platform takes that entry's preview with
    // it). A pinned history entry survives, which is what pinning promised.
    function removeItem(item) {
        if (!item)
            return;
        if (root.clipboardPinnedOnly) {
            if (item.pinId)
                ClipboardService.unpinById(item.pinId);
            return;
        }
        if (item.selectionRecord)
            ClipboardService.deleteEntry(item.selectionRecord);
    }

    function thumbnailForResult(item) {
        ClipboardService.thumbnailRevision;
        if (!item?.isImage)
            return "";
        if (item.pinId && !item.selectionRecord)
            return item.thumbnailSource ?? "";
        return ClipboardService.thumbnailSourceFor({
            isImage: true, record: item.selectionRecord
        });
    }

    function reset(clearQuery) {
        ++actionSerial;
        actionPending = false;
        actionError = "";
        selectedKey = "";
        if (clearQuery)
            query = "";
        scheduleSearch(true);
        clipboardSettingsOpen = false;
        clipboardPinnedOnly = false;
        // Start at the first result in the current mode and ordering.
        selectedIndex = 0;
        focusTimer.restart();
        if (mode === "clipboard") {
            if (viewMode === "grid")
                gridView.positionViewAtBeginning();
            else
                resultView.positionViewAtBeginning();
        }
    }

    // A Wayland commit can leave Qt's composing flag set with an empty
    // preedit. Only discount it when our own input panel confirms it is idle.
    readonly property bool inputPanelIdle: InputMethodService.takeoverActive && !InputMethodService.visible
    function composingQuery() {
        return searchInput.inputMethodComposing && (!root.inputPanelIdle || searchInput.preeditText.length > 0);
    }

    // Plain arrow keys follow the grid, as in the launcher. With a modifier
    // they keep moving and selecting inside the search text.
    function moveInGrid(event) {
        if (viewMode !== "grid" || resultCount < 2
                || (event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier
                | Qt.AltModifier | Qt.MetaModifier)))
            return false;
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right)
            moveSelection(event.key === Qt.Key_Left ? -1 : 1);
        else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
            moveSelection(GridSelection.rowStep(selectedIndex, event.key === Qt.Key_Up ? -1 : 1,
                resultCount, gridColumnCount) - selectedIndex);
        else
            return false;
        return true;
    }

    function deleteCurrentSelection() {
        if (root.mode !== "clipboard" || root.selectedIndex < 0 || root.selectedIndex >= root.resultCount)
            return;
        root.removeItem(root.results[root.selectedIndex]);
    }

    function select(index) {
        selectedIndex = index;
        if (mode !== "clipboard")
            selectedKey = Ranking.keyOf(results[index]);
    }

    function moveSelection(delta) {
        if (resultCount === 0)
            return;
        select((selectedIndex + delta + resultCount) % resultCount);
        if (viewMode === "grid")
            gridView.positionViewAtIndex(selectedIndex, GridView.Contain);
        else
            resultView.positionViewAtIndex(selectedIndex, ListView.Contain);
    }

    function activateSelection(copyOnly, properties) {
        if (selectedIndex < 0 || selectedIndex >= resultCount)
            return;
        const result = results[selectedIndex];
        if (result.kind === "file") {
            if (actionPending) return;
            actionPending = true;
            actionError = "";
            const serial = ++actionSerial;
            const querySerial = searchSerial;
            const done = response => {
                if (serial !== root.actionSerial) return;
                root.actionPending = false;
                if (response?.ok) {
                    root.remember(result);
                    if (querySerial === root.searchSerial)
                        root.closeRequested();
                } else {
                    root.actionError = properties
                        ? I18n.tr("Could not open properties. Install or start a compatible file manager such as Dolphin.")
                        : copyOnly ? I18n.tr("Could not show the item in its folder. Check the file manager and try again.")
                        : I18n.tr("Could not open the item. Check that it exists and has a default application.");
                }
            };
            if (PlatformClient.capabilityProbeComplete
                && ((properties && !PlatformClient.supports("file.properties"))
                    || (copyOnly && !PlatformClient.supports("file.reveal")))) {
                done({ ok: false });
                return;
            }
            if (properties)
                PlatformClient.request("file.properties", { paths: [result.path] }, done);
            else if (copyOnly)
                PlatformClient.request("file.reveal", { path: result.path }, done);
            else
                PlatformClient.request("file.open", { path: result.path }, done);
            return;
        } else if (result.kind === "window") {
            remember(result);
            // Use the Dock facade so its shared active indicator can begin
            // travelling before this focusable search layer closes.
            DockModelService.activateWindow(result.windowId);
        } else if (result.kind === "clipboard") {
            // Closing is what hands keyboard focus back; the controller injects
            // Ctrl+V once that has actually happened.
            root.pasteRequested(result, copyOnly === true);
        } else {
            // App results carry a desktopId only. launch() resolves the live
            // entry itself, so nothing here holds a DesktopEntry reference.
            remember(result);
            AppActionService.launch(result);
        }
        closeRequested();
    }

    onOpenChanged: {
        if (open) popupMotion.open()
        else {
            ++searchSerial;
            popupMotion.close();
        }
        if (open) {
            previousMode = mode;
            reset(true);
            if (mode === "clipboard") {
                ClipboardService.refresh();
                ClipboardService.refreshPinned();
            }
        }
    }
    Component.onCompleted: {
        previousMode = mode;
        if (open) {
            popupMotion.open();
            reset(true);
        }
    }
    onModeChanged: {
        if (open)
            reset(previousMode === "clipboard" || mode === "clipboard");
        previousMode = mode;
    }
    onQueryChanged: {
        actionError = "";
        selectedKey = "";
        selectedIndex = 0;
        scheduleSearch(true);
    }
    onResultsChanged: {
        // An asynchronous response must not change a deliberate keyboard
        // selection to a different file under the same row number.
        if (selectedKey) {
            const at = results.findIndex(row => Ranking.keyOf(row) === selectedKey);
            if (at >= 0) {
                selectedIndex = at;
                return;
            }
            selectedKey = "";
        }
        selectedIndex = Math.max(0, Math.min(selectedIndex, results.length - 1));
    }
    Timer {
        id: focusTimer
        interval: 1
        repeat: false
        onTriggered: { if (root.open) searchInput.forceActiveFocus(); }
    }

    // A copy can arrive while the palette is already open. Refreshing the
    // light-weight cliphist index here makes it appear without reopening.
    Timer {
        interval: 800
        repeat: true
        running: root.open && root.mode === "clipboard"
        onTriggered: ClipboardService.refresh()
    }

    // There is intentionally no dimmed visual overlay. This transparent input
    // catcher preserves the natural Spotlight behaviour: a click outside the
    // compact search card simply dismisses it.
    MouseArea {
        anchors.fill: parent
        z: -1
        onClicked: {
            if (root.clipboardSettingsOpen) {
                root.clipboardSettingsOpen = false;
                return;
            }
            root.closeRequested();
        }
    }

    Rectangle {
        id: dialog
        objectName: "quicksearch-dialog"
        width: root.mode === "clipboard" ? Math.min(580, Math.max(1, root.placementBounds.width - 24)) : 580
        height: root.resultCount > 0
            ? (searchHeader.height + 6 + 6 + (root.viewMode === "grid" ? gridView.height : resultView.height) + 10 + searchHint.height)
            : (searchHeader.height + 6 + 50 + searchHint.height)
        // Shared readability outline so foreground text stays legible on
        // varying wallpapers. Dark themes use a dark outline for light text;
        // light themes use a light outline for dark text.
        readonly property color textOutlineColor: ThemeService.isDark
            ? Qt.rgba(0.05, 0.08, 0.12, 0.38)
            : Qt.rgba(1, 1, 1, 0.50)
        x: root.mode === "clipboard" ? root.clipboardPosition.x : (parent.width - width) / 2
        y: root.mode === "clipboard" ? root.clipboardPosition.y : Math.round(parent.height * 0.16)
        radius: AppearanceTokens.surface.pick(AppearanceTokens.shape.extraLarge, 28)
        color: "transparent"
        opacity: root.revealProgress

        LiquidGlassPanel {
            id: dialogSurface
            anchors.fill: parent
            radius: dialog.radius
            cornerExponent: AppearanceTokens.shape.cornerExponent
            // The card carries the offset within the full-output surface;
            // its blur must follow both centered and caret-based placement.
            blurAnchor: dialog
            baseColor: ThemeService.isDark
                ? Qt.rgba(0.08, 0.09, 0.12, 0.35)
                : Qt.rgba(0.95, 0.95, 0.98, 0.50)
            // QuickSearch stays neutral. Wallpaper-derived tint makes this
            // transient surface look coloured even when only KWin liquid
            // glass is intended to be enabled globally.
            ambientStrength: 0.0
            // Match the launcher: a readable mid-level scrim over the results.
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: "balanced"
        }

        Item {
            id: searchHeader
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                topMargin: 6
            }
            height: 44
            z: 1

            // The editable search field: a liquid-glass capsule
            LiquidGlassPanel {
                id: fieldPill
                anchors {
                    left: parent.left
                    right: parent.right
                    leftMargin: 12
                    rightMargin: 12
                    top: parent.top
                    bottom: parent.bottom
                }
                radius: AppearanceTokens.surface.pick(AppearanceTokens.shape.medium, height / 2)
                cornerExponent: AppearanceTokens.shape.cornerExponent
                baseColor: ThemeService.isDark
                    ? Qt.rgba(1, 1, 1, 0.07)
                    : Qt.rgba(0, 0, 0, 0.06)
                surfaceOpacity: 1.0
                materialDepth: 1.0
                bottomShadeVisible: false
                // Keep the input capsule neutral as well; the previous 0.8
                // wallpaper tint was especially visible on colourful walls.
                ambientStrength: 0.0

                // Inner top-edge glow: a thin bright line hugging the capsule's
                // upper rim, the hallmark of iOS liquid components.
                Rectangle {
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        leftMargin: fieldPill.radius * 0.7
                        rightMargin: fieldPill.radius * 0.7
                    }
                    height: 1
                    radius: 0.5
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.0) }
                        GradientStop { position: 0.25; color: Qt.rgba(1, 1, 1, 0.28) }
                        GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.4) }
                        GradientStop { position: 0.75; color: Qt.rgba(1, 1, 1, 0.28) }
                        GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
                    }
                }

                // Focus ring over the glass body.
                Rectangle {
                    anchors.fill: parent
                    radius: fieldPill.contentRadius
                    color: "transparent"
                    border.width: searchInput.activeFocus ? 1 : 0
                    border.color: ThemeService.isDark
                        ? Qt.rgba(1, 1, 1, 0.40)
                        : Qt.rgba(0, 0, 0, 0.25)
                }
            }

            BundledIcon {
                anchors {
                    left: fieldPill.left
                    leftMargin: 14
                    verticalCenter: fieldPill.verticalCenter
                }
                name: "search.query"
                color: AppearanceTokens.content.glassInk(0.72)
                size: 20
                outlined: ThemeService.isDark
                outlineColor: dialog.textOutlineColor
            }

            TextInput {
                id: searchInput
                objectName: "quicksearch-input"
                anchors {
                    left: fieldPill.left
                    leftMargin: 44
                    // Follow the hint and action row instead of a fixed margin:
                    // translated labels are wider than the English ones.
                    right: modeHint.visible ? modeHint.left : headerActions.left
                    rightMargin: 10
                    verticalCenter: fieldPill.verticalCenter
                }
                color: ThemeService.foregroundColor
                font {
                    family: AppearanceTokens.typography.textFamily
                    pixelSize: AppearanceTokens.typography.px(15)
                }
                clip: true
                selectByMouse: true
                text: root.query
                onTextEdited: {
                    root.query = text;
                    root.selectedIndex = 0;
                }
                Keys.onPressed: function (event) {
                    if (root.composingQuery())
                        return;
                    if (root.moveInGrid(event)) {
                        event.accepted = true;
                        return;
                    }
                    const control = (event.modifiers & Qt.ControlModifier) !== 0;
                    const list = root.viewMode === "list";
                    if (control && event.key >= Qt.Key_0 && event.key <= Qt.Key_3) {
                        root.modeRequested(["all", "app", "file", "window"][event.key - Qt.Key_0]);
                        event.accepted = true;
                    } else if ((list && event.key === Qt.Key_Down) || (control && event.key === Qt.Key_N)) {
                        root.moveSelection(1);
                        event.accepted = true;
                    } else if ((list && event.key === Qt.Key_Up) || (control && event.key === Qt.Key_P)) {
                        root.moveSelection(-1);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        root.activateSelection(control && root.mode !== "clipboard", (event.modifiers & Qt.AltModifier) !== 0);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Escape) {
                        if (root.clipboardSettingsOpen) {
                            root.clipboardSettingsOpen = false;
                            event.accepted = true;
                        } else {
                            root.closeRequested();
                            event.accepted = true;
                        }
                    } else if (event.key === Qt.Key_Tab) {
                        root.modeCycleRequested();
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Delete && control
                               && (event.modifiers & Qt.ShiftModifier)) {
                        if (root.mode === "clipboard") {
                            root.deleteCurrentSelection();
                            event.accepted = true;
                        }
                    }
                }

                GlassText {
                    id: searchPlaceholder
                    anchors.fill: parent
                    visible: !searchInput.text && !root.composingQuery()
                    text: root.placeholder
                    color: AppearanceTokens.content.glassInk(0.54)
                    font: searchInput.font
                    elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                    style: ThemeService.isDark ? Text.Raised : Text.Normal
                    styleColor: dialog.textOutlineColor
                }
            }

            // Mode hint. It sits outside the action row and only takes the
            // width the search field can spare, so the placeholder is never cut
            // first: long translations drop the sort note, then the hint itself.
            GlassText {
                id: modeHint
                readonly property string shortText: root.modeTitle + I18n.tr(" · Tab")
                readonly property string fullText: root.modeTitle + (root.mode === "clipboard"
                    ? (root.clipboardPinnedOnly ? I18n.tr(" · Pinned") : I18n.tr(" · Newest first")) : "")
                    + I18n.tr(" · Tab")
                readonly property real budget: headerActions.x - fieldPill.x - 44 - 10
                    - modeHint.anchors.rightMargin
                    - Math.min(searchPlaceholder.implicitWidth, fieldPill.width * 0.45)
                TextMetrics {
                    id: modeHintFull
                    font: modeHint.font
                    text: modeHint.fullText
                }
                TextMetrics {
                    id: modeHintShort
                    font: modeHint.font
                    text: modeHint.shortText
                }
                anchors {
                    right: headerActions.left
                    rightMargin: 8
                    verticalCenter: fieldPill.verticalCenter
                }
                visible: modeHintShort.advanceWidth <= budget
                text: modeHintFull.advanceWidth <= budget ? fullText : shortText
                color: AppearanceTokens.content.glassInk(0.46)
                font.pixelSize: AppearanceTokens.typography.px(11)
                style: ThemeService.isDark ? Text.Raised : Text.Normal
                styleColor: dialog.textOutlineColor
            }

            Row {
                id: headerActions
                anchors {
                    right: fieldPill.right
                    rightMargin: 10
                    verticalCenter: fieldPill.verticalCenter
                }
                spacing: 6

                Item {
                    objectName: "quicksearch-clear-history"
                    visible: root.clearAction !== "hidden"
                    width: clearText.implicitWidth + 12
                    height: 22
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: clearMouse.containsMouse
                            ? (ThemeService.isDark ? Qt.rgba(1, 0.3, 0.3, 0.22) : Qt.rgba(0.9, 0.1, 0.1, 0.12))
                            : "transparent"
                    }

                    GlassText {
                        id: clearText
                        anchors.centerIn: parent
                        text: I18n.tr("Clear")
                        color: clearMouse.containsMouse
                            ? "#ff453a"
                            : AppearanceTokens.content.glassInk(0.60)
                        font.pixelSize: AppearanceTokens.typography.px(11)
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }

                    MouseArea {
                        id: clearMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.requestClearHistory()
                    }
                }

                // Pinned-only filter. A chip rather than a second tab row keeps
                // the palette height it already had.
                Item {
                    visible: root.mode === "clipboard"
                    width: pinFilterText.implicitWidth + 12
                    height: 22
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: root.clipboardPinnedOnly
                            ? (ThemeService.isDark ? Qt.rgba(0.30, 0.56, 0.94, 0.32) : Qt.rgba(0.0, 0.50, 0.90, 0.18))
                            : (pinFilterMouse.containsMouse
                                ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.08))
                                : "transparent")
                        border.width: root.clipboardPinnedOnly ? 1 : 0
                        border.color: ThemeService.isDark
                            ? Qt.rgba(0.66, 0.82, 1, 0.40) : Qt.rgba(0.0, 0.50, 0.90, 0.30)
                    }

                    GlassText {
                        id: pinFilterText
                        anchors.centerIn: parent
                        text: I18n.tr("Pinned %1").arg(ClipboardService.pinnedCount)
                        color: root.clipboardPinnedOnly
                            ? (ThemeService.isDark ? Qt.rgba(0.84, 0.93, 1, 0.96) : "#0066cc")
                            : AppearanceTokens.content.glassInk(0.60)
                        font.pixelSize: AppearanceTokens.typography.px(11)
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }

                    MouseArea {
                        id: pinFilterMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.clipboardPinnedOnly = !root.clipboardPinnedOnly;
                            root.selectedIndex = 0;
                        }
                    }
                }

                // Settings button (toggles clipboard settings popover)
                Item {
                    visible: root.mode === "clipboard"
                    width: 22
                    height: 22
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: (settingsMouse.containsMouse || root.clipboardSettingsOpen)
                            ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(0, 0, 0, 0.10))
                            : "transparent"
                    }

                    BundledIcon {
                        anchors.centerIn: parent
                        name: "search.settings"
                        color: root.clipboardSettingsOpen
                            ? (ThemeService.isDark ? "#64b5ff" : "#0066cc")
                            : AppearanceTokens.content.glassInk(0.70)
                        size: 13
                        outlined: ThemeService.isDark
                        outlineColor: dialog.textOutlineColor
                    }

                    MouseArea {
                        id: settingsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.clipboardSettingsOpen = !root.clipboardSettingsOpen
                    }
                }

                Item {
                    width: 22
                    height: 22
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: viewToggle.containsMouse ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.08)) : "transparent"
                    }

                    BundledIcon {
                        anchors.centerIn: parent
                        // The button advertises the layout selected by a click.
                        name: root.viewMode === "list" ? "search.view.grid" : "search.view.list"
                        color: AppearanceTokens.content.glassInk(0.76)
                        size: 16
                        outlined: ThemeService.isDark
                        outlineColor: dialog.textOutlineColor
                    }

                    MouseArea {
                        id: viewToggle
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.viewModeToggleRequested()
                    }
                }
            }
        }

        // Settings popover panel
        Rectangle {
            id: settingsPopover
            opacity: root.mode === "clipboard" && root.clipboardSettingsOpen ? 1 : 0
            visible: (root.mode === "clipboard" && root.clipboardSettingsOpen) || opacity > 0
            enabled: root.mode === "clipboard" && root.clipboardSettingsOpen
            scale: 0.96 + 0.04 * opacity
            transformOrigin: Item.TopRight
            Behavior on opacity { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
            z: 20
            width: 320
            height: settingsContent.implicitHeight + 24
            radius: 18
            color: "transparent"
            anchors {
                top: searchHeader.bottom
                topMargin: 4
                right: parent.right
                rightMargin: 12
            }

            // The popover floats over the result list inside the same window.
            // On glass themes KWin only blurs what lies behind the window, so
            // without this backing the rows read straight through the text.
            Rectangle {
                anchors.fill: parent
                radius: settingsPopover.radius
                color: ThemeService.isDark
                    ? Qt.rgba(0.12, 0.13, 0.16, 0.94)
                    : Qt.rgba(0.96, 0.96, 0.98, 0.94)
                border.width: 1
                border.color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.08)
            }

            LiquidGlassPanel {
                anchors.fill: parent
                radius: settingsPopover.radius
                cornerExponent: AppearanceTokens.shape.cornerExponent
                baseColor: ThemeService.isDark
                    ? Qt.rgba(0.12, 0.13, 0.16, 0.95)
                    : Qt.rgba(0.96, 0.96, 0.98, 0.95)
                ambientStrength: 0.0
            }

            Column {
                id: settingsContent
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: 12
                }
                spacing: 10

                // Header
                Row {
                    width: parent.width
                    GlassText {
                        width: parent.width - 24
                        elide: Text.ElideRight
                        text: I18n.tr("Clipboard Preferences")
                        font { pixelSize: AppearanceTokens.typography.px(13); bold: true; family: AppearanceTokens.typography.textFamily }
                        color: ThemeService.foregroundColor
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }
                    BundledIcon {
                        width: 24
                        name: "search.clearQuery"
                        size: 18
                        color: AppearanceTokens.content.glassInk(0.60)
                        outlined: ThemeService.isDark
                        outlineColor: dialog.textOutlineColor
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.clipboardSettingsOpen = false
                        }
                    }
                }

                // Divider
                Rectangle {
                    width: parent.width
                    height: 1
                    color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.08)
                }

                // Watch Images row
                Row {
                    width: parent.width
                    spacing: 6
                    Column {
                        width: parent.width - 46
                        spacing: 2
                        GlassText {
                            width: parent.width
                            elide: Text.ElideRight
                            text: I18n.tr("Monitor image content")
                            font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
                            color: ThemeService.foregroundColor
                            style: ThemeService.isDark ? Text.Raised : Text.Normal
                            styleColor: dialog.textOutlineColor
                        }
                        GlassText {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            text: I18n.tr("Automatically record screenshots and copied images")
                            font.pixelSize: AppearanceTokens.typography.px(10)
                            color: AppearanceTokens.content.glassInk(0.55)
                            style: ThemeService.isDark ? Text.Raised : Text.Normal
                            styleColor: dialog.textOutlineColor
                        }
                    }
                    // iOS switch pill
                    Rectangle {
                        width: 40
                        height: 22
                        radius: 11
                        anchors.verticalCenter: parent.verticalCenter
                        color: ClipboardService.watchImages
                            ? "#34c759"
                            : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.15))
                        Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }

                        Rectangle {
                            width: 18
                            height: 18
                            radius: 9
                            anchors.verticalCenter: parent.verticalCenter
                            x: ClipboardService.watchImages ? parent.width - width - 2 : 2
                            Behavior on x { NumberAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }
                            color: "#ffffff"
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ClipboardService.setWatchImages(!ClipboardService.watchImages)
                        }
                    }
                }

                // Max history limit row
                Column {
                    width: parent.width
                    spacing: 6

                    GlassText {
                        text: I18n.tr("History size")
                        font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
                        color: ThemeService.foregroundColor
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }

                    Row {
                        spacing: 6
                        Repeater {
                            model: [50, 100, 200, 500]
                            Rectangle {
                                width: (settingsContent.width - 18) / 4
                                height: 26
                                radius: 6
                                color: ClipboardService.maxItems === modelData
                                    ? (ThemeService.isDark ? Qt.rgba(0.20, 0.50, 0.95, 0.40) : Qt.rgba(0.0, 0.45, 0.85, 0.20))
                                    : (itemMouse.containsMouse
                                        ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08))
                                        : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.04)))
                                border.width: 1
                                border.color: ClipboardService.maxItems === modelData
                                    ? (ThemeService.isDark ? Qt.rgba(0.40, 0.70, 1, 0.60) : Qt.rgba(0.0, 0.45, 0.85, 0.50))
                                    : "transparent"

                                GlassText {
                                    anchors.centerIn: parent
                                    text: I18n.tr("%1 entries").arg(modelData)
                                    font.pixelSize: AppearanceTokens.typography.px(11)
                                    color: ClipboardService.maxItems === modelData
                                        ? (ThemeService.isDark ? "#64b5ff" : "#0066cc")
                                        : ThemeService.foregroundColor
                                    style: ThemeService.isDark ? Text.Raised : Text.Normal
                                    styleColor: dialog.textOutlineColor
                                }

                                MouseArea {
                                    id: itemMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ClipboardService.setMaxItems(modelData)
                                }
                            }
                        }
                    }
                }

                // Divider
                Rectangle {
                    width: parent.width
                    height: 1
                    color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.08)
                }

                // Global Shortcuts entry
                Rectangle {
                    width: parent.width
                    height: 32
                    radius: 8
                    color: shortcutMouse.containsMouse
                        ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08))
                        : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.04))

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        GlassText {
                            width: parent.width - 20
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            text: I18n.tr("⌨ Configure global shortcut (Meta+V)")
                            font { pixelSize: AppearanceTokens.typography.px(11); family: AppearanceTokens.typography.textFamily }
                            color: ThemeService.foregroundColor
                            style: ThemeService.isDark ? Text.Raised : Text.Normal
                            styleColor: dialog.textOutlineColor
                        }
                        BundledIcon {
                            width: 20
                            anchors.verticalCenter: parent.verticalCenter
                            name: "search.showAll"
                            size: 16
                        color: AppearanceTokens.content.glassInk(0.40)
                        }
                    }

                    MouseArea {
                        id: shortcutMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ClipboardService.openShortcutSettings()
                            root.clipboardSettingsOpen = false
                        }
                    }
                }
            }
        }

        ListView {
            id: resultView
            visible: root.viewMode === "list"
            anchors {
                top: searchHeader.bottom
                left: parent.left
                right: parent.right
                topMargin: 4
                leftMargin: 8
                rightMargin: 8
            }
            height: root.mode === "clipboard"
                ? Math.min(root.visibleResultCount * 52, Math.max(0, root.placementBounds.height - 90))
                : root.visibleResultCount * 52
            clip: true
            model: root.visible && visible ? root.results : null
            currentIndex: root.selectedIndex

            delegate: Item {
                id: resultItem
                readonly property string thumbnailSource: root.open && resultView.visible
                    && y + height > resultView.contentY
                    && y < resultView.contentY + resultView.height
                    ? root.thumbnailForResult(modelData) : ""
                required property var modelData
                required property int index
                width: resultView.width
                height: 52

                SelectionHighlight {
                    objectName: "quicksearch-item-selection-highlight"
                    anchors.fill: parent
                    cornerRadius: 20
                    enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                    hovered: resultMouse.containsMouse
                    selected: resultItem.index === root.selectedIndex
                    pressed: resultMouse.pressed
                    dark: ThemeService.isDark
                    fillStrength: 0.85
                    z: -1
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 20
                    visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                    color: resultItem.index === root.selectedIndex ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.08)) : "transparent"
                    z: -1
                }

                Rectangle {
                    width: 30
                    height: 30
                    radius: 8
                    anchors {
                        left: parent.left
                        leftMargin: 12
                        verticalCenter: parent.verticalCenter
                    }
                    visible: resultItem.modelData.isImage ?? false
                    color: Qt.rgba(0.30, 0.56, 0.94, 0.34)
                    border.width: 1
                    border.color: Qt.rgba(0.66, 0.82, 1, 0.42)

                    // The platform's rendered preview. Inset by the frame
                    // instead of corner-masked: a mask needs a captured backing
                    // texture, which this panel cannot hold across its rapid
                    // hide/show cycles (see the ResultIcon note below).
                    Image {
                        id: rowThumb
                        anchors.centerIn: parent
                        width: 26
                        height: 26
                        visible: resultItem.thumbnailSource !== ""
                        source: resultItem.thumbnailSource
                        sourceSize.width: 52
                        sourceSize.height: 52
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        cache: false
                    }
                }

                ResultIcon {
                    visible: resultItem.thumbnailSource === ""
                    width: resultItem.modelData.isImage ? 20 : 30
                    height: width
                    anchors {
                        left: parent.left
                        leftMargin: resultItem.modelData.isImage ? 17 : 12
                        verticalCenter: parent.verticalCenter
                    }
                    iconSource: resultItem.modelData.icon ?? ""
                }

                Column {
                    anchors {
                        left: parent.left
                        leftMargin: 54
                        // Clipboard rows end at the badge row (latest badge, star,
                        // delete), whose width follows the translated label.
                        right: root.mode === "clipboard" ? rowActions.left : fileInfo.visible ? fileInfo.left : parent.right
                        rightMargin: root.mode === "clipboard" ? 6 : 12
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 1

                    GlassText {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: resultItem.modelData.title
                        color: ThemeService.foregroundColor
                        elide: Text.ElideRight
                        font {
                            pixelSize: AppearanceTokens.typography.px(14)
                            weight: Font.DemiBold
                        }
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }

                    GlassText {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: resultItem.modelData.subtitle
                        color: AppearanceTokens.content.glassInk(0.68)
                        elide: resultItem.modelData.kind === "file" ? Text.ElideMiddle : Text.ElideRight
                        font.pixelSize: AppearanceTokens.typography.px(11)
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }
                }

                GlassText {
                    id: fileInfo
                    visible: resultItem.modelData.kind === "file"
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: resultItem.modelData.detail ?? ""
                    color: AppearanceTokens.content.glassInk(0.64)
                    font.pixelSize: AppearanceTokens.typography.px(11)
                }

                // Right action badges. z lifts the star and delete buttons over
                // the row-wide MouseArea declared below: input is delivered
                // topmost first, so without it the row swallows every press and
                // the icons are decoration. Same trick as the grid delete button.
                Row {
                    id: rowActions
                    anchors {
                        right: parent.right
                        rightMargin: 12
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 6
                    z: 2

                    // Latest badge
                    Rectangle {
                        visible: root.mode === "clipboard" && !root.clipboardPinnedOnly
                            && resultItem.index === 0
                        width: Math.max(38, newestLabel.implicitWidth + 12)
                        height: 18
                        radius: 9
                        anchors.verticalCenter: parent.verticalCenter
                        color: ThemeService.isDark ? Qt.rgba(0.30, 0.56, 0.94, 0.32) : Qt.rgba(0.0, 0.50, 0.90, 0.18)
                        border.width: 1
                        border.color: ThemeService.isDark ? Qt.rgba(0.66, 0.82, 1, 0.40) : Qt.rgba(0.0, 0.50, 0.90, 0.30)

                        GlassText {
                            id: newestLabel
                            anchors.centerIn: parent
                            text: I18n.tr("Newest")
                            color: ThemeService.isDark ? Qt.rgba(0.84, 0.93, 1, 0.94) : Qt.rgba(0.0, 0.45, 0.85, 1.0)
                            font.pixelSize: AppearanceTokens.typography.px(9)
                            font.weight: Font.DemiBold
                            style: ThemeService.isDark ? Text.Raised : Text.Normal
                            styleColor: dialog.textOutlineColor
                        }
                    }

                    // Pin toggle. Stays visible while pinned so the state is
                    // readable without hovering. The item is 28x28 around a
                    // 22x22 chip: glyph and hover circle keep their size, only
                    // the target grows, so a near miss lands on the star instead
                    // of the row and never fires the paste.
                    Item {
                        visible: root.mode === "clipboard"
                        width: 28
                        height: 28
                        anchors.verticalCenter: parent.verticalCenter
                        // Own hover is part of the condition because the badge
                        // sits above resultMouse: approaching from the screen
                        // edge lands on the badge without the row ever seeing an
                        // enter, and the icon must not be invisible-but-clickable.
                        opacity: (resultItem.modelData.pinned ?? false)
                            || pinButtonMouse.containsMouse
                            || resultMouse.containsMouse
                            || resultItem.index === root.selectedIndex ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve } }

                        Rectangle {
                            anchors.centerIn: parent
                            width: 22
                            height: 22
                            radius: 11
                            color: pinButtonMouse.containsMouse
                                ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(0, 0, 0, 0.09))
                                : "transparent"
                        }

                        BundledIcon {
                            anchors.centerIn: parent
                            name: (resultItem.modelData.pinned ?? false) ? "search.pin.pinned" : "search.pin.unpinned"
                            color: (resultItem.modelData.pinned ?? false)
                                ? (ThemeService.isDark ? "#ffd60a" : "#c08a00")
                                : AppearanceTokens.content.glassInk(0.68)
                            size: 13
                            outlined: ThemeService.isDark
                            outlineColor: dialog.textOutlineColor
                        }

                        MouseArea {
                            id: pinButtonMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.togglePin(resultItem.modelData)
                        }
                    }

                    // Delete single clipboard item button. Same 28x28 target
                    // around a 22x22 chip as the pin toggle.
                    Item {
                        visible: root.mode === "clipboard"
                        width: 28
                        height: 28
                        anchors.verticalCenter: parent.verticalCenter
                        opacity: deleteBtnMouse.containsMouse
                            || resultMouse.containsMouse
                            || resultItem.index === root.selectedIndex ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: AppearanceTokens.motion.instant.duration; easing.type: AppearanceTokens.motion.enterCurve } }

                        Rectangle {
                            anchors.centerIn: parent
                            width: 22
                            height: 22
                            radius: 11
                            color: deleteBtnMouse.containsMouse
                                ? (ThemeService.isDark ? Qt.rgba(1, 0.3, 0.3, 0.30) : Qt.rgba(1, 0.2, 0.2, 0.15))
                                : "transparent"
                        }

                        BundledIcon {
                            anchors.centerIn: parent
                            name: "search.clipboard.remove"
                            color: deleteBtnMouse.containsMouse ? "#ff453a"
                                : AppearanceTokens.content.glassInk(0.60)
                            size: 16
                            outlined: ThemeService.isDark
                            outlineColor: dialog.textOutlineColor
                        }

                        MouseArea {
                            id: deleteBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.removeItem(resultItem.modelData)
                        }
                    }
                }

                MouseArea {
                    id: resultMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    onPositionChanged: root.select(resultItem.index)
                    onClicked: function (mouse) {
                        root.select(resultItem.index);
                        // Ctrl (or middle click) means "only put it on the
                        // clipboard", for pasting somewhere else later.
                        root.activateSelection((mouse.modifiers & Qt.ControlModifier) !== 0
                            || mouse.button === Qt.MiddleButton);
                    }
                }
            }

            // Smooth wheel scrolling keeps the selected result in context.
            KosKineticScroll { flickable: resultView }
        }

        GridView {
            id: gridView
            visible: root.viewMode === "grid"
            property point lastPointer: Qt.point(-1, -1)
            onVisibleChanged: lastPointer = Qt.point(-1, -1)

            // Scrolling can send hover events to a new delegate under a stationary pointer.
            function hoverResult(index, position) {
                if (Math.abs(position.x - lastPointer.x) < 0.5 && Math.abs(position.y - lastPointer.y) < 0.5)
                    return;
                lastPointer = position;
                root.select(index);
            }

            anchors {
                top: searchHeader.bottom
                left: parent.left
                right: parent.right
                topMargin: 4
                leftMargin: 8
                rightMargin: 8
            }
            height: root.mode === "clipboard"
                ? Math.min(root.visibleGridRowCount * 94, Math.max(0, root.placementBounds.height - 90))
                : root.visibleGridRowCount * 94
            cellWidth: width / root.gridColumnCount
            cellHeight: 94
            clip: true
            model: root.visible && visible ? root.results : null
            currentIndex: root.selectedIndex

            delegate: Item {
                id: gridResultItem
                readonly property string thumbnailSource: root.open && gridView.visible
                    && y + height > gridView.contentY
                    && y < gridView.contentY + gridView.height
                    ? root.thumbnailForResult(modelData) : ""
                required property var modelData
                required property int index
                width: gridView.cellWidth
                height: gridView.cellHeight

                SelectionHighlight {
                    objectName: "quicksearch-grid-selection-highlight"
                    anchors {
                        fill: parent
                        margins: 3
                    }
                    cornerRadius: 11
                    enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                    hovered: gridMouse.containsMouse
                    selected: gridResultItem.index === root.selectedIndex
                    pressed: gridMouse.pressed
                    dark: ThemeService.isDark
                    fillStrength: 0.85
                    z: -1
                }

                Rectangle {
                    anchors {
                        fill: parent
                        margins: 3
                    }
                    radius: 11
                    visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                    color: gridResultItem.index === root.selectedIndex ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.08)) : "transparent"
                    z: -1
                }

                Rectangle {
                    visible: root.mode === "clipboard" && !root.clipboardPinnedOnly
                        && gridResultItem.index === 0
                    width: Math.max(34, gridNewestLabel.implicitWidth + 10)
                    height: Math.max(17, gridNewestLabel.implicitHeight + 4)
                    radius: height / 2
                    anchors {
                        right: parent.right
                        rightMargin: 7
                        top: parent.top
                        topMargin: 7
                    }
                    color: ThemeService.isDark ? Qt.rgba(0.30, 0.56, 0.94, 0.36) : Qt.rgba(0.0, 0.50, 0.90, 0.18)

                    GlassText {
                        id: gridNewestLabel
                        anchors.centerIn: parent
                        text: newestMetrics.text
                        color: ThemeService.isDark ? Qt.rgba(0.84, 0.93, 1, 0.96) : Qt.rgba(0.0, 0.45, 0.85, 1.0)
                        font: newestMetrics.font
                        style: ThemeService.isDark ? Text.Raised : Text.Normal
                        styleColor: dialog.textOutlineColor
                    }
                }

                // Delete button on grid item. 28x28 target, 20x20 chip: the
                // margins shrink by 4 so the chip keeps its old position while
                // the clickable area grows around it.
                Item {
                    visible: root.mode === "clipboard" && (gridMouse.containsMouse || gridResultItem.index === root.selectedIndex)
                    width: 28
                    height: 28
                    anchors {
                        left: parent.left
                        leftMargin: 2
                        top: parent.top
                        topMargin: 2
                    }
                    z: 2

                    Rectangle {
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        radius: 10
                        color: gridDeleteMouse.containsMouse
                            ? (ThemeService.isDark ? Qt.rgba(1, 0.3, 0.3, 0.35) : Qt.rgba(1, 0.2, 0.2, 0.20))
                            : (ThemeService.isDark ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(1, 1, 1, 0.60))
                    }

                    BundledIcon {
                        anchors.centerIn: parent
                        name: "search.clipboard.remove"
                        color: gridDeleteMouse.containsMouse ? "#ff453a"
                            : AppearanceTokens.content.glassInk(0.80)
                        size: 14
                        outlined: ThemeService.isDark
                        outlineColor: dialog.textOutlineColor
                    }

                    MouseArea {
                        id: gridDeleteMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.removeItem(gridResultItem.modelData)
                    }
                }

                Rectangle {
                    width: 50
                    height: 50
                    radius: 13
                    anchors {
                        horizontalCenter: parent.horizontalCenter
                        top: parent.top
                        topMargin: 5
                    }
                    visible: gridResultItem.modelData.isImage ?? false
                    color: Qt.rgba(0.30, 0.56, 0.94, 0.34)
                    border.width: 1
                    border.color: Qt.rgba(0.66, 0.82, 1, 0.42)

                    Image {
                        anchors.centerIn: parent
                        width: 42
                        height: 42
                        visible: gridResultItem.thumbnailSource !== ""
                        source: gridResultItem.thumbnailSource
                        sourceSize.width: 84
                        sourceSize.height: 84
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        cache: false
                    }
                }

                ResultIcon {
                    visible: gridResultItem.thumbnailSource === ""
                    width: gridResultItem.modelData.isImage ? 34 : 42
                    height: width
                    anchors {
                        horizontalCenter: parent.horizontalCenter
                        top: parent.top
                        topMargin: gridResultItem.modelData.isImage ? 13 : 9
                    }
                    iconSource: gridResultItem.modelData.icon ?? ""
                }

                GlassText {
                    anchors {
                        left: parent.left
                        right: parent.right
                        leftMargin: 7
                        rightMargin: 7
                        top: parent.top
                        topMargin: 56
                    }
                    textFormat: Text.PlainText
                    text: gridResultItem.modelData.title
                    color: ThemeService.foregroundColor
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    font {
                        pixelSize: AppearanceTokens.typography.px(11)
                        weight: Font.DemiBold
                    }
                    style: ThemeService.isDark ? Text.Raised : Text.Normal
                    styleColor: dialog.textOutlineColor
                }

                GlassText {
                    visible: gridResultItem.modelData.kind === "file" || !!gridResultItem.modelData.isImage
                    textFormat: Text.PlainText
                    anchors {
                        left: parent.left
                        right: parent.right
                        leftMargin: 6
                        rightMargin: 6
                        top: parent.top
                        topMargin: 71
                    }
                    text: gridResultItem.modelData.kind === "file" ? gridResultItem.modelData.subtitle
                        : gridResultItem.modelData.subtitle.replace(
                        I18n.tr("Image clipboard · %1").arg(""), "")
                    color: AppearanceTokens.content.glassInk(0.54)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    font.pixelSize: AppearanceTokens.typography.px(9)
                    style: ThemeService.isDark ? Text.Raised : Text.Normal
                    styleColor: dialog.textOutlineColor
                }

                MouseArea {
                    id: gridMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    onPositionChanged: function (mouse) {
                        if (containsMouse && !pressed)
                            gridView.hoverResult(gridResultItem.index, mapToItem(null, mouse.x, mouse.y));
                    }
                    onClicked: function (mouse) {
                        root.select(gridResultItem.index);
                        root.activateSelection((mouse.modifiers & Qt.ControlModifier) !== 0
                            || mouse.button === Qt.MiddleButton);
                    }
                }
            }

            KosKineticScroll { flickable: gridView }
        }

        GlassText {
            id: searchHint
            visible: root.actionError.length > 0 || (root.includesFiles && root.resultCount > 0)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 5
            height: visible ? Math.max(24, contentHeight + 8) : 0
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.pixelSize: AppearanceTokens.typography.px(11)
            color: AppearanceTokens.content.glassInk(0.68)
            textFormat: Text.PlainText
            text: root.actionError || (root.actionPending ? I18n.tr("Opening…")
                : root.searchUnsupported ? I18n.tr("Update the platform service to enable file search")
                : root.unavailable ? I18n.tr("File search unavailable")
                : !root.searchEnabled ? I18n.tr("Choose search folders in Settings → Launcher → Quick Search")
                : root.limited ? I18n.tr("Some folders are unavailable. Check Quick Search in Settings.")
                : !root.watching ? I18n.tr("Folder watching is limited; searches periodically refresh the index")
                : root.mode === "file" && !root.query.trim()
                    ? I18n.tr("Try  ext:pdf     size:>1mb     modified:7d     type:folder")
                : root.results[root.selectedIndex]?.kind === "file"
                    ? I18n.tr("Enter  Open     Ctrl+Enter  Show in folder     Alt+Enter  Properties")
                    : I18n.tr("Ctrl+1  Apps     Ctrl+2  Files     Ctrl+3  Windows     Ctrl+0  All"))
        }

        GlassText {
            visible: root.resultCount === 0
            anchors {
                top: searchHeader.bottom
                topMargin: 8
                left: parent.left
                right: parent.right
            }
            height: 40
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: root.includesFiles ? (root.searchUnsupported ? I18n.tr("Update the platform service to enable file search")
                : root.unavailable ? I18n.tr("File search unavailable")
                    : root.searching ? I18n.tr("Searching…")
                    : !root.searchEnabled ? I18n.tr("Choose search folders in Settings → Launcher → Quick Search")
                    : root.limited ? I18n.tr("No matches in indexed folders")
                    : root.mode === "all" && !root.query.trim() ? I18n.tr("Type to search") : I18n.tr("No results"))
                : root.mode === "app" ? I18n.tr("No matching apps")
                : (root.mode === "clipboard"
                    ? (root.clipboardPinnedOnly ? I18n.tr("Nothing pinned yet")
                        : (ClipboardService.historyAvailable ? I18n.tr("Clipboard history is empty")
                            : I18n.tr("Clipboard history unavailable: install cliphist and wl-clipboard")))
                    : I18n.tr("No matching windows"))
            color: AppearanceTokens.content.glassInk(0.52)
            font.pixelSize: AppearanceTokens.typography.px(13)
            style: ThemeService.isDark ? Text.Raised : Text.Normal
            styleColor: dialog.textOutlineColor
        }
    }
}
