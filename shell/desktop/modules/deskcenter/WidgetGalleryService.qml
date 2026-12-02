pragma Singleton

import QtQuick
import Quickshell
import qs.desktop.modules.dock
import qs.desktop.modules.platform

// WidgetGalleryService — cross-window control for the widget gallery panel.
//
// The gallery floats in its own Overlay-layer window (WidgetGalleryWindow) so
// it can render above the Dock and the desktop's own Bottom-layer widgets/
// icons instead of sharing their stacking plane. DeskCenterWindow owns the
// desktop grid, drop-preview highlighting and placement logic and has no
// shared item tree with that window, so every cross-window interaction (open
// state, catalog, add requests) is plumbed through this singleton instead of
// QML parent-chain signals/mapToItem.
QtObject {
    id: service

    // The gallery panel's own visibility. Closing it with the × is only that:
    // the desktop edit session below stays active, with its toolbar and edit
    // handles still on screen.
    property bool open: false
    property bool minimized: false
    // The desktop edit session, independent of the gallery. Begins when the
    // user chooses Edit Widgets (or long-presses the desktop) and ends only
    // through the toolbar's Exit Edit Mode, the deskWidgets.done IPC, Escape
    // with the gallery already closed, or an external application taking the
    // foreground. DeskCenterWindow keeps `editMode` in sync with this.
    property bool editSessionActive: false
    // Actual height of the floating edit toolbar, published by
    // WidgetGalleryWindow once it lays the toolbar out. The desktop's canvas
    // geometry reads it so a wrapped toolbar never overlaps the scaled
    // desktop while the gallery is closed.
    property real toolbarHeight: 0
    // Mirrors of the gallery's Escape-relevant state, published by the window
    // that hosts it. Both the gallery window and DeskCenterWindow route
    // Escape through handleEscape() so the dismissal order is identical no
    // matter which of them currently holds keyboard focus.
    property string gallerySearchText: ""
    property bool galleryMenuOpen: false
    // The screen edit mode was entered on. Multi-monitor setups only ever
    // show one gallery instance, matching DeskCenterWindow's own
    // screen.name === ScreenLifecycle.activeScreen restriction.
    property var triggerScreen: null
    // Requested only when a caller needs the gallery to land on a specific
    // category (the Dock's own "+ Widgets" entry). Empty means "keep the
    // gallery's current category/search/scroll position", which is what the
    // toolbar's Add Widgets button needs after the × closed the panel.
    property string requestedCategory: ""

    property var catalog: []
    property var invalidPackages: []
    property var trippedPackages: []
    property var missingInstances: []
    property bool loading: false
    property string feedback: ""

    // The panel's own on-screen rect, in the active screen's full-output
    // coordinate space. DeskCenterWindow computes this from its insets (bar/
    // dock clearance) since it already owns that layout math; publishing the
    // result here keeps WidgetGalleryWindow a dumb consumer instead of a
    // second, independently-drifting copy of the same formulas.
    property real galleryX: 0
    property real galleryY: 0
    property real galleryWidth: 0
    property real galleryHeight: 0

    // Drag-to-place was dropped as the primary add gesture (too much surface
    // for cross-window drag tracking to get right); adding a widget is now a
    // single click/tap on its (+) badge, resolved locally by
    // DeskCenterWindow's own addGalleryWidget() auto-placement.
    signal addRequested(var entry, string size)
    signal reEnableRequested(string packageId)
    signal removeRetiredInstanceRequested(string instanceId)
    // The toolbar's Exit Edit Mode. DeskCenterWindow owns the desktop, so it
    // performs the actual session teardown.
    signal editExitRequested()
    // Requests from handleEscape() to the gallery that owns the popup/search
    // state; the owning window performs them.
    signal galleryMenuCollapseRequested()
    signal gallerySearchClearRequested()

    // Open the gallery without changing the edit session. An optional
    // category jumps to a specific sidebar filter (Dock entry point); leaving
    // it empty preserves whatever the gallery was showing.
    function show(screen = null, category = "") {
        service.triggerScreen = screen
        if (category !== "")
            service.requestedCategory = category
        service.minimized = false
        service.open = true
    }
    // Close only the gallery panel; the edit session and its toolbar remain.
    function hide() {
        service.minimized = false
        service.open = false
    }
    // Enter desktop widget editing and open the gallery for the first add.
    function beginEdit(screen = null) {
        service.triggerScreen = screen
        service.editSessionActive = true
        service.minimized = false
        service.open = true
    }
    // End the whole editing session: toolbar, gallery and desktop chrome.
    function endEdit() {
        service.editSessionActive = false
        service.open = false
        service.minimized = false
    }
    function requestEditExit() { service.editExitRequested() }
    // One Escape press dismisses exactly one layer, in KDE's order: the open
    // category popup, a populated search, the gallery, then the edit session.
    // Absent layers are skipped.
    function handleEscape() {
        if (service.open && service.galleryMenuOpen) {
            service.galleryMenuCollapseRequested()
            return
        }
        if (service.open && String(service.gallerySearchText || "").length > 0) {
            service.gallerySearchClearRequested()
            return
        }
        if (service.open) {
            service.hide()
            return
        }
        if (service.editSessionActive)
            service.requestEditExit()
    }
    function setMinimized(value) { service.minimized = !!value }
    function toggleMinimized() { service.minimized = !service.minimized }
    function _findSettingsWindow() {
        const records = WindowService.records || []
        for (let i = 0; i < records.length; i++) {
            const record = records[i]
            if (record && AppIdentityService.sameApp(record.identity, "kos-settings"))
                return record
        }
        return null
    }
    function _activateSettingsWindow() {
        const existing = service._findSettingsWindow()
        if (existing) {
            WindowService.activateWindow(existing.windowId)
            return true
        }
        return false
    }
    function openPluginStore() {
        // Activate any existing Settings window through KWin so minimized or
        // other-workspace windows are unminimized and brought forward, while
        // navigating it to the Plugins tab.
        service._activateSettingsWindow()
        PlatformClient.request("settings.launch", {
            shellDir: Quickshell.shellDir,
            app: "plugins"
        }, function(response) {
            if (response?.ok) {
                service._activateSettingsWindow()
                return
            }
            console.warn("[WidgetGalleryService] openPluginStore failed, falling back to Settings: "
                + (response?.error?.message || "platform unavailable"))
            if (!service._activateSettingsWindow()) {
                PlatformClient.request("settings.launch", {
                    shellDir: Quickshell.shellDir
                }, function() {})
            }
        })
    }
    function toggle(screen = null) {
        if (service.open) service.hide()
        else service.show(screen)
    }
}
