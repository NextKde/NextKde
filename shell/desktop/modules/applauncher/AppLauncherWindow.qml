import QtQuick
import QtQuick.Effects
import QtQuick.Dialogs
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.platform
import "../../../Kos/Ui"
import "../../../shared/qml/controls" as LiquidControls
import "LauncherGeometry.mjs" as LauncherGeometry

// Output-bound application-launcher surface. The panel itself spans the
// output only to make centering reliable. The visible glass card follows Dock
// once it is large enough, but keeps a usable minimum at initial/small sizes.
PanelWindow {
    id: root
    readonly property bool glassSelectionEnabled:
        AppearanceTokens.surface.selectionHighlightStyle === "glass"

    // Distinguish this surface from other quickshell panels so the glass
    // plugin can give it its own highlight direction.
    WlrLayershell.namespace: "quickshell-applauncher"
    // The Dock and Bar are Top-layer surfaces. In card presentations the
    // launcher rides Overlay so it sits above the Dock rather than compete
    // with its icon hit region. The fullscreen presentation covers the whole
    // output, and the user wants the Bar and Dock visible above it there —
    // so fullscreen demotes this surface to Top while Dock/Bar promote
    // themselves to Overlay in lockstep (all three rebind live; layer-shell
    // supports runtime layer changes).
    WlrLayershell.layer: isFullscreenMode ? WlrLayer.Top : WlrLayer.Overlay

    // The module root passes this state explicitly (as QuickSearch does) so
    // every output-bound variant shares one reliable visibility binding.
    property bool open: false
    // Keep visibility independent from PanelWindow.screen: screen resolution
    // depends on the backing surface and would form a binding loop here.
    property bool outputAvailable: false
    readonly property bool panelVisible: popupMotion.mapped && (AppLauncherService.dockWidth > 0 || isFullscreenMode || isCenterMode)
    readonly property bool inputActive: open && panelVisible
    // GridView delegates (icons, folder 3x3 previews, labels) dominate the
    // launcher's heap cost, and the model bindings below kept them alive
    // indefinitely: closing only hid the window while the fullscreen pagers
    // stayed populated, so one fullscreen visit permanently parked a whole
    // page of delegates. Models gate on this flag and empty once the close
    // animation has finished plus a grace period, so quick reopen never
    // pays the rebuild. The window itself must stay mapped — Quickshell
    // discards its backing QQuickWindow on visible:false.
    property bool contentAlive: true
    readonly property int contentGraceMs: 3000

    readonly property string displayMode: AppLauncherConfigService.displayMode
    readonly property var layoutProfile: AppLauncherConfigService.profileForMode(displayMode)
    readonly property real configIconSize: AppLauncherConfigService.iconPixelSize(displayMode)
    readonly property real configFontSize: AppLauncherConfigService.fontPixelSize(displayMode)
    readonly property real gridGap: AppLauncherConfigService.gridGap(displayMode)
    readonly property int resolvedFontWeight: {
        const w = layoutProfile.fontWeight
        if (w === "bold") return Font.Bold
        if (w === "medium") return Font.Medium
        return Font.Normal
    }

    readonly property bool isFullscreenMode: displayMode === "fullscreen"
    readonly property bool isCenterMode: displayMode === "center"
    readonly property bool isBottomWideMode: displayMode === "bottomWide"
    readonly property bool isBottomMode: displayMode === "bottom" || isBottomWideMode
    // Fullscreen is a separate Launchpad presentation, not a stretched bottom
    // sheet. Keep its pages independent from the persisted application order.
    property int fullscreenPage: 0
    readonly property int fullscreenPageSize: Math.max(1,
        appGrid ? appGrid.fullscreenPageSize : 1)
    readonly property int fullscreenPageCount: Math.max(1,
        Math.ceil(filteredApplications.length / fullscreenPageSize))
    readonly property int fullscreenPageOffset: isFullscreenMode
        ? fullscreenPage * fullscreenPageSize : 0
    readonly property real gridIconSize: configIconSize
    readonly property color launcherForegroundColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.surfaceForeground, (isFullscreenMode
            ? Qt.rgba(1, 1, 1, 0.94) : AppLauncherService.dockForegroundColor))
    onFilteredApplicationsChanged: {
        root.cancelFullscreenPageTransition();
        _clampFullscreenPage();
    }
    // Synchronous page moves (keyboard paging, search reset, clamping) go
    // through a full pager resync; animated transitions rotate slots inside
    // commitFullscreenPageTransition while the state guard keeps this off.
    onFullscreenPageChanged: {
        if (fullscreenSwipeState === 0)
            syncPagerSlots();
    }

    // Automatically determine whether dark or light mode is active based on foreground color
    readonly property bool isDark: {
        const c = AppLauncherService.dockForegroundColor
        return (c.r * 0.299 + c.g * 0.587 + c.b * 0.114) > 0.5
    }

    // The card follows the Dock edge: bottom dock floats centered above the
    // dock, side docks float vertically centered beside it.
    readonly property bool dockAtBottom: AppLauncherService.dockPosition !== "left"
        && AppLauncherService.dockPosition !== "right"
    readonly property bool dockAtLeft: AppLauncherService.dockPosition === "left"
    readonly property bool dockAtRight: AppLauncherService.dockPosition === "right"

    function inspectGlass() {
        const glass = launcherSurface.inspectGlass();
        const legacyBlurDeclared = BackgroundEffect.blurRegion !== null;
        return JSON.stringify({
            screen: root.screen ? root.screen.name : null,
            open: root.open, outputAvailable: root.outputAvailable,
            visible: root.visible, panelVisible: root.panelVisible,
            glassOpacity: popupMotion.glassOpacity, pendingIcons: popupMotion.pendingIcons,
            settledOpen: popupMotion.settledOpen,
            blurDeclared: glass.continuousBlurSupported
                ? glass.shapeActive && glass.shapeEnabled : legacyBlurDeclared,
            legacyBlurRegionDeclared: legacyBlurDeclared,
            continuousBlurSupported: glass.continuousBlurSupported,
            shapeActive: glass.shapeActive,
            shapeEnabled: glass.shapeEnabled,
            materialOpacity: glass.materialOpacity,
            blurSigma: glass.blurSigma,
            geometry: {x: background.x, y: background.y, width: background.width, height: background.height}
        });
    }

    Component.onCompleted: console.log("[AppLauncherWindow] created")
    onOpenChanged: {
        console.log("[AppLauncherWindow] received open=" + open);
        if (open) {
            contentGraceTimer.stop();
            const needsContentRebuild = !root.contentAlive;
            root.contentAlive = true;
            // Populate a cold catalog before mapping, not on the final frames.
            const needsCatalogBuild = applicationsDirty && applications.length === 0;
            if (needsCatalogBuild) {
                applicationCatalogRefresh.stop();
                root.rebuildApplications();
            } else if (applicationsDirty) {
                applicationCatalogRefresh.restart();
            }
            root.cancelFullscreenPageTransition();
            root.syncPagerSlots();
            // Let model/delegate creation settle before starting a cold-open
            // animation. Theme icon loading must remain on the GUI thread.
            // A close before this deferred call must not reopen the surface.
            if (needsContentRebuild || needsCatalogBuild) {
                Qt.callLater(function () {
                    if (root.open)
                        popupMotion.open();
                });
            } else {
                popupMotion.open();
            }
        } else {
            popupMotion.close();
        }
    }

    LauncherMotion {
        motionPolicy: AppearanceTokens.motion
        reduceMotion: AppearanceConfigService.reduceMotion
        style: AppLauncherConfigService.motionSettings.style
        id: popupMotion
        target: launcherContent
        onSettledOpenChanged: {
            if (settledOpen && root.applicationsDirty)
                applicationCatalogRefresh.restart();
        }
    }
    onScreenChanged: console.log("[AppLauncherWindow] screen changed=" + !!screen)
    // Sizing and placement live in LauncherGeometry.mjs so CI can exercise
    // the math without a compositor: this block used to be an inline ternary
    // tree, and the side-Dock shape regressions had no test anywhere.
    readonly property var _cardSize: LauncherGeometry.launcherSize({
        displayMode: root.displayMode,
        screenWidth: screen ? screen.width : 0,
        screenHeight: screen ? screen.height : 0,
        dockPosition: AppLauncherService.dockPosition,
        dockWidth: AppLauncherService.dockWidth
    })
    readonly property real launcherWidth: _cardSize.width
    readonly property real launcherHeight: _cardSize.height
    // Preserve the resolved catalogue while hidden. Theme icons deliberately
    // load on the GUI thread, so clearing this model on close made every open
    // rebuild and synchronously decode the first screen of icons.
    property var applications: []
    // Hidden apps stay in the catalogue; they only leave the grid. This second
    // projection is the restore panel's model.
    property var hiddenApplications: []
    property bool applicationsDirty: true

    function rebuildApplications() {
        AppPresentationService.catalogRevision;
        AppPresentationService.revision;
        const catalogue = AppPresentationService.catalog();
        const apps = [];
        const hidden = [];
        for (let i = 0; i < catalogue.length; i++) {
            const presentation = catalogue[i];
            const appId = presentation.rawAppId;
            if (!appId)
                continue;
            if (AppLauncherConfigService.hiddenAppIds.indexOf(appId) >= 0) {
                hidden.push({
                    id: appId,
                    name: presentation.displayName,
                    icon: presentation.iconSource
                });
                continue;
            }
            apps.push({
                id: appId,
                name: presentation.displayName,
                icon: presentation.iconSource,
                defaultName: presentation.defaultName,
                defaultIcon: presentation.defaultIcon
            });
        }
        applications = apps;
        hiddenApplications = hidden;
        applicationsDirty = false;
    }

    // Prewarm after startup has settled. Catalogue changes while hidden are
    // coalesced here instead of becoming work on the launcher's opening frame.
    Timer {
        id: applicationCatalogRefresh
        interval: root.open ? 160 : 750
        repeat: false
        running: true
        onTriggered: {
            // Keep the current model throughout either transition. Completion
            // or hiding will reschedule a dirty catalog after it settles.
            if (root.panelVisible && !popupMotion.settledOpen)
                return;
            if (root.applicationsDirty)
                root.rebuildApplications();
        }
    }

    Connections {
        target: AppPresentationService
        function onCatalogRevisionChanged() {
            root.applicationsDirty = true;
            applicationCatalogRefresh.restart();
        }
        function onRevisionChanged() {
            root.applicationsDirty = true;
            applicationCatalogRefresh.restart();
        }
    }

    Connections {
        target: AppLauncherConfigService
        function onHiddenAppIdsChanged() {
            root.applicationsDirty = true;
            applicationCatalogRefresh.restart();
        }
    }
    property string query: ""
    property int selectedIndex: 0
    // Selection is shown only when it has keyboard/search intent. Leaving a
    // permanent highlight on the first icon makes the resting grid look like
    // it already has focus, especially on a translucent background.
    property bool keyboardSelectionActive: false
    // Long press enters an iPadOS-like editing state. This is launcher-local:
    // it never changes the Dock's separate pinned-app edit mode.
    property bool editMode: false
    readonly property var orderedApplications: AppLauncherConfigService.orderedApplications(applications)
    readonly property var rootGridItems: AppLauncherConfigService.rootGridItems(applications)
    property var openFolder: null
    // Restore panel for apps hidden with "Hide app". Launcher-local, because
    // the fullscreen presentation offers no edit mode to reach it from.
    property bool hiddenAppsOpen: false
    // Keep a stable snapshot during the close animation. `openFolder` remains
    // the live persistence target; `displayedFolder` is only presentation.
    property var displayedFolder: null
    property bool folderDialogOpen: false
    property real folderBlurProgress: (folderDialogOpen || hiddenAppsOpen || editingApplication !== null) ? 1 : 0
    Behavior on folderBlurProgress {
        NumberAnimation {
            duration: AppearanceTokens.motion.slow.duration
            easing.type: AppearanceTokens.motion.enterCurve
        }
    }
    property bool folderRenameActive: false
    property string folderRenameText: ""
    property var editingApplication: null
    property string editorName: ""
    property string editorIcon: ""
    property string editorIconStatus: ""
    // Native file choosers are ordinary toplevel dialogs. Temporarily lower
    // this layer-shell surface and release its keyboard focus so the chooser
    // can sit above it and receive input on Hyprland.
    property bool externalDialogOpen: false
    // Folder editing is intentionally independent from root edit mode: the
    // root grid must not start wiggling behind an open folder dialog.
    property bool folderEditMode: false
    // Reordering updates the GridView model asynchronously. Preserve its
    // viewport across that update so a drag release never looks like the
    // launcher panel itself has jumped vertically.
    property real pendingGridContentY: -1
    // Root-grid drag preview is presentation-only. The persisted model changes
    // once on release; these indices make neighboring tiles smoothly reserve
    // the prospective slot while the pointer is moving.
    property int rootDragSourceIndex: -1
    property int rootDragTargetIndex: -1
    // Folder contents use an independent preview state. The root grid stays
    // frozen behind the modal, so sharing indices would make the two GridViews
    // calculate offsets against incompatible cell geometry.
    property int folderPreviewSourceIndex: -1
    property int folderPreviewTargetIndex: -1
    // Folder creation is intentionally a slower gesture than sorting. A tile
    // only becomes a merge target after the dragged app rests on it briefly.
    property string folderMergeTargetKey: ""
    property bool folderMergeArmed: false
    // This is visual-only feedback for the same 650ms dwell used by
    // `folderMergeTimer`. It makes the distinction between "reorder" and
    // "create/add to folder" explicit without adding a second gesture rule.
    property real folderMergeProgress: 0
    Behavior on folderMergeProgress {
        NumberAnimation {
            // motion-exception: Folder-merge dwell follows the drag acceptance clock.
            duration: 650
            easing.type: Easing.Linear
        }
    }
    // A short press acknowledgement belongs to the launcher presentation,
    // not the app-launch operation. The app starts immediately; this keeps
    // the UI responsive while still letting the user see what was activated.
    property var launchFeedbackItem: null

    // ===== Fullscreen Launchpad drag paging =====
    // Pages slide 1:1 with the pointer like the macOS Launchpad: the live
    // grid moves together with a real neighbor-page copy, and release snaps
    // by travel distance plus release velocity. 0 = idle, 1 = finger is
    // dragging, 2 = settling toward fullscreenSettleTarget.
    property int fullscreenSwipeState: 0
    property real fullscreenPageDragOffset: 0
    property int fullscreenSettleTarget: 0
    property real fullscreenSwipeVelocity: 0
    // A drag past the system threshold must never also register as a click
    // on a tile or the dismiss catcher. Cleared one loop turn after release.
    property bool fullscreenSwipeSuppressClick: false
    readonly property real fullscreenPageSlideWidth: Math.max(1, launcherContentArea.width)
    readonly property real fullscreenPageTrackOffset: isFullscreenMode
        ? fullscreenPageDragOffset : 0
    // Float page position drives the page dots so they interpolate while a
    // drag or settle animation is in flight instead of snapping on commit.
    readonly property real fullscreenPageProgress: isFullscreenMode
        ? fullscreenPage - fullscreenPageDragOffset / fullscreenPageSlideWidth
        : fullscreenPage
    // +1 = travelling toward the next page, -1 = previous, 0 = resting.
    readonly property int fullscreenSwipeDirection: {
        if (fullscreenSwipeState === 1) {
            if (fullscreenPageDragOffset < -1)
                return 1;
            if (fullscreenPageDragOffset > 1)
                return -1;
        } else if (fullscreenSwipeState === 2) {
            if (fullscreenSettleTarget > fullscreenPage)
                return 1;
            if (fullscreenSettleTarget < fullscreenPage)
                return -1;
        }
        return 0;
    }
    NumberAnimation {
        id: fullscreenSettleAnimation
        target: root
        property: "fullscreenPageDragOffset"
        // motion-exception: Swipe settling uses remaining travel, not a UI transition tier.
        easing.type: Easing.OutCubic
        onFinished: root.commitFullscreenPageTransition()
    }
    Timer {
        id: fullscreenSwipeClickReset
        interval: 1
        repeat: false
        onTriggered: root.fullscreenSwipeSuppressClick = false
    }

    function searchScore(app, needle) {
        const name = String(app.name || "").toLowerCase();
        const appId = String(app.id || "").toLowerCase();
        if (name === needle)
            return 0;
        if (name.startsWith(needle))
            return 1;
        // Treat spaces and common desktop-entry separators as word breaks.
        // This lets e.g. "code" find "Visual Studio Code" before a loose
        // substring while still behaving sensibly for non-Latin app names.
        // ⚠️ 字符类必须单反斜杠：`[\\s]` 在 JS 正则里是"字面反斜杠+
        // 字母 s"——空格不分割、每个小写 s 反而当分隔符（"Visual Studio
        // Code" 被切成 Vi/ual…，词首匹配从未生效，实测踩过）
        const words = name.split(/[\s._-]+/);
        for (let i = 0; i < words.length; i++) {
            if (words[i].startsWith(needle))
                return 2;
        }
        if (appId.startsWith(needle))
            return 3;
        if (name.includes(needle))
            return 4;
        return appId.includes(needle) ? 5 : 6;
    }

    readonly property var filteredApplications: {
        const needle = query.trim().toLowerCase();
        if (!needle)
            return rootGridItems;
        const ranked = [];
        for (let i = 0; i < orderedApplications.length; i++) {
            const app = orderedApplications[i];
            const score = searchScore(app, needle);
            if (score < 6)
                ranked.push({
                    app: app,
                    score: score,
                    originalIndex: i
                });
        }
        // Preserve the user's existing order whenever two results are equally
        // relevant. Search ranking is therefore ephemeral presentation, not a
        // hidden rewrite of the launcher layout.
        ranked.sort(function (left, right) {
            return left.score !== right.score ? left.score - right.score : left.originalIndex - right.originalIndex;
        });
        return ranked.map(function (result) {
            return {
                type: "app",
                app: result.app
            };
        });
    }

    function launchApplication(app, feedbackItem) {
        if (!AppActionService.launch(app))
            return;
        // Launching an app completes this first-stage launcher flow.
        // Future settings can make this behavior configurable.
        if (feedbackItem) {
            launchFeedbackItem = feedbackItem;
            launchFeedbackTimer.restart();
        } else {
            AppLauncherService.hide();
        }
    }

    function showApplicationMenu(app, anchorItem) {
        if (!app)
            return;
        if (appContextMenu.visible && appContextMenu.application
                && appContextMenu.application.id === app.id) {
            dismissApplicationMenu()
            return
        }
        appContextMenu.application = app
        appContextMenu.anchorItem = anchorItem
        appContextMenu.clear()
        appContextMenu.addItem("application-open", I18n.tr("Open app"), "open")
        appContextMenu.addItem("launcher.menu.sendToDesktop",
            I18n.tr("Send to Desktop"), "send-to-desktop")
        appContextMenu.addItem("edit-rename", I18n.tr("Edit app"), "edit")
        const pinned = DockModelService.isAppPinned(app.id)
        appContextMenu.addItem(pinned ? "unpin" : "pin",
            pinned ? I18n.tr("Unpin from Dock") : I18n.tr("Pin to Dock"),
            pinned ? "unpin" : "pin")
        appContextMenu.show()
    }

    function dismissApplicationMenu() {
        appContextMenu.hide()
    }

    // The launcher stays open after sending an app to the desktop, so the
    // result needs an explicit surface. Success is visible as the new icon;
    // an existing shortcut or a failed write would otherwise look like a
    // no-op.
    function notifyDesktopShortcutResult(ok, created) {
        if (ok && created)
            return
        const summary = ok
            ? I18n.tr("Shortcut already exists on Desktop")
            : I18n.tr("Could not create the desktop shortcut")
        PlatformClient.request("notify", {
            summary: summary,
            body: "",
            icon: "",
            appName: "NextKDE",
            urgency: "normal"
        }, function(response) {
            if (!response?.ok)
                console.warn("[AppLauncher] shortcut notify failed: "
                    + (response?.error?.message || "platform unavailable"))
        })
    }

    function showApplicationEditor(app) {
        if (!app)
            return;
        editingApplication = app;
        editorName = app.name;
        // Store the editable source form, not the resolved theme path, so an
        // icon theme change can still resolve a user-entered icon name.
        editorIcon = (AppLauncherConfigService.appOverrides[app.id] || ({})).icon || app.defaultIcon;
        editorIconStatus = "";
        appEditorNameFocusTimer.restart();
    }

    function closeApplicationEditor() {
        editingApplication = null;
        editorName = "";
        editorIcon = "";
        editorIconStatus = "";
    }

    function closeHiddenApps() {
        hiddenAppsOpen = false;
        Qt.callLater(root.focusSearch);
    }

    function focusSearch() {
        if (inputActive && !externalDialogOpen && !editingApplication && searchBar.enabled)
            searchBar.forceActiveFocus();
    }

    // Restoring the last app leaves nothing to list, so the panel retires
    // itself instead of showing an empty card.
    onHiddenApplicationsChanged: {
        if (hiddenAppsOpen && hiddenApplications.length === 0)
            closeHiddenApps();
    }

    function saveApplicationEditor() {
        if (!editingApplication)
            return;
        console.log("[AppLauncher] save editor app=" + editingApplication.id + " icon=" + editorIcon);
        AppLauncherConfigService.updateAppOverride(editingApplication.id, editorName, editorIcon, editingApplication.defaultName, editingApplication.defaultIcon);
        closeApplicationEditor();
    }

    function hideEditedApplication() {
        if (!editingApplication)
            return;
        AppActionService.hide(editingApplication.id);
        closeApplicationEditor();
    }

    function chooseCustomIcon() {
        if (editingApplication) {
            editorIconStatus = "";
            customIconFileDialog.open();
        }
    }

    function pasteClipboardIcon() {
        if (!editingApplication)
            return;
        editorIconStatus = I18n.tr("Importing PNG from clipboard…");
        AppLauncherConfigService.importClipboardPngIcon(editingApplication.id);
    }

    function showFolder(folder, _originDelegate) {
        folderCloseTimer.stop();
        displayedFolder = folder;
        openFolder = folder;
        // Opening a folder from root edit mode continues the same editing
        // session, so its children are immediately sortable/removable.
        folderEditMode = editMode;
        folderRenameActive = false;
        folderRenameText = folder.name;
        // Construct at the collapsed state first, then drive the open
        // transition next frame so the fade+scale Behavior catches it.
        folderDialogOpen = false;
        folderOpenTimer.restart();
    }

    function closeFolder() {
        if (!displayedFolder)
            return;
        folderOpenTimer.stop();
        folderEditMode = false;
        folderRenameActive = false;
        // The dialog fades+scales out via its Behaviors; the close timer
        // outlasts that so the page only tears down once it has visually
        // collapsed.
        folderDialogOpen = false;
        folderCloseTimer.restart();
    }

    function beginFolderRename() {
        if (!openFolder)
            return;
        folderRenameText = openFolder.name;
        folderRenameActive = true;
        folderRenameFocusTimer.restart();
    }

    function commitFolderRename() {
        if (!openFolder)
            return;
        const name = folderRenameText.trim() || I18n.tr("Folder");
        AppLauncherConfigService.renameFolder(openFolder.id, name);
        const refreshed = rootGridItems.find(function (item) {
            return item.type === "folder" && item.id === root.openFolder.id;
        });
        if (refreshed) {
            openFolder = refreshed;
            displayedFolder = refreshed;
            folderRenameText = refreshed.name;
        }
        folderRenameActive = false;
    }

    function moveSelection(delta) {
        root.cancelFullscreenPageTransition();
        const count = filteredApplications.length;
        if (count === 0)
            return;
        keyboardSelectionActive = true;
        // Grid navigation should stop at its edges. Wrapping from the first
        // result to the final row is fast but surprising in an app launcher.
        selectedIndex = Math.max(0, Math.min(count - 1, selectedIndex + delta));
        if (isFullscreenMode) {
            // onFullscreenPageChanged resyncs the pager slots.
            fullscreenPage = Math.floor(selectedIndex / fullscreenPageSize)
        } else {
            appGrid.positionViewAtIndex(selectedIndex, GridView.Contain);
        }
    }

    function clearSearch() {
        root.cancelFullscreenPageTransition();
        if (!query.length)
            return false;
        searchBar.text = "";
        query = "";
        selectedIndex = 0;
        fullscreenPage = 0;
        keyboardSelectionActive = false;
        return true;
    }

    function fullscreenPageSlice(page) {
        const start = Math.max(0, page) * fullscreenPageSize
        return filteredApplications.slice(start, start + fullscreenPageSize)
    }

    function stepFullscreenPage(delta) {
        return gotoFullscreenPage(fullscreenPage + delta)
    }

    // Animated page switch shared by the wheel, the dots and drag release.
    // Returns false when the pager is busy or the target equals the current
    // page, so callers can decide whether to swallow the input.
    function gotoFullscreenPage(page) {
        if (!isFullscreenMode || fullscreenSwipeState !== 0)
            return false
        const target = Math.max(0, Math.min(fullscreenPageCount - 1,
            Math.round(page)))
        if (target === fullscreenPage)
            return false
        if (Math.abs(target - fullscreenPage) > 1) {
            // Multi-slot dot jumps have no rendered neighbor to slide in;
            // fall back to the synchronous path. The pager resyncs through
            // onFullscreenPageChanged.
            fullscreenPage = target
            selectedIndex = target * fullscreenPageSize
            keyboardSelectionActive = false
            return true
        }
        startFullscreenPageTransition(target)
        return true
    }

    function updateFullscreenSwipeTranslation(dx) {
        let offset = dx
        // Edge pages resist with rubber-band friction instead of exposing
        // an empty neighbor slot.
        if (offset > 0 && fullscreenPage <= 0)
            offset *= 0.35
        else if (offset < 0 && fullscreenPage >= fullscreenPageCount - 1)
            offset *= 0.35
        fullscreenPageDragOffset = offset
    }

    function settleFullscreenSwipe() {
        const dx = fullscreenPageDragOffset
        const v = fullscreenSwipeVelocity
        let target = fullscreenPage
        if (dx < -fullscreenPageSlideWidth * 0.32 || v < -700)
            target = fullscreenPage + 1
        else if (dx > fullscreenPageSlideWidth * 0.32 || v > 700)
            target = fullscreenPage - 1
        startFullscreenPageTransition(target)
    }

    function startFullscreenPageTransition(target) {
        const clamped = Math.max(0, Math.min(fullscreenPageCount - 1,
            Math.round(target)))
        const w = fullscreenPageSlideWidth
        const to = clamped > fullscreenPage ? -w : (clamped < fullscreenPage ? w : 0)
        if (clamped === fullscreenPage && Math.abs(to - fullscreenPageDragOffset) < 1) {
            fullscreenPageDragOffset = 0
            return
        }
        fullscreenSettleTarget = clamped
        fullscreenSwipeState = 2
        // Duration scales with the remaining travel so a late flick settles
        // quickly while a full page turn keeps the Launchpad's unhurried glide.
        const dist = Math.abs(to - fullscreenPageDragOffset)
        // motion-exception: Remaining swipe travel determines the 180–420ms settling window.
        fullscreenSettleAnimation.duration = Math.max(180,
            Math.min(420, Math.round(dist / w * 480)))
        fullscreenSettleAnimation.to = to
        fullscreenSettleAnimation.restart()
    }

    function commitFullscreenPageTransition() {
        const dir = fullscreenSettleTarget > fullscreenPage ? 1
            : (fullscreenSettleTarget < fullscreenPage ? -1 : 0)
        // Slot rotation happens while the state is still "settling" so the
        // fullscreenPage assignment below cannot trigger a pager resync.
        if (dir !== 0)
            rotatePagerSlots(dir);
        fullscreenPage = fullscreenSettleTarget;
        if (dir !== 0) {
            selectedIndex = fullscreenSettleTarget * fullscreenPageSize;
            keyboardSelectionActive = false;
        }
        fullscreenSwipeState = 0;
        fullscreenPageDragOffset = 0;
    }

    // The fullscreen pager keeps three persistent page grids (previous,
    // current, next). Committing a page turn only re-labels which grid owns
    // which slot: the page that just slid into place already rendered for
    // the whole gesture, so its delegates are never recreated and the
    // landing cannot flash. Only the vacated far slot reloads — offscreen
    // and invisible.
    function pagerGridAtSlot(slot) {
        if (pagerA.slot === slot)
            return pagerA;
        if (pagerB.slot === slot)
            return pagerB;
        return pagerC;
    }

    function rotatePagerSlots(dir) {
        const current = pagerGridAtSlot(0);
        const incoming = pagerGridAtSlot(dir);
        const outgoing = pagerGridAtSlot(-dir);
        incoming.slot = 0;
        current.slot = -dir;
        outgoing.slot = dir;
        outgoing.assignedPage = Math.max(0, Math.min(fullscreenPageCount - 1,
            fullscreenPage + 2 * dir));
    }

    // Full resync for paths that move the page synchronously (open, search,
    // keyboard paging): visible recreation is fine there because those
    // transitions are instant today anyway.
    function syncPagerSlots() {
        if (!isFullscreenMode)
            return;
        const count = fullscreenPageCount;
        pagerA.assignedPage = Math.max(0, Math.min(count - 1, fullscreenPage));
        pagerB.assignedPage = Math.max(0, Math.min(count - 1, fullscreenPage + 1));
        pagerC.assignedPage = Math.max(0, Math.min(count - 1, fullscreenPage - 1));
        pagerA.slot = 0;
        pagerB.slot = 1;
        pagerC.slot = -1;
    }

    // Input that reassigns the page synchronously (keyboard paging, search
    // edits, model changes) must tear down any in-flight swipe first, or a
    // stale settle target would yank the page back afterwards.
    function cancelFullscreenPageTransition() {
        fullscreenSettleAnimation.stop()
        fullscreenPageDragOffset = 0
        fullscreenSwipeState = 0
    }

    function _clampFullscreenPage() {
        fullscreenPage = Math.max(0, Math.min(fullscreenPageCount - 1,
            fullscreenPage))
    }

    function activateSelected() {
        const item = filteredApplications[selectedIndex];
        if (!item)
            return;
        if (item.type === "folder")
            showFolder(item, null);
        else
            launchApplication(item.app);
    }

    function dragTargetIndex(delegate) {
        const centerX = delegate.x + delegate.width / 2 + delegate.lastDragX;
        const centerY = delegate.y + delegate.height / 2 + delegate.lastDragY;
        const column = Math.max(0, Math.min(appGrid.columnCount - 1, Math.floor(centerX / appGrid.cellWidth)));
        const row = Math.max(0, Math.floor(centerY / appGrid.cellHeight));
        return Math.max(0, Math.min(filteredApplications.length - 1, row * appGrid.columnCount + column));
    }

    function rootPreviewOffset(index) {
        const source = rootDragSourceIndex;
        const target = rootDragTargetIndex;
        // A possible folder merge holds its target in place. This prevents the
        // reorder preview from moving that target out from under the pointer;
        // ordinary sorting resumes immediately when the pointer leaves it.
        if (folderMergeTargetKey || source < 0 || target < 0 || source === target)
            return {
                x: 0,
                y: 0
            };
        let previewIndex = index;
        if (target > source && index > source && index <= target)
            previewIndex = index - 1;
        else if (target < source && index >= target && index < source)
            previewIndex = index + 1;
        if (previewIndex === index)
            return {
                x: 0,
                y: 0
            };
        const originalX = (index % appGrid.columnCount) * appGrid.cellWidth;
        const originalY = Math.floor(index / appGrid.columnCount) * appGrid.cellHeight;
        const previewX = (previewIndex % appGrid.columnCount) * appGrid.cellWidth;
        const previewY = Math.floor(previewIndex / appGrid.columnCount) * appGrid.cellHeight;
        return {
            x: previewX - originalX,
            y: previewY - originalY
        };
    }

    function folderPreviewOffset(index) {
        const source = folderPreviewSourceIndex;
        const target = folderPreviewTargetIndex;
        if (source < 0 || target < 0 || source === target)
            return {
                x: 0,
                y: 0
            };
        let previewIndex = index;
        if (target > source && index > source && index <= target)
            previewIndex = index - 1;
        else if (target < source && index >= target && index < source)
            previewIndex = index + 1;
        if (previewIndex === index)
            return {
                x: 0,
                y: 0
            };
        const originalX = (index % folderGrid.columnCount) * folderGrid.cellWidth;
        const originalY = Math.floor(index / folderGrid.columnCount) * folderGrid.cellHeight;
        const previewX = (previewIndex % folderGrid.columnCount) * folderGrid.cellWidth;
        const previewY = Math.floor(previewIndex / folderGrid.columnCount) * folderGrid.cellHeight;
        return {
            x: previewX - originalX,
            y: previewY - originalY
        };
    }

    function _itemKey(item) {
        return item && item.type === "folder" ? "folder:" + item.id : (item && item.type === "app" ? "app:" + item.app.id : "");
    }

    function potentialFolderDropTarget(appId, delegate) {
        const target = dragTargetIndex(delegate);
        const candidate = filteredApplications[target];
        if (!candidate || (candidate.type === "app" && candidate.app.id === appId))
            return null;
        const targetColumn = target % appGrid.columnCount;
        const targetRow = Math.floor(target / appGrid.columnCount);
        const targetX = targetColumn * appGrid.cellWidth + appGrid.cellWidth / 2;
        const targetY = targetRow * appGrid.cellHeight + appGrid.cellHeight / 2;
        const dragX = delegate.x + delegate.width / 2 + delegate.lastDragX;
        const dragY = delegate.y + delegate.height / 2 + delegate.lastDragY;
        // Sorting is the default operation. The target remains stationary
        // while this centre zone is held, so a deliberate folder merge stays
        // reachable instead of being moved away by the reorder preview.
        const insideMergeCenter = Math.abs(dragX - targetX) <= Math.min(36, appGrid.cellWidth * 0.36) && Math.abs(dragY - targetY) <= Math.min(42, appGrid.cellHeight * 0.40);
        return insideMergeCenter ? candidate : null;
    }

    function updateFolderMergeCandidate(appId, delegate) {
        const candidate = potentialFolderDropTarget(appId, delegate);
        const key = _itemKey(candidate);
        if (key === folderMergeTargetKey)
            return candidate;
        folderMergeTargetKey = key;
        folderMergeArmed = false;
        folderMergeTimer.stop();
        // Restart the visual dwell together with the logical timer. Keeping
        // this state at the launcher root ensures recycled grid delegates
        // cannot leave a stale progress indicator behind.
        folderMergeProgress = 0;
        if (key) {
            folderMergeProgress = 1;
            folderMergeTimer.restart();
        }
        return candidate;
    }

    function clearFolderMergeCandidate() {
        folderMergeTimer.stop();
        folderMergeTargetKey = "";
        folderMergeArmed = false;
        folderMergeProgress = 0;
    }

    function folderDropTarget(appId, delegate) {
        const candidate = potentialFolderDropTarget(appId, delegate);
        return folderMergeArmed && _itemKey(candidate) === folderMergeTargetKey ? candidate : null;
    }

    function commitApplicationDrag(appId, delegate) {
        // Reordering a filtered search result would make target indices
        // ambiguous in the complete persisted catalog. Exit search first.
        if (query.length > 0)
            return;
        const preservedGridContentY = appGrid.contentY;
        const folderTarget = folderDropTarget(appId, delegate);
        const changed = folderTarget ? (folderTarget.type === "folder" ? AppLauncherConfigService.addApplicationToFolder(appId, folderTarget.id, applications) : AppLauncherConfigService.createFolder(appId, folderTarget.app.id, applications)) : AppLauncherConfigService.moveApplication(appId, dragTargetIndex(delegate), applications);
        if (changed) {
            pendingGridContentY = preservedGridContentY;
            gridScrollRestore.restart();
            console.log(folderTarget ? (folderTarget.type === "folder" ? "[AppLauncher] added app=" + appId + " folder=" + folderTarget.id : "[AppLauncher] created folder source=" + appId + " target=" + folderTarget.app.id) : "[AppLauncher] reordered app=" + appId);
        }
    }

    function commitRootItemDrag(item, delegate) {
        if (item.type === "app") {
            commitApplicationDrag(item.app.id, delegate);
        } else if (!query.length) {
            const preservedGridContentY = appGrid.contentY;
            const changed = AppLauncherConfigService.moveRootItem("folder", item.id, dragTargetIndex(delegate), applications);
            if (changed) {
                pendingGridContentY = preservedGridContentY;
                gridScrollRestore.restart();
                console.log("[AppLauncher] reordered folder=" + item.id);
            }
        }
        rootDragSourceIndex = -1;
        rootDragTargetIndex = -1;
        clearFolderMergeCandidate();
    }

    function folderDragTargetIndex(delegate) {
        const centerX = delegate.x + delegate.width / 2 + delegate.lastDragX;
        const centerY = delegate.y + delegate.height / 2 + delegate.lastDragY;
        const column = Math.max(0, Math.min(folderGrid.columnCount - 1, Math.floor(centerX / folderGrid.cellWidth)));
        const row = Math.max(0, Math.floor(centerY / folderGrid.cellHeight));
        return Math.max(0, Math.min(folderGrid.count - 1, row * folderGrid.columnCount + column));
    }

    function commitFolderApplicationDrag(appId, delegate) {
        if (!openFolder) {
            folderPreviewSourceIndex = -1;
            folderPreviewTargetIndex = -1;
            return;
        }
        const changed = AppLauncherConfigService.moveApplicationWithinFolder(appId, openFolder.id, folderDragTargetIndex(delegate));
        if (!changed) {
            folderPreviewSourceIndex = -1;
            folderPreviewTargetIndex = -1;
            return;
        }
        // The projection is regenerated from persisted data immediately after
        // every mutation; retain the dialog identity by its stable folder id.
        const refreshed = rootGridItems.find(function (item) {
            return item.type === "folder" && item.id === root.openFolder.id;
        });
        openFolder = refreshed || null;
        displayedFolder = refreshed || displayedFolder;
        folderPreviewSourceIndex = -1;
        folderPreviewTargetIndex = -1;
        console.log("[AppLauncher] reordered folder app=" + appId);
    }

    function removeFolderApplication(appId) {
        if (!openFolder)
            return;
        const folderId = openFolder.id;
        if (!AppLauncherConfigService.removeApplicationFromFolder(appId, folderId))
            return;
        const refreshed = rootGridItems.find(function (item) {
            return item.type === "folder" && item.id === folderId;
        });
        openFolder = refreshed || null;
        if (!openFolder) {
            folderEditMode = false;
            closeFolder();
        } else {
            displayedFolder = refreshed;
        }
    }

    // Quickshell discards a PanelWindow's backing QQuickWindow whenever
    // visible becomes false. Retain a mapped surface while the launcher is
    // closed so the scene graph and uploaded glyph/icon textures survive.
    // Keep its output geometry stable: dynamically growing an already-mapped
    // 1x1 layer surface is not reliable on every KWin/Quickshell combination.
    // The empty input mask and hidden card below make the closed surface inert.
    visible: root.outputAvailable
    onPanelVisibleChanged: {
        if (panelVisible) {
            contentGraceTimer.stop();
            selectedIndex = 0;
            fullscreenPage = 0;
            keyboardSelectionActive = false;
            contentAlive = true;
        } else {
            if (root.applicationsDirty)
                applicationCatalogRefresh.restart();
            contentGraceTimer.restart();
            dismissApplicationMenu();
            editMode = false;
            folderEditMode = false;
            // A panel left open must not survive into the next launcher open.
            hiddenAppsOpen = false;
            openFolder = null;
            displayedFolder = null;
            folderDialogOpen = false;
        }
    }
    mask: Region {
        x: 0
        y: 0
        width: root.inputActive ? root.width : 0
        height: root.inputActive ? root.height : 0
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    // A layer-shell Overlay is above ordinary xdg dialogs. Lower this one
    // only for the native icon chooser, then restore the launcher overlay.
    aboveWindows: !externalDialogOpen
    // The closing card remains visible only as an animation; it must not
    // continue to capture keyboard input after Escape or a click on Dock.
    focusable: root.open && !externalDialogOpen
    onInputActiveChanged: {
        // Let the search field's inherited enabled and visible state settle.
        if (inputActive)
            Qt.callLater(root.focusSearch);
    }
    Timer {
        id: contentGraceTimer
        interval: root.contentGraceMs
        repeat: false
        onTriggered: {
            if (!root.open && !root.panelVisible)
                root.contentAlive = false;
        }
    }

    Timer {
        id: gridScrollRestore
        interval: 1
        repeat: false
        onTriggered: {
            if (root.pendingGridContentY < 0)
                return;
            const maxContentY = Math.max(0, appGrid.contentHeight - appGrid.height);
            appGrid.contentY = Math.max(0, Math.min(maxContentY, root.pendingGridContentY));
            root.pendingGridContentY = -1;
        }
    }

    // A physical wheel emits several events for one gesture. Keep page turns
    // intentional rather than skipping multiple Launchpad pages at once.
    Timer {
        id: fullscreenPageWheelCooldown
        interval: 180
        repeat: false
    }

    Timer {
        id: folderMergeTimer
        // A short dwell makes ordinary cross-grid sorting reliable. Users who
        // actually want a folder still receive a clear blue target cue before
        // releasing, rather than creating folders accidentally in transit.
        interval: 650
        repeat: false
        onTriggered: {
            if (root.folderMergeTargetKey) {
                root.folderMergeArmed = true;
                console.log("[AppLauncher] folder merge armed target=" + root.folderMergeTargetKey);
            }
        }
    }

    Timer {
        id: launchFeedbackTimer
        // Enough to read as a tap response, but below the threshold where the
        // launcher feels slower than directly launching an application.
        interval: 90
        repeat: false
        onTriggered: {
            root.launchFeedbackItem = null;
            AppLauncherService.hide();
        }
    }

    Timer {
        id: folderOpenTimer
        interval: 1
        repeat: false
        onTriggered: root.folderDialogOpen = true
    }

    Timer {
        id: folderRenameFocusTimer
        interval: 1
        repeat: false
        onTriggered: folderNameInput.forceActiveFocus()
    }

    Timer {
        id: appEditorNameFocusTimer
        interval: 1
        repeat: false
        onTriggered: appEditorNameInput.forceActiveFocus()
    }

    Timer {
        id: folderCloseTimer
        // Outlasts the dialog fade+scale-out so the page only tears down once
        // it has visually collapsed.
        interval: 400
        repeat: false
        onTriggered: {
            root.openFolder = null;
            root.displayedFolder = null;
        }
    }

    ContextMenu {
        id: appContextMenu
        capsuleReveal: true
        property var application: null
        baseColor: ThemeService.backgroundColor
        foregroundColor: ThemeService.foregroundColor
        onAction: function (name) {
            const app = application;
            if (!app)
                return;
            if (name === "open")
                root.launchApplication(app);
            else if (name === "send-to-desktop")
                AppActionService.sendToDesktop(app.id);
            else if (name === "edit")
                AppActionService.edit(app);
            else if (name === "pin")
                AppActionService.pin(app.id);
            else if (name === "unpin")
                AppActionService.unpin(app.id);
        }
    }

    // AppActionService carries cross-surface intent; launcher-specific state
    // remains here so the common module never owns launcher persistence/UI.
    Connections {
        target: AppActionService
        function onEditRequested(application) {
            // Edit can originate in QuickSearch. Open this module first so
            // the editor is visible and owns focus rather than editing behind
            // another shell surface.
            AppLauncherService.show();
            root.showApplicationEditor(application);
        }
        function onHideRequested(appId) {
            AppLauncherConfigService.hideApplication(appId);
        }
        function onDesktopShortcutFinished(appId, ok, created, path, errorCode) {
            if (ok && created) {
                console.log("[AppLauncher] desktop shortcut app=" + appId
                    + " path=" + path);
                return;
            }
            console.log("[AppLauncher] desktop shortcut app=" + appId
                + " result=" + (errorCode || (ok ? "already-exists" : "failed")));
            root.notifyDesktopShortcutResult(ok, created);
        }
    }

    Connections {
        target: AppLauncherConfigService
        function onCustomIconImportFinished(appId, path, success) {
            if (!root.editingApplication || root.editingApplication.id !== appId)
                return;
            root.editorIconStatus = success
                ? I18n.tr("Icon imported — click Save to apply")
                : I18n.tr("Import failed: copy a PNG image first and make sure wl-clipboard is installed");
            if (success)
                root.editorIcon = path;
        }
    }

    FileDialog {
        id: customIconFileDialog
        title: I18n.tr("Choose an app icon")
        fileMode: FileDialog.OpenFile
        nameFilters: [I18n.tr("Images and SVG (*.svg *.png *.jpg *.jpeg *.webp)"), I18n.tr("All files (*)")]
        // PanelWindow is a Quickshell proxy, not a QWindow. Its private
        // backing window is the QQuickWindow required by Qt Quick Dialogs.
        parentWindow: root._backingWindow
        modality: Qt.ApplicationModal
        onVisibleChanged: {
            root.externalDialogOpen = visible;
            console.log("[AppLauncher] icon file dialog visible=" + visible);
            if (!visible && root.editingApplication)
                appEditorNameFocusTimer.restart();
        }
        onAccepted: {
            if (!root.editingApplication)
                return;
            const importedPath = AppLauncherConfigService.importCustomIcon(root.editingApplication.id, selectedFile);
            if (importedPath)
                root.editorIconStatus = I18n.tr("Importing icon…");
        }
    }

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    // Dock is 5px above the output edge. Leave a 10px gap above its true
    // height without asking this module to reimplement Dock measurements.
    // The same margin is applied at the top to clear the top bar; this also
    // makes the launcher's vertical centre line up with the Dock's centre
    // (the Dock lives in the bar-cleared area).
    margins.top: root.isFullscreenMode ? 0 : AppLauncherService.barHeight
    margins.bottom: root.isFullscreenMode ? 0 : (root.dockAtBottom ? AppLauncherService.dockHeight + 15 : 0)
    margins.left: root.isFullscreenMode ? 0 : (root.dockAtLeft ? AppLauncherService.dockHeight + 15 : 0)
    margins.right: root.isFullscreenMode ? 0 : (root.dockAtRight ? AppLauncherService.dockHeight + 15 : 0)
    implicitWidth: launcherWidth
    implicitHeight: launcherHeight

    // The layer-shell surface spans the output so this catcher can dismiss
    // the launcher from any empty area, while the visible card remains the
    // same Dock-anchored size below. Clicks inside the revealed card are
    // ignored here and continue to its normal controls.
    MouseArea {
        id: outsideDismissArea
        anchors.fill: parent
        z: -1
        enabled: root.open && !root.externalDialogOpen
        acceptedButtons: Qt.LeftButton
        onClicked: function (mouse) {
            if (root.fullscreenSwipeSuppressClick)
                return;
            if (root.isFullscreenMode) {
                AppLauncherService.hide();
                return;
            }
            const insideCard = mouse.x >= launcherRevealClip.x && mouse.x <= launcherRevealClip.x + launcherRevealClip.width && mouse.y >= launcherRevealClip.y && mouse.y <= launcherRevealClip.y + launcherRevealClip.height;
            if (!insideCard)
                AppLauncherService.hide();
        }
    }

    Item {
        id: launcherRevealClip
        // Explicit geometry, never a runtime anchor-set switch: Qt can retain
        // a previous anchor set for a frame, which froze this clip's
        // width/height at the old output size after the Dock returned from a
        // side edge (the card then opened at 1874x1080 instead of 960x540).
        // The placement math is unit tested in test_launcher_geometry.mjs.
        readonly property var rect: LauncherGeometry.revealRect({
            isFullscreenMode: root.isFullscreenMode,
            isCenterMode: root.isCenterMode,
            dockPosition: AppLauncherService.dockPosition,
            width: root.launcherWidth,
            height: root.launcherHeight,
            parentWidth: parent ? parent.width : 0,
            parentHeight: parent ? parent.height : 0
        })
        x: rect.x
        y: rect.y
        width: rect.width
        height: rect.height
        clip: root.isFullscreenMode

        // The fullscreen presentation owns the entire output, not merely the
        // centered app grid. Create this wheel receiver only for that mode so
        // edge scrolling flips pages too, while other presentations retain no
        // extra wheel receiver at all.
        Loader {
            active: root.isFullscreenMode
            enabled: popupMotion.interactive
            anchors.fill: parent
            z: 90
            sourceComponent: Component {
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    onWheel: function(wheel) {
                        const delta = wheel.angleDelta.y + wheel.pixelDelta.y
                        if (delta === 0 || fullscreenPageWheelCooldown.running)
                            return
                        if (root.stepFullscreenPage(delta >= 0 ? -1 : 1)) {
                            fullscreenPageWheelCooldown.restart()
                            wheel.accepted = true
                        }
                    }
                }
            }
        }

        // Keyboard search is available while the entrance animation plays.
        // Keep pointer input off the moving controls until they settle.
        MouseArea {
            anchors.fill: launcherCard
            z: 1
            visible: root.inputActive && !popupMotion.interactive
            acceptedButtons: Qt.AllButtons
            hoverEnabled: true
            onWheel: wheel => wheel.accepted = true
        }

        Item {
            id: launcherCard
            objectName: "launcher-motion-frame"
            width: launcherRevealClip.width
            height: launcherRevealClip.height
            y: popupMotion.slide
                ? (1 - popupMotion.geometryProgress) * AppLauncherConfigService.motionDistance
                : 0
            visible: root.panelVisible
            enabled: root.open
            // Content layout and clipping stay independent of the backdrop.
            clip: false

            Item {
                id: background
                objectName: "launcher-stable-layout"
                width: launcherRevealClip.width
                height: launcherRevealClip.height
                property real radius: root.isFullscreenMode ? 0
                    : (AppearanceTokens.surface.pick(AppearanceTokens.shape.extraLarge, 28))

                // The shared panel owns the rounded blur mask and exact corner
                // declaration. BackgroundEffect below publishes that region;
                // KWin alone renders the blur, refraction and highlights.
                LiquidGlassPanel {
                    id: launcherSurface
                    objectName: "launcher-glass-surface"
                    blurAnchor: background
                    width: background.width
                    height: background.height
                    radius: Math.min(background.radius, width / 2, height / 2)
                    layer.enabled: fallbackEnabled && continuousCorners
                    cornerExponent: 2.35
                    // Keep a softer blur so more backdrop detail remains visible.
                    // Legacy compositors receive the panel's sigma-to-level adapter.
                    blurSigma: tonal ? -1 : Math.max(6,
                        18 * AppearanceConfigService.effectiveLauncherBlur,
                        20 * root.folderBlurProgress)
                    scrimEnabled: AppearanceTokens.surface.usesBackdrop
                    // Adaptive tint, one preset above the Dock's subtle level.
                    scrimLevel: "transparent"
                    // Fade the finish while the parent slides glass and content together.
                    materialOpacity: popupMotion.glassOpacity
                    // QML-painted themes have their own matching fade. The
                    // native effect fades separately through protocol metadata.
                    opacity: fallbackEnabled ? popupMotion.glassOpacity : 1
                    scrimOpacity: 1
                }

                Item {
                    id: launcherContent
                    objectName: "launcher-motion-content"
                    width: parent.width
                    height: parent.height
                    y: 0
                    scale: 1
                    focus: root.open && !root.externalDialogOpen
                    opacity: popupMotion.slide ? popupMotion.glassOpacity : 1
                    // Keys is an Item attachment. Keeping the handler on the
                    // common visual ancestor lets Escape bubble up from the
                    // search, folder and editor controls without attaching it
                    // to the non-Item PanelWindow proxy.
                    Keys.onPressed: function (event) {
                        if (event.key !== Qt.Key_Escape)
                            return;
                        if (root.editingApplication) {
                            root.closeApplicationEditor();
                        } else if (root.openFolder) {
                            if (root.folderRenameActive)
                                root.folderRenameActive = false;
                            else if (root.folderEditMode)
                                root.folderEditMode = false;
                            else
                                root.closeFolder();
                        } else if (root.editMode) {
                            root.editMode = false;
                        } else if (root.clearSearch()) {
                            // Escape first returns to the complete app grid. A
                            // second Escape closes the launcher.
                        } else {
                            AppLauncherService.hide();
                        }
                        event.accepted = true;
                    }

                    MouseArea {
                        id: fullscreenBgDismiss
                        anchors.fill: parent
                        z: 0
                        enabled: root.isFullscreenMode && root.open && !root.externalDialogOpen
                        acceptedButtons: Qt.LeftButton
                        onClicked: {
                            if (root.fullscreenSwipeSuppressClick)
                                return;
                            AppLauncherService.hide()
                        }
                    }

                    // Launchpad-style drag paging. The handler grabs presses
                    // passively, so tile MouseAreas keep their exclusive grab
                    // and ordinary taps still launch; only a horizontal drag
                    // past the system threshold activates paging. While it is
                    // active the release click is suppressed everywhere.
                    DragHandler {
                        id: fullscreenPageDrag
                        enabled: root.isFullscreenMode && root.open && !root.externalDialogOpen
                            && !root.openFolder && root.editingApplication === null
                            && root.fullscreenPageCount > 1
                            && root.fullscreenSwipeState <= 1
                        target: null
                        // Horizontal-only: disabling the y axis keeps vertical
                        // gestures from activating pager translation.
                        yAxis.enabled: false
                        acceptedButtons: Qt.LeftButton
                        onActiveChanged: {
                            if (active) {
                                root.fullscreenSwipeState = 1;
                                root.fullscreenSwipeVelocity = 0;
                                root.fullscreenSwipeSuppressClick = true;
                            } else if (root.fullscreenSwipeState === 1) {
                                root.settleFullscreenSwipe();
                                fullscreenSwipeClickReset.restart();
                            }
                        }
                        onTranslationChanged: {
                            if (!active || root.fullscreenSwipeState !== 1)
                                return;
                            root.fullscreenSwipeVelocity = centroid.velocity.x;
                            root.updateFullscreenSwipeTranslation(translation.x);
                        }
                    }

                    Item {
                        id: launcherContentArea
                        objectName: "launcher-root-content"
                        // Filter only the root page; folder contents are outside this subtree
                        // and retain their sharp icons and labels.
                        layer.enabled: root.displayedFolder !== null || root.hiddenAppsOpen
                            || root.editingApplication !== null || root.folderBlurProgress > 0
                        layer.effect: MultiEffect {
                            blurEnabled: true
                            blurMax: 32
                            blur: root.folderBlurProgress
                            autoPaddingEnabled: false
                        }
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        // Fullscreen content follows the output at a fixed
                        // 95% share; the centered/floating presentations keep
                        // the full card width. The inner 96px inset of the old
                        // Math.min(1280, ...) cap silently throttled the grid
                        // no matter what width the grid itself requested.
                        width: root.isFullscreenMode
                            ? Math.round(parent.width * 0.95)
                            : parent.width

                        Item {
                            id: header
                            enabled: root.editingApplication === null
                            z: 1
                            anchors {
                                top: parent.top
                                left: parent.left
                                right: parent.right
                                topMargin: root.isFullscreenMode
                                    // Launchpad content should sit near the
                                    // top of the screen rather than start at
                                    // an oversized 13% inset on tall outputs.
                                    ? Math.round(Math.max(48,
                                        Math.min(76, parent.height * 0.07))) : 14
                                leftMargin: 22
                                rightMargin: 22
                            }
                            height: 49

                            Item {
                                id: searchSlot
                                anchors.centerIn: parent
                                // Keep layout fixed while the field follows the
                                // same contracted pose and timeline as a tile.
                                width: Math.min(460, Math.max(300, parent.width * 0.46))
                                height: 35

                                LauncherIconMotion {
                                    target: searchEntrance
                                    controller: popupMotion
                                    opened: popupMotion.requestedOpen
                                    animateOnCompleted: !popupMotion.settledOpen
                                    offsetX: 0
                                    offsetY: Math.max(-24, Math.min(24,
                                        (header.y + searchSlot.y + searchSlot.height / 2
                                            - appGrid.y - appGrid.height / 2) * 0.2))
                                }

                                Item {
                                    id: searchEntrance
                                    width: parent.width
                                    height: parent.height

                                    LiquidControls.LiquidTextField {
                                        id: searchBar
                                        objectName: "launcher-search"
                                        renderType: searchEntrance.scale === 1
                                            ? TextInput.NativeRendering : TextInput.QtRendering
                                        anchors.fill: parent
                                        // Entrance motion belongs to the wrapper; focus
                                        // must not start a second scale animation.
                                        scale: 1

                                        placeholderText: I18n.tr("Search apps")
                                        // This is an input affordance, not a second
                                        // liquid surface. KWin renders the launcher
                                        // material behind it; the field keeps only its
                                        // ordinary focus and contrast treatment.
                                        glassColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.layer4, Qt.rgba(1, 1, 1, 0.10))
                                        cornerRadius: AppearanceTokens.surface.pick(AppearanceTokens.shape.medium, height)
                                        outlineColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.outlineVariant, Qt.rgba(1, 1, 1, 0.08))
                                        focusedOutlineColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.primary, Qt.rgba(1, 1, 1, 0.24))
                                        textColor: root.launcherForegroundColor
                                        mutedTextColor: Qt.rgba(root.launcherForegroundColor.r,
                                            root.launcherForegroundColor.g,
                                            root.launcherForegroundColor.b, 0.45)
                                        font.pixelSize: 12
                                        leftPadding: 32
                                        rightPadding: text.length > 0 ? 32 : 12
                                        selectionColor: Qt.rgba(1, 1, 1, 0.30)
                                        selectedTextColor: AppLauncherService.dockForegroundColor
                                        enabled: !root.editMode && !root.openFolder
                                            && !root.hiddenAppsOpen

                                        onTextEdited: {
                                            root.cancelFullscreenPageTransition();
                                            root.query = text;
                                            root.selectedIndex = 0;
                                            root.fullscreenPage = 0;
                                            root.keyboardSelectionActive = text.length > 0;
                                        }
                                        Keys.onPressed: function (event) {
                                            const columns = appGrid.columnCount;
                                            if (event.key === Qt.Key_Left) {
                                                root.moveSelection(-1);
                                            } else if (event.key === Qt.Key_Right) {
                                                root.moveSelection(1);
                                            } else if (event.key === Qt.Key_Up) {
                                                root.moveSelection(-columns);
                                            } else if (event.key === Qt.Key_Down) {
                                                root.moveSelection(columns);
                                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                root.activateSelected();
                                            } else if (event.key === Qt.Key_Escape) {
                                                if (!root.clearSearch())
                                                    AppLauncherService.hide();
                                            } else {
                                                return;
                                            }
                                            event.accepted = true;
                                        }

                                        BundledIcon {
                                            anchors {
                                                left: parent.left
                                                leftMargin: 11
                                                verticalCenter: parent.verticalCenter
                                            }
                                            name: "launcher.search"
                                            color: root.launcherForegroundColor
                                            // The icon lights up while the field is
                                            // expanded (focused or holding a query).
                                            opacity: (searchBar.activeFocus || searchBar.text.length > 0) ? 0.95 : 0.65
                                            Behavior on opacity { NumberAnimation { duration: AppearanceTokens.motion.page.duration; easing.type: AppearanceTokens.motion.enterCurve } }
                                            size: 17
                                        }

                                        BundledIcon {
                                            anchors {
                                                right: parent.right
                                                rightMargin: 10
                                                verticalCenter: parent.verticalCenter
                                            }
                                            // Liquid orb pop-in/out, after the reference's
                                            // spring cubic-bezier(0.34, 1.56, 0.64, 1):
                                            // scale 0.5 -> 1 with overshoot, rotate -90 -> 0.
                                            visible: opacity > 0.01
                                            opacity: searchBar.text.length > 0
                                                ? (searchClearMouse.containsMouse ? 0.95 : 0.58) : 0.0
                                            scale: searchBar.text.length > 0 ? 1.0 : 0.5
                                            rotation: searchBar.text.length > 0 ? 0 : -90
                                            Behavior on opacity { NumberAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }
                                            Behavior on scale {
                                                NumberAnimation {
                                                    // motion-exception: Search-clear scale and rotation share the original overshooting Bezier choreography.
                                                    duration: 450
                                                    easing.type: Easing.Bezier
                                                    easing.bezierCurve: [0.34, 1.56, 0.64, 1, 1, 1]
                                                }
                                            }
                                            Behavior on rotation {
                                                NumberAnimation {
                                                    duration: 450
                                                    easing.type: Easing.Bezier
                                                    easing.bezierCurve: [0.34, 1.56, 0.64, 1, 1, 1]
                                                }
                                            }
                                            name: "launcher.clearSearch"
                                            color: root.launcherForegroundColor
                                            size: 17
                                            MouseArea {
                                                id: searchClearMouse
                                                anchors.fill: parent
                                                anchors.margins: -4
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.clearSearch()
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                id: hiddenAppsButton
                                // The header's left side is free in every
                                // presentation; edit mode is not available in
                                // fullscreen, so the restore entry lives here.
                                width: 30
                                height: 26
                                radius: height / 2
                                anchors {
                                    left: parent.left
                                    verticalCenter: parent.verticalCenter
                                }
                                // Nothing to restore means no button at all.
                                visible: opacity > 0.01
                                opacity: root.hiddenApplications.length > 0 ? 1.0 : 0.0
                                scale: root.hiddenApplications.length > 0 ? 1.0 : 0.82
                                color: hiddenAppsButtonMouse.containsMouse
                                    ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.10)
                                Behavior on opacity {
                                    NumberAnimation {
                                        duration: AppearanceTokens.motion.base.duration
                                        easing.type: AppearanceTokens.motion.enterCurve
                                    }
                                }
                                Behavior on scale {
                                    NumberAnimation {
                                        duration: AppearanceTokens.motion.base.duration
                                        easing.type: AppearanceTokens.motion.enterCurve
                                    }
                                }
                                Behavior on color {
                                    ColorAnimation {
                                        duration: AppearanceTokens.motion.fast.duration
                                        easing.type: AppearanceTokens.motion.enterCurve
                                    }
                                }

                                BundledIcon {
                                    anchors.centerIn: parent
                                    name: "launcher.hiddenApps"
                                    color: root.launcherForegroundColor
                                    size: 16
                                }
                                MouseArea {
                                    id: hiddenAppsButtonMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.hiddenAppsOpen = true
                                }
                            }

                            Rectangle {
                                id: rootEditDoneButton
                                width: 48
                                height: 26
                                radius: height / 2
                                anchors {
                                    right: parent.right
                                    verticalCenter: parent.verticalCenter
                                }
                                visible: opacity > 0.01
                                opacity: root.editMode ? 1.0 : 0.0
                                scale: root.editMode ? 1.0 : 0.82
                                Behavior on opacity {
                                    NumberAnimation {
                                        duration: AppearanceTokens.motion.base.duration
                                        easing.type: AppearanceTokens.motion.enterCurve
                                    }
                                }
                                Behavior on scale {
                                    NumberAnimation {
                                        duration: AppearanceTokens.motion.base.duration
                                        easing.type: AppearanceTokens.motion.enterCurve
                                    }
                                }
                                color: Qt.rgba(0.027, 0.753, 0.376, 1.0)

                                ShellText {
                                    anchors.centerIn: parent
                                    text: I18n.tr("Done")
                                    color: "white"
                                    font {
                                        pixelSize: 13
                                        weight: Font.Bold
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: root.editMode
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.editMode = false
                                }
                            }
                        }

                        GridView {
                            id: appGrid
                            enabled: root.editingApplication === null
                            // Never switch between mutually exclusive anchor
                            // sets at runtime. Qt can retain both for one frame
                            // and reports an anchor conflict, leaving the grid's
                            // input region unreliable after returning from
                            // fullscreen. Explicit geometry is stable in every
                            // presentation.
                            // Fullscreen grid width follows the output: a
                            // fixed 95% share keeps side breathing room
                            // proportional across resolutions instead of a
                            // hard 1280px cap that strands huge margins on
                            // wide outputs.
                            width: root.isFullscreenMode
                                ? Math.round(parent.width * 0.95)
                                : parent.width - 36
                            // Fullscreen's search header occupies real space
                            // above the Launchpad grid. Derive rows from the
                            // remaining area instead of forcing four rows into
                            // a short output, which pushed the first row into
                            // the input field at larger icon sizes.
                            readonly property real fullscreenTopClearance:
                                header.y + header.height + 12
                            // The Bar and Dock float above the fullscreen
                            // launcher, so the grid must clear them exactly:
                            // the Bar's reserved height (0 when fused with the
                            // Dock), the Dock's glass height, plus the same
                            // 15px standoff the card presentations use.
                            readonly property real fullscreenBottomClearance:
                                Math.max(Math.round(parent.height * 0.06),
                                    AppLauncherService.barHeight
                                    + (root.dockAtBottom
                                        ? AppLauncherService.dockHeight + 15 : 0))
                            readonly property real fullscreenAvailableHeight:
                                Math.max(0, parent.height - fullscreenTopClearance
                                    - fullscreenBottomClearance)
                            readonly property int fullscreenRowCount: root.isFullscreenMode
                                ? Math.max(1, Math.min(5,
                                    Math.floor(fullscreenAvailableHeight / cellHeight))) : 0
                            // Card presentations start the scrolling viewport
                            // below the search header, so a scrolled row can
                            // never paint over or behind the field.
                            readonly property real cardGridTop:
                                header.y + header.height + 8
                            height: root.isFullscreenMode
                                ? fullscreenRowCount * cellHeight
                                : parent.height - cardGridTop - 18
                            x: Math.round((parent.width - width) / 2)
                            y: root.isFullscreenMode
                                // Keep Launchpad content visually connected to
                                // its search header. A small capped breathing
                                // gap is more balanced here than centering a
                                // short grid in all remaining vertical space.
                                ? fullscreenTopClearance + Math.round(Math.min(24,
                                    Math.max(0, fullscreenAvailableHeight - height) * 0.20))
                                : cardGridTop
                            clip: true
                            interactive: !root.isFullscreenMode
                            boundsBehavior: Flickable.StopAtBounds
                            // The viewport already begins below the header;
                            // no extra top inset is needed for card modes.
                            topMargin: 0
                            // The visible card and grid cell share one source
                            // of truth. Density supplies the desired gap; cell
                            // width is then evenly divided across the usable
                            // width, so changing icon size never leaves a
                            // stranded right-side strip.
                            readonly property real tileWidth: root.gridIconSize + 30
                            readonly property real tileHeight: Math.max(88,
                                Math.round(root.gridIconSize + root.configFontSize * 2 + 24))
                            readonly property real targetCellWidth: tileWidth + root.gridGap
                            readonly property int columnCount: root.isFullscreenMode
                                ? Math.max(6, Math.min(10, Math.floor(width / targetCellWidth)))
                                : Math.max(4, Math.floor((width + root.gridGap)
                                    / Math.max(68, targetCellWidth)))
                            readonly property int fullscreenPageSize: root.isFullscreenMode
                                ? Math.max(1, columnCount * fullscreenRowCount) : 1
                            cellWidth: width > 0 ? width / columnCount : targetCellWidth
                            cellHeight: root.isFullscreenMode
                                ? Math.max(122, tileHeight + root.gridGap)
                                : tileHeight + root.gridGap
                            model: root.contentAlive && !root.isFullscreenMode
                                ? root.filteredApplications : []
                            // Card presentations only. In fullscreen the
                            // persistent slot pager takes over entirely, so
                            // this grid neither renders nor recreates
                            // delegates during page turns.
                            visible: !root.isFullscreenMode
                            // Delegate selection highlight resolves against the
                            // page the delegate lives on (this grid or a ghost).
                            property int pageBaseIndex: root.fullscreenPageOffset
                            // Fullscreen drag paging slides the whole page —
                            // this grid and both ghost neighbors share one
                            // horizontal offset so they travel in lockstep.
                            transform: Translate {
                                x: root.fullscreenPageTrackOffset
                            }

                        delegate: Item {
                            id: appDelegate
                            required property var modelData
                            required property int index
                            property bool dragging: reorderDrag.active && dragReorderStarted
                            property bool heldForEdit: false
                            property bool dragReorderStarted: false
                            property real lastDragX: 0
                            property real lastDragY: 0
                            // Commit only after this visual drop has reached the
                            // previewed slot. Updating GridView's model first would
                            // recreate delegates and flash the source through its old
                            // cell for one frame.
                            property bool dropping: false
                            property real dropOffsetX: 0
                            property real dropOffsetY: 0
                            readonly property bool launching: root.launchFeedbackItem === appDelegate
                            readonly property real dropTargetOffsetX: (root.rootDragTargetIndex % appGrid.columnCount) * appGrid.cellWidth + appGrid.cellWidth / 2 - (appDelegate.x + appDelegate.width / 2)
                            readonly property real dropTargetOffsetY: Math.floor(root.rootDragTargetIndex / appGrid.columnCount) * appGrid.cellHeight + appGrid.cellHeight / 2 - (appDelegate.y + appDelegate.height / 2)
                            width: appGrid.cellWidth
                            height: appGrid.cellHeight
                            readonly property bool manipulating: dragging || dropping
                            z: manipulating ? 10 : 0
                            scale: manipulating ? 1.10 : (launching ? 0.93 : 1.0)
                            opacity: manipulating ? 0.90 : (launching ? 0.82 : 1.0)

                            transform: Translate {
                                x: appDelegate.dragging ? reorderDrag.translation.x : (appDelegate.dropping ? appDelegate.dropOffsetX : root.rootPreviewOffset(index).x)
                                y: appDelegate.dragging ? reorderDrag.translation.y : (appDelegate.dropping ? appDelegate.dropOffsetY : root.rootPreviewOffset(index).y)
                                Behavior on x {
                                    enabled: !appDelegate.dragging
                                    NumberAnimation {
                                        // motion-exception: Drag displacement and held-icon scale retain their original response.
                                        duration: 160
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                Behavior on y {
                                    enabled: !appDelegate.dragging
                                    NumberAnimation {
                                        duration: 160
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }
                            Behavior on scale {
                                NumberAnimation {
                                    duration: 120
                                    easing.type: Easing.OutCubic
                                }
                            }
                            Behavior on opacity {
                                enabled: !appDelegate.dragging
                                NumberAnimation {
                                    duration: AppearanceTokens.motion.fast.duration
                                    easing.type: AppearanceTokens.motion.enterCurve
                                }
                            }

                            LauncherIconMotion {
                                target: appEntrance
                                controller: popupMotion
                                opened: popupMotion.requestedOpen
                                animateOnCompleted: !popupMotion.settledOpen
                                offsetX: Math.max(-32, Math.min(32,
                                    (appDelegate.x + appDelegate.width / 2
                                        - appDelegate.GridView.view.width / 2) * 0.2))
                                offsetY: Math.max(-24, Math.min(24,
                                    (appDelegate.y + appDelegate.height / 2
                                        - appDelegate.GridView.view.contentY
                                        - appDelegate.GridView.view.height / 2) * 0.2))
                            }
                            Item {
                                id: appEntrance
                                width: parent.width
                                height: parent.height
                                Rectangle {
                                    id: appCard
                                    anchors.centerIn: parent
                                    width: Math.round(root.gridIconSize + 30)
                                    height: Math.round(root.gridIconSize
                                        + root.configFontSize * 2 + 20)
                                    radius: Math.max(10, Math.round(root.gridIconSize * 0.25))
                                    readonly property bool mergeTarget:
                                        root.folderMergeTargetKey === root._itemKey(modelData)
                                    readonly property bool keyboardSelected:
                                        root.keyboardSelectionActive
                                        && (index + appDelegate.GridView.view.pageBaseIndex) === root.selectedIndex
                                    // Drop/merge feedback keeps its blue semantic state;
                                    // the glass plate replaces only normal hover/selection.
                                    color: mergeTarget
                                        ? Qt.rgba(0.36, 0.68, 1, root.folderMergeArmed ? 0.30 : 0.14)
                                        : root.glassSelectionEnabled ? "transparent"
                                        : keyboardSelected ? Qt.rgba(1, 1, 1, 0.18)
                                        : appMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"
                                    SelectionHighlight {
                                        objectName: "launcher-app-selection-highlight"
                                        anchors.fill: parent
                                        cornerRadius: appCard.radius
                                        enabled: root.glassSelectionEnabled && appMouse.enabled
                                            && !root.editMode && !appDelegate.manipulating && !appCard.mergeTarget
                                        hovered: appMouse.containsMouse
                                        selected: appCard.keyboardSelected
                                        pressed: appMouse.pressed
                                        dark: AppearanceTokens.isDarkTheme
                                    }
                                    border.width: root.folderMergeTargetKey === root._itemKey(modelData) ? 1 : 0
                                    border.color: Qt.rgba(0.36, 0.68, 1, root.folderMergeTargetKey === root._itemKey(modelData) ? 0.20 + root.folderMergeProgress * 0.42 : 0)
                                    rotation: 0
                                    SequentialAnimation {
                                        id: editWiggle
                                        running: root.open && appDelegate.visible && root.editMode
                                            && !root.displayedFolder && root.editingApplication === null
                                            && !appDelegate.manipulating
                                        loops: Animation.Infinite
                                        NumberAnimation {
                                            target: appCard
                                            property: "rotation"
                                            from: -2.2
                                            to: 2.2
                                            // motion-exception: Edit-mode wiggle keeps its periodic cadence.
                                            duration: 110
                                            easing.type: Easing.InOutSine
                                        }
                                        NumberAnimation {
                                            target: appCard
                                            property: "rotation"
                                            from: 2.2
                                            to: -2.2
                                            duration: 110
                                            easing.type: Easing.InOutSine
                                        }
                                        onRunningChanged: {
                                            if (!running)
                                                appCard.rotation = 0;
                                        }
                                    }

                                    // Holding a dragged app over this card fills the
                                    // line during the folderMergeTimer dwell. The line is
                                    // deliberately light: it explains the gesture while
                                    // leaving the app artwork and glass treatment intact.
                                    Rectangle {
                                        visible: root.folderMergeTargetKey === root._itemKey(modelData)
                                        anchors {
                                            left: parent.left
                                            bottom: parent.bottom
                                            leftMargin: 13
                                            bottomMargin: 5
                                        }
                                        width: Math.max(0, (parent.width - 26) * root.folderMergeProgress)
                                        height: 2
                                        radius: height / 2
                                        color: Qt.rgba(0.48, 0.76, 1, 0.95)
                                    }

                                    AppIcon {
                                        visible: modelData.type === "app"
                                        width: root.gridIconSize
                                        height: root.gridIconSize
                                        anchors {
                                            top: parent.top
                                            horizontalCenter: parent.horizontalCenter
                                            topMargin: 8
                                        }
                                        source: modelData.type === "app" ? modelData.app.icon : ""
                                        opacityMultiplier: IconAppearanceService.mode === "color" ? 1.0 : IconAppearanceService.opacity
                                        saturation: IconAppearanceService.saturation
                                        tintEnabled: IconAppearanceService.tintEnabled
                                        tintColor: IconAppearanceService.tintColor
                                    }

                                    // Folder artwork is a compact 3×3 preview of its first
                                    // nine apps. It intentionally stays within the same
                                    // icon footprint as ordinary root applications. KWin owns
                                    // the transparent glass beneath this preview.
                                    Rectangle {
                                        visible: modelData.type === "folder"
                                        width: root.gridIconSize
                                        height: root.gridIconSize
                                        anchors {
                                            top: parent.top
                                            horizontalCenter: parent.horizontalCenter
                                            topMargin: 8
                                        }
                                        radius: Math.max(8, Math.round(root.configIconSize * 0.23))
                                        color: "transparent"
                                        border.width: 1
                                        border.color: root.isDark
                                            ? Qt.rgba(1, 1, 1, 0.14)
                                            : Qt.rgba(0, 0, 0, 0.12)

                                        Grid {
                                            anchors {
                                                top: parent.top
                                            topMargin: Math.max(3, Math.round(root.gridIconSize * 0.115))
                                                horizontalCenter: parent.horizontalCenter
                                            }
                                            columns: 3
                                            spacing: Math.max(1, Math.round(root.gridIconSize * 0.04))
                                            Repeater {
                                                model: modelData.type === "folder" ? modelData.apps.slice(0, 9) : []
                                                delegate: AppIcon {
                                                    required property var modelData
                                                    width: Math.max(8, Math.round(root.gridIconSize * 0.23))
                                                    height: width
                                                    source: modelData.icon
                                                    opacityMultiplier: IconAppearanceService.mode === "color" ? 1.0 : IconAppearanceService.opacity
                                                    saturation: IconAppearanceService.saturation
                                                    tintEnabled: IconAppearanceService.tintEnabled
                                                    tintColor: IconAppearanceService.tintColor
                                                }
                                            }
                                        }
                                    }

                                    // A restrained outline keeps labels readable over the
                                    // translucent launcher material and changing wallpaper.
                                    GlassText {
                                        id: appName
                                        anchors {
                                            top: parent.top
                                            topMargin: root.gridIconSize + 13
                                            horizontalCenter: parent.horizontalCenter
                                        }
                                        width: Math.min(Math.round(root.gridIconSize + Math.max(24, root.configFontSize * 3)), implicitWidth)
                                        text: modelData.type === "folder" ? modelData.name : modelData.app.name
                                        color: root.launcherForegroundColor
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideRight
                                        wrapMode: Text.NoWrap
                                        font {
                                            pixelSize: root.isFullscreenMode
                                                ? Math.max(11, root.configFontSize + 1)
                                                : root.configFontSize
                                            weight: root.resolvedFontWeight
                                            letterSpacing: 0.3
                                        }
                                    }

                                    MouseArea {
                                        id: appMouse
                                        anchors.fill: parent
                                        enabled: root.editingApplication === null
                                        hoverEnabled: true
                                        preventStealing: !root.editMode
                                        cursorShape: Qt.PointingHandCursor
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        onPressed: appDelegate.heldForEdit = false
                                        onPressAndHold: {
                                            // Long press is spatial editing: it enables
                                            // drag sorting and app-to-app folder creation.
                                            // App settings remain a deliberate right-click
                                            // menu action so the two gestures never clash.
                                            // Launchpad pages deliberately remain stable;
                                            // rearranging across page boundaries belongs in
                                            // the bottom/center organizer views.
                                            if (root.isFullscreenMode)
                                                return;
                                            appDelegate.heldForEdit = true;
                                            root.editMode = true;
                                        }
                                        onClicked: function (mouse) {
                                            if (root.fullscreenSwipeSuppressClick)
                                                return;
                                            if (appDelegate.heldForEdit)
                                                return;
                                            // Edit mode is spatial manipulation. Root apps
                                            // neither launch nor open a context menu while
                                            // it is active; folders still open so their
                                            // contained apps can be sorted/removed.
                                            if (root.editMode) {
                                                if (mouse.button === Qt.LeftButton && modelData.type === "folder")
                                                    root.showFolder(modelData, appDelegate);
                                                return;
                                            }
                                            if (mouse.button === Qt.RightButton && modelData.type === "app") {
                                                root.showApplicationMenu(modelData.app, appDelegate);
                                            } else {
                                                if (modelData.type === "folder")
                                                    root.showFolder(modelData, appDelegate);
                                                else if (!root.editMode)
                                                    root.launchApplication(modelData.app, appDelegate);
                                            }
                                        }
                                    }
                                }
                            }

                            // GridView owns delegate geometry. The handler moves only
                            // the visual transform, then commits a durable order on
                            // release; it never fights GridView's layout bindings.
                            DragHandler {
                                id: reorderDrag
                                // Arm only after the long press has entered edit mode.
                                // If this handler captures the initial press early,
                                // `active` arrives before editMode becomes true and
                                // the live slot-preview state is never initialized.
                                enabled: root.editMode && !root.isFullscreenMode
                                    && root.editingApplication === null && !appDelegate.dropping
                                target: null
                                acceptedButtons: Qt.LeftButton
                                onActiveChanged: {
                                    if (active) {
                                        appDelegate.dragReorderStarted = true;
                                        appDelegate.dropping = false;
                                        appDelegate.lastDragX = 0;
                                        appDelegate.lastDragY = 0;
                                        root.rootDragSourceIndex = index;
                                        root.rootDragTargetIndex = index;
                                        root.clearFolderMergeCandidate();
                                    } else if (appDelegate.dragReorderStarted) {
                                        appDelegate.dropOffsetX = appDelegate.lastDragX;
                                        appDelegate.dropOffsetY = appDelegate.lastDragY;
                                        appDelegate.dropping = true;
                                        rootDropAnimation.restart();
                                    }
                                }
                                onTranslationChanged: {
                                    if (active && appDelegate.dragReorderStarted) {
                                        appDelegate.lastDragX = translation.x;
                                        appDelegate.lastDragY = translation.y;
                                        root.rootDragTargetIndex = root.dragTargetIndex(appDelegate);
                                        if (modelData.type === "app") {
                                            root.updateFolderMergeCandidate(modelData.app.id, appDelegate);
                                            // `rootPreviewOffset` uses this candidate
                                            // to hold the target still until merge is
                                            // armed or the pointer leaves it.
                                        } else {
                                            root.clearFolderMergeCandidate();
                                        }
                                    }
                                }
                            }

                            ParallelAnimation {
                                id: rootDropAnimation
                                NumberAnimation {
                                    target: appDelegate
                                    property: "dropOffsetX"
                                    to: appDelegate.dropTargetOffsetX
                                    // motion-exception: Drop offsets settle before committing the new slot.
                                    duration: 180
                                    easing.type: Easing.OutCubic
                                }
                                NumberAnimation {
                                    target: appDelegate
                                    property: "dropOffsetY"
                                    to: appDelegate.dropTargetOffsetY
                                    duration: 180
                                    easing.type: Easing.OutCubic
                                }
                                onFinished: {
                                    // At this point the old visual preview exactly
                                    // matches the new persisted GridView order.
                                    root.commitRootItemDrag(modelData, appDelegate);
                                    appDelegate.dropping = false;
                                    appDelegate.dragReorderStarted = false;
                                    appDelegate.heldForEdit = false;
                                }
                            }
                        }
                    }

                    // Fullscreen pager: three persistent page grids that own
                    // one page each (previous / current / next). Committing a
                    // page turn only re-labels slots, so the page that just
                    // slid into place keeps its already-rendered delegates
                    // and the landing cannot flash; only the vacated far
                    // slot reloads, offscreen and invisible. All three share
                    // the app grid's delegate and mirror its geometry.
                    GridView {
                        id: pagerA
                        property int slot: 0
                        property int assignedPage: 0
                        readonly property int clampedPage: Math.max(0,
                            Math.min(root.fullscreenPageCount - 1, assignedPage))
                        visible: root.panelVisible && root.isFullscreenMode
                            && (slot === 0
                                || (slot > 0 && root.fullscreenSwipeDirection === 1
                                    && root.fullscreenPage < root.fullscreenPageCount - 1)
                                || (slot < 0 && root.fullscreenSwipeDirection === -1
                                    && root.fullscreenPage > 0))
                        enabled: slot === 0
                        interactive: false
                        clip: true
                        x: appGrid.x + slot * root.fullscreenPageSlideWidth
                        y: appGrid.y
                        width: appGrid.width
                        height: appGrid.height
                        cellWidth: appGrid.cellWidth
                        cellHeight: appGrid.cellHeight
                        property int pageBaseIndex: clampedPage * appGrid.fullscreenPageSize
                        model: root.contentAlive && root.isFullscreenMode
                            ? root.fullscreenPageSlice(clampedPage) : []
                        delegate: appGrid.delegate
                        transform: Translate {
                            x: root.fullscreenPageTrackOffset
                        }
                    }

                    GridView {
                        id: pagerB
                        property int slot: 1
                        property int assignedPage: 0
                        readonly property int clampedPage: Math.max(0,
                            Math.min(root.fullscreenPageCount - 1, assignedPage))
                        visible: root.panelVisible && root.isFullscreenMode
                            && (slot === 0
                                || (slot > 0 && root.fullscreenSwipeDirection === 1
                                    && root.fullscreenPage < root.fullscreenPageCount - 1)
                                || (slot < 0 && root.fullscreenSwipeDirection === -1
                                    && root.fullscreenPage > 0))
                        enabled: slot === 0
                        interactive: false
                        clip: true
                        x: appGrid.x + slot * root.fullscreenPageSlideWidth
                        y: appGrid.y
                        width: appGrid.width
                        height: appGrid.height
                        cellWidth: appGrid.cellWidth
                        cellHeight: appGrid.cellHeight
                        property int pageBaseIndex: clampedPage * appGrid.fullscreenPageSize
                        model: root.contentAlive && root.isFullscreenMode
                            ? root.fullscreenPageSlice(clampedPage) : []
                        delegate: appGrid.delegate
                        transform: Translate {
                            x: root.fullscreenPageTrackOffset
                        }
                    }

                    GridView {
                        id: pagerC
                        property int slot: -1
                        property int assignedPage: 0
                        readonly property int clampedPage: Math.max(0,
                            Math.min(root.fullscreenPageCount - 1, assignedPage))
                        visible: root.panelVisible && root.isFullscreenMode
                            && (slot === 0
                                || (slot > 0 && root.fullscreenSwipeDirection === 1
                                    && root.fullscreenPage < root.fullscreenPageCount - 1)
                                || (slot < 0 && root.fullscreenSwipeDirection === -1
                                    && root.fullscreenPage > 0))
                        enabled: slot === 0
                        interactive: false
                        clip: true
                        x: appGrid.x + slot * root.fullscreenPageSlideWidth
                        y: appGrid.y
                        width: appGrid.width
                        height: appGrid.height
                        cellWidth: appGrid.cellWidth
                        cellHeight: appGrid.cellHeight
                        property int pageBaseIndex: clampedPage * appGrid.fullscreenPageSize
                        model: root.contentAlive && root.isFullscreenMode
                            ? root.fullscreenPageSlice(clampedPage) : []
                        delegate: appGrid.delegate
                        transform: Translate {
                            x: root.fullscreenPageTrackOffset
                        }
                    }

                    GlassText {
                        anchors.centerIn: parent
                        visible: !root.openFolder && root.filteredApplications.length === 0
                        text: root.applications.length === 0
                            ? I18n.tr("Loading applications…") : I18n.tr("No matching apps")
                        color: root.launcherForegroundColor
                        opacity: 0.55
                        font.pixelSize: 14
                    }

                    // Launchpad-style page dots replace the long scrolling
                    // application sheet in fullscreen mode. They are kept
                    // outside the GridView, so changing pages never affects
                    // persisted application order or folder data. The dots
                    // sit in a horizontal translucent capsule whose radius is
                    // a true half-circle of its thickness.
                    Rectangle {
                        id: fullscreenPageDots
                        anchors {
                            horizontalCenter: parent.horizontalCenter
                            bottom: parent.bottom
                            // Sit just above the Bar/Dock strip the grid also
                            // clears: at least the 6% aesthetic margin, but
                            // pushed up under the floating Dock when present.
                            bottomMargin: Math.max(
                                Math.max(26, Math.round(parent.height * 0.055)),
                                appGrid.fullscreenBottomClearance - 8)
                        }
                        visible: root.isFullscreenMode && !root.openFolder
                            && root.fullscreenPageCount > 1

                        readonly property int dotSize: 6
                        readonly property int activeDotSize: 8
                        readonly property int dotSpacing: 7
                        readonly property int pad: 9
                        // Height fits the fat active dot; width grows with the
                        // page count. radius = thickness / 2 gives the
                        // half-circle endcaps.
                        height: pad * 2 + activeDotSize
                        width: pad * 2 + fullscreenPageCount * dotSize
                            + (fullscreenPageCount - 1) * dotSpacing
                        radius: height / 2
                        color: Qt.rgba(0.05, 0.06, 0.09, 0.34)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.12)
                        Behavior on width { NumberAnimation { duration: AppearanceTokens.motion.fast.duration; easing.type: AppearanceTokens.motion.enterCurve } }

                        Row {
                            anchors.centerIn: parent
                            spacing: fullscreenPageDots.dotSpacing
                            Repeater {
                                model: root.fullscreenPageCount
                                delegate: Rectangle {
                                    required property int index
                                    // The active state interpolates from the
                                    // float page position, so the dots track a
                                    // drag or settle animation continuously
                                    // instead of snapping when a page commits.
                                    readonly property real dotDistance: Math.abs(index - root.fullscreenPageProgress)
                                    readonly property real dotActiveShare: Math.max(0, Math.min(1, 1 - dotDistance))
                                    // Active dot swells to 8px while idle dots
                                    // stay 6px; verticalCenter alignment keeps
                                    // every dot on one shared midline instead
                                    // of the Row's default top edge, which made
                                    // the fat dot sag below the others.
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: fullscreenPageDots.dotSize
                                        + dotActiveShare * (fullscreenPageDots.activeDotSize - fullscreenPageDots.dotSize)
                                    height: width
                                    radius: width / 2
                                    color: Qt.rgba(ThemeService.foregroundColor.r,
                                        ThemeService.foregroundColor.g,
                                        ThemeService.foregroundColor.b,
                                        0.38 + 0.50 * dotActiveShare)
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -5
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.gotoFullscreenPage(index)
                                    }
                                }
                            }
                        }
                    }
                }

                    // Folder contents live in a centered modal rather than replacing
                    // the root grid. This preserves spatial context and keeps its
                    // membership/order mutations isolated from root ordering.
                    Item {
                        id: folderPage
                        objectName: "launcher-folder-page"
                        anchors.fill: parent
                        z: 100
                        visible: root.displayedFolder !== null
                        enabled: root.folderDialogOpen && root.editingApplication === null
                        layer.enabled: root.displayedFolder !== null && root.editingApplication !== null
                        layer.effect: MultiEffect {
                            blurEnabled: true
                            blurMax: 32
                            blur: 1.0
                            autoPaddingEnabled: false
                        }

                        MouseArea {
                            anchors.fill: parent
                            // Dismiss without painting a dark overlay over the blur.
                            onClicked: root.closeFolder()
                        }

                        Rectangle {
                            id: folderDialog
                            // The dialog is a true square whose side follows 80% of
                            // launcher height (or capped in fullscreen).
                            width: root.isFullscreenMode
                                ? Math.min(560, root.launcherHeight * 0.72)
                                : root.launcherHeight * 0.80
                            height: width
                            anchors.centerIn: parent
                            opacity: root.folderDialogOpen ? 1 : 0
                            scale: root.folderDialogOpen ? 1 : 0.85
                            radius: 22
                            // KWin supplies the glass; QML only defines dialog geometry
                            // and a minimal edge for pointer and text affordance.
                            color: "transparent"
                            border.width: 1
                            border.color: root.isDark
                                ? Qt.rgba(1, 1, 1, 0.16)
                                : Qt.rgba(0, 0, 0, 0.14)

                            Behavior on opacity {
                                NumberAnimation {
                                    duration: AppearanceTokens.motion.base.duration
                                    easing.type: AppearanceTokens.motion.enterCurve
                                }
                            }
                            // Liquid inflation: shrink then expand with a soft
                            // overshoot bounce, like the folder is swelling open.
                            Behavior on scale {
                                NumberAnimation {
                                    // motion-exception: Folder inflation retains its OutBack overshoot response.
                                    duration: 220
                                    easing.type: Easing.OutBack
                                    easing.overshoot: 1.6
                                }
                            }

                            Item {
                                id: folderHeader
                                anchors {
                                    top: parent.top
                                    left: parent.left
                                    right: parent.right
                                    margins: 20
                                }
                                height: 28

                                BundledIcon {
                                    anchors {
                                        left: parent.left
                                        verticalCenter: parent.verticalCenter
                                    }
                                    name: "launcher.back"
                                    color: AppLauncherService.dockForegroundColor
                                    size: 28
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -8
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.closeFolder()
                                    }
                                }

                                ShellText {
                                    id: folderTitle
                                    anchors.centerIn: parent
                                    visible: !root.folderRenameActive
                                    text: root.displayedFolder ? root.displayedFolder.name : I18n.tr("Folder")
                                    color: AppLauncherService.dockForegroundColor
                                    style: Text.Outline
                                    styleColor: Qt.rgba(0, 0, 0, 0.38)
                                    font {
                                        pixelSize: 16
                                        weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -8
                                        // The title is deliberately visually quiet.
                                        // Double-click is the only edit affordance.
                                        onDoubleClicked: root.beginFolderRename()
                                    }
                                }

                                TextInput {
                                    id: folderNameInput
                                    renderType: folderDialog.scale === 1
                                        ? TextInput.NativeRendering : TextInput.QtRendering
                                    anchors.centerIn: parent
                                    visible: root.folderRenameActive
                                    width: Math.min(180, parent.width - 100)
                                    horizontalAlignment: Text.AlignHCenter
                                    color: AppLauncherService.dockForegroundColor
                                    selectionColor: Qt.rgba(1, 1, 1, 0.30)
                                    selectedTextColor: AppLauncherService.dockForegroundColor
                                    text: root.folderRenameText
                                    font {
                                        pixelSize: 16
                                        weight: Font.DemiBold
                                    }
                                    onTextEdited: root.folderRenameText = text
                                    Keys.onPressed: function (event) {
                                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                            root.commitFolderRename();
                                            event.accepted = true;
                                        } else if (event.key === Qt.Key_Escape) {
                                            root.folderRenameActive = false;
                                            event.accepted = true;
                                        }
                                    }
                                }

                                // Only the active rename field receives an underline;
                                // the resting folder title remains visually minimal.
                                Rectangle {
                                    visible: root.folderRenameActive
                                    width: folderNameInput.width
                                    height: 1
                                    anchors {
                                        horizontalCenter: folderNameInput.horizontalCenter
                                        top: folderNameInput.bottom
                                        topMargin: 3
                                    }
                                    color: Qt.rgba(ThemeService.foregroundColor.r,
                                        ThemeService.foregroundColor.g,
                                        ThemeService.foregroundColor.b, 0.68)
                                }

                                ShellText {
                                    anchors {
                                        right: parent.right
                                        verticalCenter: parent.verticalCenter
                                    }
                                    visible: opacity > 0.01
                                    opacity: root.folderEditMode ? 1.0 : 0.0
                                    scale: root.folderEditMode ? 1.0 : 0.82
                                    Behavior on opacity {
                                        NumberAnimation {
                                            duration: AppearanceTokens.motion.base.duration
                                            easing.type: AppearanceTokens.motion.enterCurve
                                        }
                                    }
                                    Behavior on scale {
                                        NumberAnimation {
                                            duration: AppearanceTokens.motion.base.duration
                                            easing.type: AppearanceTokens.motion.enterCurve
                                        }
                                    }
                                    text: I18n.tr("Done")
                                    color: AppLauncherService.dockForegroundColor
                                    style: Text.Outline
                                    styleColor: Qt.rgba(0, 0, 0, 0.38)
                                    font {
                                        pixelSize: 13
                                        weight: Font.Bold
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -8
                                        enabled: root.folderEditMode
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.commitFolderRename();
                                            root.folderEditMode = false;
                                        }
                                    }
                                }
                            }

                            GridView {
                                id: folderGrid
                                anchors {
                                    top: folderHeader.bottom
                                    topMargin: 10
                                    left: parent.left
                                    right: parent.right
                                    bottom: parent.bottom
                                    margins: 18
                                }
                                clip: true
                                readonly property real folderTileWidth: root.configIconSize + 30
                                readonly property real folderTargetCellWidth: folderTileWidth + root.gridGap
                                readonly property int columnCount: Math.max(3,
                                    Math.floor((width + root.gridGap)
                                        / Math.max(68, folderTargetCellWidth)))
                                cellWidth: width > 0 ? width / columnCount : folderTargetCellWidth
                                cellHeight: Math.max(88, Math.round(root.configIconSize
                                    + root.configFontSize * 2 + 24)) + root.gridGap
                                model: root.displayedFolder ? root.displayedFolder.apps : []

                                delegate: Item {
                                    id: folderAppDelegate
                                    required property var modelData
                                    required property int index
                                    property bool dragging: folderReorderDrag.active
                                    property bool heldForEdit: false
                                    property bool dragReorderStarted: false
                                    property real lastDragX: 0
                                    property real lastDragY: 0
                                    readonly property bool launching: root.launchFeedbackItem === folderAppDelegate
                                    // As in the root grid, delay the persistent model
                                    // update until this tile has visually landed in its
                                    // preview slot. That removes the old-cell flash.
                                    property bool dropping: false
                                    property real dropOffsetX: 0
                                    property real dropOffsetY: 0
                                    readonly property real dropTargetOffsetX: (root.folderPreviewTargetIndex % folderGrid.columnCount) * folderGrid.cellWidth + folderGrid.cellWidth / 2 - (folderAppDelegate.x + folderAppDelegate.width / 2)
                                    readonly property real dropTargetOffsetY: Math.floor(root.folderPreviewTargetIndex / folderGrid.columnCount) * folderGrid.cellHeight + folderGrid.cellHeight / 2 - (folderAppDelegate.y + folderAppDelegate.height / 2)
                                    width: folderGrid.cellWidth
                                    height: folderGrid.cellHeight
                                    readonly property bool manipulating: dragging || dropping
                                    z: manipulating ? 10 : 0
                                    scale: manipulating ? 1.10 : (launching ? 0.93 : 1.0)
                                    opacity: manipulating ? 0.90 : (launching ? 0.82 : 1.0)
                                    transform: Translate {
                                        x: folderAppDelegate.dragging ? folderReorderDrag.translation.x : (folderAppDelegate.dropping ? folderAppDelegate.dropOffsetX : root.folderPreviewOffset(index).x)
                                        y: folderAppDelegate.dragging ? folderReorderDrag.translation.y : (folderAppDelegate.dropping ? folderAppDelegate.dropOffsetY : root.folderPreviewOffset(index).y)
                                        Behavior on x {
                                            enabled: !folderAppDelegate.dragging
                                            NumberAnimation {
                                                // motion-exception: Folder drag displacement and held-icon scale retain their original response.
                                                duration: 160
                                                easing.type: Easing.OutCubic
                                            }
                                        }
                                        Behavior on y {
                                            enabled: !folderAppDelegate.dragging
                                            NumberAnimation {
                                                duration: 160
                                                easing.type: Easing.OutCubic
                                            }
                                        }
                                    }
                                    Behavior on scale {
                                        NumberAnimation {
                                            duration: 120
                                            easing.type: Easing.OutCubic
                                        }
                                    }
                                    Behavior on opacity {
                                        NumberAnimation {
                                            duration: AppearanceTokens.motion.fast.duration
                                            easing.type: AppearanceTokens.motion.enterCurve
                                        }
                                    }

                                    Rectangle {
                                        id: folderAppCard
                                        anchors.centerIn: parent
                                        width: Math.round(root.configIconSize + 30)
                                        height: Math.round(root.configIconSize
                                            + root.configFontSize * 2 + 20)
                                        // Keep the remove button above the delegate's
                                        // full-card MouseArea, otherwise that area
                                        // consumes its click before the button sees it.
                                        z: 1
                                        radius: Math.max(10, Math.round(root.configIconSize * 0.25))
                                        color: !root.glassSelectionEnabled && folderAppMouse.containsMouse
                                            ? Qt.rgba(1, 1, 1, 0.12) : "transparent"
                                        SelectionHighlight {
                                            objectName: "launcher-folder-selection-highlight"
                                            anchors.fill: parent
                                            cornerRadius: folderAppCard.radius
                                            enabled: root.glassSelectionEnabled && folderAppMouse.enabled
                                                && !root.folderEditMode && !folderAppDelegate.manipulating
                                            hovered: folderAppMouse.containsMouse
                                            pressed: folderAppMouse.pressed
                                            dark: AppearanceTokens.isDarkTheme
                                        }
                                        rotation: 0
                                        SequentialAnimation {
                                            id: folderWiggleAnimation
                                            running: root.open && root.folderDialogOpen
                                                && folderAppDelegate.visible && root.folderEditMode
                                                && root.editingApplication === null
                                                && !folderAppDelegate.manipulating
                                            loops: Animation.Infinite
                                            alwaysRunToEnd: false
                                            NumberAnimation {
                                                target: folderAppCard
                                                property: "rotation"
                                                from: (index % 2 === 0) ? -1.8 : 1.8
                                                to: (index % 2 === 0) ? 1.8 : -1.8
                                                // motion-exception: Folder edit wiggle retains per-icon phase and period.
                                                duration: (index % 3 === 0) ? 140 : 160
                                                easing.type: Easing.InOutSine
                                            }
                                            NumberAnimation {
                                                target: folderAppCard
                                                property: "rotation"
                                                from: (index % 2 === 0) ? 1.8 : -1.8
                                                to: (index % 2 === 0) ? -1.8 : 1.8
                                                duration: (index % 3 === 0) ? 140 : 160
                                                easing.type: Easing.InOutSine
                                            }
                                        }

                                        AppIcon {
                                            width: root.configIconSize
                                            height: root.configIconSize
                                            anchors {
                                                top: parent.top
                                                horizontalCenter: parent.horizontalCenter
                                                topMargin: 8
                                            }
                                            source: modelData.icon
                                            opacityMultiplier: IconAppearanceService.mode === "color" ? 1.0 : IconAppearanceService.opacity
                                            saturation: IconAppearanceService.saturation
                                            tintEnabled: IconAppearanceService.tintEnabled
                                            tintColor: IconAppearanceService.tintColor
                                        }

                                        GlassText {
                                            anchors {
                                                top: parent.top
                                                topMargin: root.configIconSize + 13
                                                horizontalCenter: parent.horizontalCenter
                                            }
                                            width: Math.min(Math.round(root.configIconSize + Math.max(24, root.configFontSize * 3)), implicitWidth)
                                            text: modelData.name
                                            color: AppLauncherService.dockForegroundColor
                                            horizontalAlignment: Text.AlignHCenter
                                            elide: Text.ElideRight
                                            wrapMode: Text.NoWrap
                                            font {
                                                pixelSize: root.configFontSize
                                                weight: root.resolvedFontWeight
                                                letterSpacing: 0.3
                                            }
                                        }

                                        Rectangle {
                                            // Removal is an edit-only control. It
                                            // follows the same restrained entrance as
                                            // the Done actions rather than popping on
                                            // top of the folder artwork.
                                            visible: opacity > 0.01
                                            opacity: root.folderEditMode ? 1.0 : 0.0
                                            scale: root.folderEditMode ? 1.0 : 0.76
                                            Behavior on opacity {
                                                NumberAnimation {
                                                    duration: AppearanceTokens.motion.base.duration
                                                    easing.type: AppearanceTokens.motion.enterCurve
                                                }
                                            }
                                            Behavior on scale {
                                                NumberAnimation {
                                                    duration: AppearanceTokens.motion.base.duration
                                                    easing.type: AppearanceTokens.motion.enterCurve
                                                }
                                            }
                                            width: 21
                                            height: 21
                                            radius: width / 2
                                            anchors {
                                                top: parent.top
                                                right: parent.right
                                                topMargin: -5
                                                rightMargin: -5
                                            }
                                            color: Qt.rgba(0.95, 0.27, 0.25, 0.96)
                                            BundledIcon {
                                                anchors.centerIn: parent
                                                name: "launcher.folder.removeApp"
                                                color: "white"
                                                size: 17
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                enabled: root.folderEditMode
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.removeFolderApplication(modelData.id)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: folderAppMouse
                                        anchors.fill: parent
                                        enabled: root.editingApplication === null
                                        hoverEnabled: true
                                        preventStealing: !root.folderEditMode
                                        cursorShape: Qt.PointingHandCursor
                                        onPressed: folderAppDelegate.heldForEdit = false
                                        onPressAndHold: {
                                            folderAppDelegate.heldForEdit = true;
                                            root.folderEditMode = true;
                                        }
                                        onClicked: {
                                            if (!root.folderEditMode && !folderAppDelegate.heldForEdit)
                                                root.launchApplication(modelData, folderAppDelegate);
                                        }
                                    }

                                    DragHandler {
                                        id: folderReorderDrag
                                        enabled: root.folderEditMode && root.editingApplication === null && !folderAppDelegate.dropping
                                        target: null
                                        acceptedButtons: Qt.LeftButton
                                        onActiveChanged: {
                                            if (active) {
                                                folderAppDelegate.dragReorderStarted = true;
                                                folderAppDelegate.dropping = false;
                                                folderAppDelegate.lastDragX = 0;
                                                folderAppDelegate.lastDragY = 0;
                                                root.folderPreviewSourceIndex = index;
                                                root.folderPreviewTargetIndex = index;
                                            } else if (folderAppDelegate.dragReorderStarted) {
                                                folderAppDelegate.dropOffsetX = folderAppDelegate.lastDragX;
                                                folderAppDelegate.dropOffsetY = folderAppDelegate.lastDragY;
                                                folderAppDelegate.dropping = true;
                                                folderDropAnimation.restart();
                                            }
                                        }
                                        onTranslationChanged: {
                                            if (active) {
                                                folderAppDelegate.lastDragX = translation.x;
                                                folderAppDelegate.lastDragY = translation.y;
                                                root.folderPreviewTargetIndex = root.folderDragTargetIndex(folderAppDelegate);
                                            }
                                        }
                                    }

                                    ParallelAnimation {
                                        id: folderDropAnimation
                                        NumberAnimation {
                                            target: folderAppDelegate
                                            property: "dropOffsetX"
                                            to: folderAppDelegate.dropTargetOffsetX
                                            // motion-exception: Folder drop offsets settle before committing the new slot.
                                            duration: 180
                                            easing.type: Easing.OutCubic
                                        }
                                        NumberAnimation {
                                            target: folderAppDelegate
                                            property: "dropOffsetY"
                                            to: folderAppDelegate.dropTargetOffsetY
                                            duration: 180
                                            easing.type: Easing.OutCubic
                                        }
                                        onFinished: {
                                            root.commitFolderApplicationDrag(modelData.id, folderAppDelegate);
                                            folderAppDelegate.dropping = false;
                                            folderAppDelegate.dragReorderStarted = false;
                                            folderAppDelegate.heldForEdit = false;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Shared theme-aware palette for launcher modal cards
                    // (hidden apps restore and app presentation editor).
                    QtObject {
                        id: launcherModalPalette
                        readonly property bool isDarkSurface: AppearanceTokens.surface.usesTonalRoles
                            ? AppearanceTokens.isDarkTheme
                            : root.isDark
                        // Keep Glass modals on the exact same translucent glass
                        // plane as folderDialog and the launcher instead of
                        // painting a separate milky sheet over it.
                        readonly property color surfaceColor: AppearanceTokens.surface.pick(
                            isDarkSurface
                                ? AppearanceTokens.colors.surfaceContainer
                                : AppearanceTokens.colors.surfaceContainerLow,
                            isDarkSurface ? Qt.rgba(0.06, 0.07, 0.10, 0.28) : Qt.rgba(1, 1, 1, 0.24))
                        readonly property color borderColor: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.outlineVariant,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(1, 1, 1, 0.36))
                        readonly property color textColor: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.surfaceForeground,
                            isDarkSurface ? Qt.rgba(0.98, 0.985, 1.0, 0.96) : Qt.rgba(0.05, 0.06, 0.08, 0.96))
                        readonly property color secondaryTextColor: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.surfaceVariantForeground,
                            isDarkSurface ? Qt.rgba(0.92, 0.94, 0.98, 0.78) : Qt.rgba(0.06, 0.08, 0.11, 0.78))
                        readonly property color inputFill: AppearanceTokens.surface.pick(
                            isDarkSurface
                                ? AppearanceTokens.colors.surfaceContainerLow
                                : AppearanceTokens.colors.surface,
                            isDarkSurface ? Qt.rgba(0, 0, 0, 0.26) : Qt.rgba(1, 1, 1, 0.30))
                        readonly property color inputBorder: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.outlineVariant,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(1, 1, 1, 0.36))
                        readonly property color focusBorder: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.primary,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.44) : Qt.rgba(0.0, 0.478, 1.0, 0.72))
                        readonly property color selectionFill: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.primaryContainer,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(0.0, 0.478, 1.0, 0.22))
                        readonly property color selectionTextColor: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.primaryContainerForeground,
                            textColor)
                        readonly property color buttonFill: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.surfaceContainerHigh,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.30))
                        readonly property color buttonBorder: AppearanceTokens.surface.pick(
                            isDarkSurface ? AppearanceTokens.colors.outlineVariant : "transparent",
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.32))
                        readonly property color buttonHoverFill: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.surfaceContainerHighest,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.24) : Qt.rgba(1, 1, 1, 0.46))
                        readonly property color primaryButtonFill: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.primary,
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.24) : Qt.rgba(0.0, 0.478, 1.0, 0.78))
                        readonly property color primaryButtonHoverFill: AppearanceTokens.surface.pick(
                            AppearanceTokens.isDarkTheme
                                ? Qt.lighter(AppearanceTokens.colors.primary, 1.08)
                                : Qt.darker(AppearanceTokens.colors.primary, 1.08),
                            isDarkSurface ? Qt.rgba(1, 1, 1, 0.34) : Qt.rgba(0.0, 0.42, 0.90, 0.90))
                        readonly property color primaryButtonText: AppearanceTokens.surface.pick(
                            AppearanceTokens.colors.primaryForeground,
                            isDarkSurface ? textColor : "#ffffff")
                        readonly property real shadowOpacity: isDarkSurface ? 0.30 : 0.14
                        readonly property real radius: AppearanceTokens.surface.pick(
                            AppearanceTokens.shape.large, 22)
                    }

                    // Restore panel for apps hidden from the launcher. Hiding
                    // stays an edit action; this is its only way back.
                    Item {
                        id: hiddenAppsOverlay
                        anchors.fill: parent
                        z: 1000
                        visible: root.hiddenAppsOpen
                        focus: visible

                        // Escape retires the panel, not the launcher beneath it.
                        Keys.onPressed: function (event) {
                            if (event.key !== Qt.Key_Escape)
                                return;
                            root.closeHiddenApps();
                            event.accepted = true;
                        }

                        MouseArea {
                            anchors.fill: parent
                            // Consume every button before lower grid handlers
                            // can observe it; dismiss without painting a dark
                            // scrim over the launcher.
                            acceptedButtons: Qt.AllButtons
                            preventStealing: true
                            onClicked: root.closeHiddenApps()
                        }

                        LiquidGlassPanel {
                            anchors.fill: hiddenAppsDialog
                            z: 0
                            visible: AppearanceTokens.surface.usesBackdrop && hiddenAppsOverlay.visible
                            blurAnchor: hiddenAppsDialog
                            radius: hiddenAppsDialog.radius
                            cornerExponent: 2.35
                            maskContent: false
                            blurSigma: 22
                            scrimEnabled: AppearanceTokens.surface.usesBackdrop
                            scrimLevel: "balanced"
                        }

                        Rectangle {
                            id: hiddenAppsShadowSource
                            anchors.fill: hiddenAppsDialog
                            radius: hiddenAppsDialog.radius
                            color: "#000000"
                            visible: false
                            layer.enabled: true
                        }
                        MultiEffect {
                            source: hiddenAppsShadowSource
                            anchors.fill: hiddenAppsShadowSource
                            autoPaddingEnabled: true
                            blurMax: 48
                            visible: !AppearanceTokens.surface.usesBackdrop
                            shadowEnabled: true
                            shadowColor: "#000000"
                            shadowOpacity: launcherModalPalette.shadowOpacity
                            shadowBlur: 0.72
                            shadowVerticalOffset: launcherModalPalette.isDarkSurface ? 10 : 8
                        }

                        Rectangle {
                            id: hiddenAppsDialog
                            anchors.centerIn: parent
                            width: Math.min(360, parent.width - 80)
                            readonly property real rowHeight: 44
                            readonly property real pad: 20
                            readonly property real headerHeight: 30
                            // Height follows the rows until the list would take
                            // more than about two thirds of the launcher; the
                            // ListView scrolls from there.
                            height: Math.min(parent.height * 0.65,
                                pad * 2 + headerHeight + 12
                                    + Math.max(rowHeight,
                                        root.hiddenApplications.length * rowHeight))
                            radius: launcherModalPalette.radius
                            color: launcherModalPalette.surfaceColor
                            border.width: 1
                            border.color: launcherModalPalette.borderColor

                            Item {
                                id: hiddenAppsHeader
                                anchors {
                                    top: parent.top
                                    left: parent.left
                                    right: parent.right
                                    margins: hiddenAppsDialog.pad
                                }
                                height: hiddenAppsDialog.headerHeight

                                ShellText {
                                    anchors {
                                        left: parent.left
                                        verticalCenter: parent.verticalCenter
                                    }
                                    text: I18n.tr("Hidden apps")
                                    color: launcherModalPalette.textColor
                                    font {
                                        pixelSize: 17
                                        weight: Font.DemiBold
                                    }
                                }
                                BundledIcon {
                                    anchors {
                                        right: parent.right
                                        verticalCenter: parent.verticalCenter
                                    }
                                    name: "launcher.closeEditor"
                                    color: launcherModalPalette.secondaryTextColor
                                    size: 22
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -8
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.closeHiddenApps()
                                    }
                                }
                            }

                            ListView {
                                id: hiddenAppsList
                                anchors {
                                    top: hiddenAppsHeader.bottom
                                    topMargin: 12
                                    left: parent.left
                                    right: parent.right
                                    bottom: parent.bottom
                                    leftMargin: hiddenAppsDialog.pad
                                    rightMargin: hiddenAppsDialog.pad
                                    bottomMargin: hiddenAppsDialog.pad
                                }
                                clip: true
                                // Swallow the wheel while the modal is open, even
                                // when the rows fit, so the grid cannot scroll
                                // underneath it.
                                boundsBehavior: Flickable.StopAtBounds
                                model: root.hiddenApplications

                                delegate: Item {
                                    required property var modelData
                                    width: ListView.view.width
                                    height: hiddenAppsDialog.rowHeight

                                    AppIcon {
                                        id: hiddenAppIcon
                                        width: 24
                                        height: 24
                                        anchors {
                                            left: parent.left
                                            verticalCenter: parent.verticalCenter
                                        }
                                        source: modelData.icon
                                            || AppPresentationService.genericIconSource()
                                        opacityMultiplier: IconAppearanceService.mode === "color" ? 1.0 : IconAppearanceService.opacity
                                        saturation: IconAppearanceService.saturation
                                        tintEnabled: IconAppearanceService.tintEnabled
                                        tintColor: IconAppearanceService.tintColor
                                    }

                                    ShellText {
                                        anchors {
                                            left: hiddenAppIcon.right
                                            leftMargin: 12
                                            right: restorePill.left
                                            rightMargin: 12
                                            verticalCenter: parent.verticalCenter
                                        }
                                        text: modelData.name
                                        color: launcherModalPalette.textColor
                                        elide: Text.ElideRight
                                        font {
                                            pixelSize: 13
                                            weight: Font.Medium
                                        }
                                    }

                                    Rectangle {
                                        id: restorePill
                                        anchors {
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                        }
                                        width: restoreLabel.implicitWidth + 24
                                        height: 26
                                        radius: height / 2
                                        color: restoreArea.containsMouse
                                            ? launcherModalPalette.buttonHoverFill
                                            : launcherModalPalette.buttonFill
                                        border.width: launcherModalPalette.buttonBorder.a > 0 ? 1 : 0
                                        border.color: launcherModalPalette.buttonBorder
                                        Behavior on color {
                                            ColorAnimation {
                                                duration: AppearanceTokens.motion.fast.duration
                                                easing.type: AppearanceTokens.motion.enterCurve
                                            }
                                        }
                                        ShellText {
                                            id: restoreLabel
                                            anchors.centerIn: parent
                                            text: I18n.tr("Restore")
                                            color: launcherModalPalette.textColor
                                            font {
                                                pixelSize: 11
                                                weight: Font.Medium
                                            }
                                        }
                                        MouseArea {
                                            id: restoreArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: AppLauncherConfigService.unhideApplication(modelData.id)
                                        }
                                    }
                                }
                                // Same wheel/trackpad policy as the app grid; the
                                // rows only scroll once they outgrow the card.
                                KosKineticScroll {
                                    flickable: hiddenAppsList
                                }
                            }
                        }
                    }

                    // Application presentation editor. It owns only launcher-local
                    // metadata (name/icon/hidden state), never the desktop entry.
                    Item {
                        id: appEditorOverlay
                        anchors.fill: parent
                        // This is a real modal layer: it must sit above every
                        // launcher child and the underlying models are disabled while
                        // visible, so no DragHandler can receive pointer input.
                        z: 1000
                        visible: root.editingApplication !== null
                        focus: visible

                        MouseArea {
                            anchors.fill: parent
                            // Consume every button before lower delegate handlers
                            // can observe it. Dismiss without painting a dark
                            // scrim over the launcher.
                            acceptedButtons: Qt.AllButtons
                            preventStealing: true
                            onClicked: root.closeApplicationEditor()
                        }

                        LiquidGlassPanel {
                            anchors.fill: appEditorDialog
                            z: 0
                            visible: AppearanceTokens.surface.usesBackdrop && appEditorOverlay.visible
                            blurAnchor: appEditorDialog
                            radius: appEditorDialog.radius
                            cornerExponent: 2.35
                            maskContent: false
                            blurSigma: 22
                            scrimEnabled: AppearanceTokens.surface.usesBackdrop
                            scrimLevel: "balanced"
                        }

                        Rectangle {
                            id: appEditorShadowSource
                            anchors.fill: appEditorDialog
                            radius: appEditorDialog.radius
                            color: "#000000"
                            visible: false
                            layer.enabled: true
                        }
                        MultiEffect {
                            source: appEditorShadowSource
                            anchors.fill: appEditorShadowSource
                            autoPaddingEnabled: true
                            blurMax: 48
                            visible: !AppearanceTokens.surface.usesBackdrop
                            shadowEnabled: true
                            shadowColor: "#000000"
                            shadowOpacity: launcherModalPalette.shadowOpacity
                            shadowBlur: 0.72
                            shadowVerticalOffset: launcherModalPalette.isDarkSurface ? 10 : 8
                        }

                        Rectangle {
                            id: appEditorDialog
                            width: Math.min(420, parent.width - 80)
                            height: 412
                            anchors.centerIn: parent
                            focus: true
                            radius: launcherModalPalette.radius
                            color: launcherModalPalette.surfaceColor
                            border.width: 1
                            border.color: launcherModalPalette.borderColor

                            Column {
                                anchors.fill: parent
                                anchors.margins: 20
                                spacing: 12

                                Item {
                                    width: parent.width
                                    height: 30
                                    ShellText {
                                        anchors {
                                            left: parent.left
                                            verticalCenter: parent.verticalCenter
                                        }
                                        text: I18n.tr("Edit app")
                                        color: launcherModalPalette.textColor
                                        font {
                                            pixelSize: 17
                                            weight: Font.DemiBold
                                        }
                                    }
                                    BundledIcon {
                                        anchors {
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                        }
                                        name: "launcher.closeEditor"
                                        color: launcherModalPalette.secondaryTextColor
                                        size: 22
                                        MouseArea {
                                            anchors.fill: parent
                                            anchors.margins: -8
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.closeApplicationEditor()
                                        }
                                    }
                                }

                                Row {
                                    width: parent.width
                                    height: 56
                                    spacing: 12
                                    AppIcon {
                                        width: 52
                                        height: 52
                                        source: AppPresentationService.iconSource(root.editorIcon)
                                            || AppPresentationService.genericIconSource()
                                        opacityMultiplier: IconAppearanceService.mode === "color" ? 1.0 : IconAppearanceService.opacity
                                        saturation: IconAppearanceService.saturation
                                        tintEnabled: IconAppearanceService.tintEnabled
                                        tintColor: IconAppearanceService.tintColor
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.chooseCustomIcon()
                                        }
                                    }
                                    ShellText {
                                        width: parent.width - 64
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.editingApplication ? root.editingApplication.id : ""
                                        color: launcherModalPalette.secondaryTextColor
                                        elide: Text.ElideRight
                                        font.pixelSize: 12
                                    }
                                }

                                Row {
                                    width: parent.width
                                    height: 26
                                    spacing: 8

                                    Repeater {
                                        model: [
                                            {
                                                name: "file",
                                                label: I18n.tr("Choose image file")
                                            },
                                            {
                                                name: "clipboard",
                                                label: I18n.tr("Paste image from clipboard")
                                            },
                                        ]
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: implicitWidth + 20
                                            implicitWidth: actionLabel.implicitWidth
                                            height: 26
                                            radius: 7
                                            color: iconActionMouse.containsMouse
                                                ? launcherModalPalette.buttonHoverFill
                                                : launcherModalPalette.buttonFill
                                            border.width: launcherModalPalette.buttonBorder.a > 0 ? 1 : 0
                                            border.color: launcherModalPalette.buttonBorder
                                            Behavior on color {
                                                ColorAnimation {
                                                    duration: AppearanceTokens.motion.fast.duration
                                                    easing.type: AppearanceTokens.motion.enterCurve
                                                }
                                            }
                                            ShellText {
                                                id: actionLabel
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                color: launcherModalPalette.textColor
                                                font.pixelSize: 11
                                            }
                                            MouseArea {
                                                id: iconActionMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (modelData.name === "file")
                                                        root.chooseCustomIcon();
                                                    else
                                                        root.pasteClipboardIcon();
                                                }
                                            }
                                        }
                                    }
                                }

                                ShellText {
                                    width: parent.width
                                    height: 12
                                    visible: root.editorIconStatus.length > 0
                                    text: root.editorIconStatus
                                    color: launcherModalPalette.secondaryTextColor
                                    elide: Text.ElideRight
                                    font.pixelSize: 10
                                }

                                ShellText {
                                    text: I18n.tr("Display name")
                                    color: launcherModalPalette.secondaryTextColor
                                    font {
                                        pixelSize: 11
                                        weight: Font.Medium
                                    }
                                }
                                Rectangle {
                                    width: parent.width
                                    height: 34
                                    radius: 8
                                    color: launcherModalPalette.inputFill
                                    border.width: 1
                                    border.color: appEditorNameInput.activeFocus
                                        ? launcherModalPalette.focusBorder
                                        : launcherModalPalette.inputBorder
                                    // TextInput does not elide on its own; keep user
                                    // supplied names inside the dialog bounds.
                                    clip: true
                                    TextInput {
                                        id: appEditorNameInput
                                        renderType: TextInput.NativeRendering
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: Text.AlignVCenter
                                        color: launcherModalPalette.textColor
                                        selectionColor: launcherModalPalette.selectionFill
                                        selectedTextColor: launcherModalPalette.selectionTextColor
                                        selectByMouse: true
                                        text: root.editorName
                                        onTextEdited: root.editorName = text
                                        Keys.onReturnPressed: root.saveApplicationEditor()

                                        HoverHandler {
                                            cursorShape: Qt.IBeamCursor
                                        }
                                    }
                                }

                                ShellText {
                                    text: I18n.tr("Icon name or local path")
                                    color: launcherModalPalette.secondaryTextColor
                                    font {
                                        pixelSize: 11
                                        weight: Font.Medium
                                    }
                                }
                                Rectangle {
                                    width: parent.width
                                    height: 34
                                    radius: 8
                                    color: launcherModalPalette.inputFill
                                    border.width: 1
                                    border.color: appEditorIconInput.activeFocus
                                        ? launcherModalPalette.focusBorder
                                        : launcherModalPalette.inputBorder
                                    // A managed icon path can be long. Clip it here
                                    // while preserving TextInput's native horizontal
                                    // scrolling when the user edits the value.
                                    clip: true
                                    TextInput {
                                        id: appEditorIconInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: Text.AlignVCenter
                                        color: launcherModalPalette.textColor
                                        selectionColor: launcherModalPalette.selectionFill
                                        selectedTextColor: launcherModalPalette.selectionTextColor
                                        selectByMouse: true
                                        text: root.editorIcon
                                        renderType: TextInput.NativeRendering
                                        onTextEdited: root.editorIcon = text

                                        HoverHandler {
                                            cursorShape: Qt.IBeamCursor
                                        }
                                    }
                                }

                                Item {
                                    width: 1
                                    height: 2
                                }

                                Row {
                                    width: parent.width
                                    spacing: 8

                                    Repeater {
                                        model: [
                                            {
                                                name: "reset",
                                                label: I18n.tr("Reset to default")
                                            },
                                            {
                                                name: "hide",
                                                label: I18n.tr("Hide app")
                                            },
                                            {
                                                name: "save",
                                                label: I18n.tr("Save")
                                            },
                                        ]
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: (appEditorDialog.width - 40 - 16) / 3
                                            height: 34
                                            radius: 8
                                            color: editorButtonMouse.containsMouse
                                                ? (modelData.name === "save"
                                                    ? launcherModalPalette.primaryButtonHoverFill
                                                    : launcherModalPalette.buttonHoverFill)
                                                : (modelData.name === "save"
                                                    ? launcherModalPalette.primaryButtonFill
                                                    : launcherModalPalette.buttonFill)
                                            border.width: modelData.name === "save"
                                                ? 0
                                                : (launcherModalPalette.buttonBorder.a > 0 ? 1 : 0)
                                            border.color: launcherModalPalette.buttonBorder
                                            Behavior on color {
                                                ColorAnimation {
                                                    duration: AppearanceTokens.motion.fast.duration
                                                    easing.type: AppearanceTokens.motion.enterCurve
                                                }
                                            }
                                            ShellText {
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                color: modelData.name === "save"
                                                    ? launcherModalPalette.primaryButtonText
                                                    : launcherModalPalette.textColor
                                                font {
                                                    pixelSize: 12
                                                    weight: Font.Medium
                                                }
                                            }
                                            MouseArea {
                                                id: editorButtonMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (modelData.name === "save") {
                                                        root.saveApplicationEditor();
                                                    } else if (modelData.name === "hide") {
                                                        root.hideEditedApplication();
                                                    } else if (root.editingApplication) {
                                                        AppLauncherConfigService.updateAppOverride(root.editingApplication.id, root.editingApplication.defaultName, root.editingApplication.defaultIcon, root.editingApplication.defaultName, root.editingApplication.defaultIcon);
                                                        root.closeApplicationEditor();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Keep the wheel catcher behind grid controls; fullscreen paging stays native.
                    KosKineticScroll {
                        flickable: appGrid
                        parent: appGrid.contentItem
                    }
                }
            }
        }
    }

    // BackgroundEffect is a window attachment. Match the Dock's publishing
    // policy exactly: no full-screen exception and no launcher-specific
    // material controls. The shared glass configuration decides whether KWin
    // renders blur or refraction for this declared surface.
    BackgroundEffect.blurRegion: (AppearanceTokens.surface.usesKwinBlur && root.panelVisible
        && launcherCard.visible && launcherCard.width >= 1 && launcherCard.height >= 1
        && (AppearanceConfigService.effectiveDockBlur > 0.005
            || AppearanceConfigService.effectiveDockLiquid > 0.005))
        ? launcherSurface.blurRegion
        : null

}
