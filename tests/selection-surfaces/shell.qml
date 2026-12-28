import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.bar
import qs.desktop.modules.applauncher

ShellRoot {
    id: test
    property int phase: 0
    property var appHighlights: []
    property var folderHighlights: []
    property real closedBlurSigma: -1
    property real launcherBlurSetting: -1
    AppLauncherWindow {
        id: launcher
        outputAvailable: true
        TestEvent { id: events }
    }
    ControlCenterPanel { id: center }
    function check(value, message) {
        if (!value) throw new Error(message)
    }
    function namedItems(item, name) {
        let result = []
        if (!item) return result
        if (item.objectName === name) result.push(item)
        const children = item.children || []
        for (let i = 0; i < children.length; ++i)
            result = result.concat(namedItems(children[i], name))
        return result
    }
    function isDescendantOf(item, ancestor) {
        for (let current = item; current; current = current.parent) {
            if (current === ancestor) return true
        }
        return false
    }
    Timer {
        interval: 200
        repeat: true
        running: true
        onTriggered: {
            try {
                if (phase === 0) {
                    AppearanceConfigService.shellStyle = "macos"
                    AppLauncherConfigService.rootItems = []
                    AppLauncherService.dockWidth = 600
                    AppLauncherService.dockHeight = 60
                    launcher.applications = [
                        {id: "selection-a.desktop", name: "Alpha", icon: ""},
                        {id: "selection-b.desktop", name: "Beta", icon: ""}
                    ]
                    launcher.applicationsDirty = false
                    launcher.open = true
                } else if (phase === 1) {
                    if (!JSON.parse(launcher.inspectGlass()).settledOpen)
                        return
                    appHighlights = namedItems(launcher.contentItem, "launcher-app-selection-highlight")
                    check(appHighlights.length === 2, "shipping launcher creates two selection plates")
                    check(appHighlights.every(h => h.enabled), "settled launcher accepts app selection")
                    check(appHighlights.every(h => !h.selected), "opening launcher must not preselect first app")
                    launcher.keyboardSelectionActive = true
                    launcher.selectedIndex = 1
                    check(appHighlights.filter(h => h.selected).length === 1, "keyboard selects exactly one app")
                    check(appHighlights[1].selected, "keyboard selection follows index")
                    const width = appHighlights[1].parent.width
                    launcher.editMode = true
                    check(appHighlights.every(h => !h.enabled), "editing suppresses app selection")
                    launcher.editMode = false
                    launcher.folderMergeTargetKey = launcher._itemKey(launcher.filteredApplications[1])
                    check(!appHighlights[1].enabled, "merge target keeps its blue indication")
                    launcher.folderMergeTargetKey = ""
                    check(appHighlights[1].parent.width === width, "selection must not alter tile layout")
                    closedBlurSigma = JSON.parse(launcher.inspectGlass()).blurSigma
                    launcherBlurSetting = AppearanceConfigService.effectiveLauncherBlur
                    const rootPage = namedItems(launcher.contentItem, "launcher-root-content")[0]
                    check(rootPage && !rootPage.layer.enabled, "closed folders do not retain a root-page texture")
                    launcher.displayedFolder = {id: "folder-test", name: "Folder", apps: launcher.applications}
                    launcher.openFolder = launcher.displayedFolder
                    launcher.folderDialogOpen = true
                } else if (phase === 2) {
                    if (launcher.folderBlurProgress < 1)
                        return
                    const rootPage = namedItems(launcher.contentItem, "launcher-root-content")[0]
                    const folderPage = namedItems(launcher.contentItem, "launcher-folder-page")[0]
                    check(rootPage.layer.enabled, "opening a folder filters the root page")
                    check(folderPage && !isDescendantOf(folderPage, rootPage) && !folderPage.layer.enabled,
                        "folder contents remain outside the blurred root-page layer")
                    check(JSON.parse(launcher.inspectGlass()).blurSigma === Math.max(closedBlurSigma, 20),
                        "open folder increases backdrop blur without reducing stronger user settings")
                    folderHighlights = namedItems(launcher.contentItem, "launcher-folder-selection-highlight")
                    check(folderHighlights.length === 2, "folder apps use the shared selection plate")
                    launcher.folderEditMode = true
                    check(folderHighlights.every(h => !h.enabled), "folder editing suppresses selection")
                    launcher.folderEditMode = false
                    AppearanceConfigService.shellStyle = "material"
                } else if (phase === 3) {
                    check(launcher.glassSelectionEnabled && folderHighlights.every(h => h.enabled),
                        "Material folder apps use default glass selection")
                    AppearanceConfigService.shellStyle = "macos"
                    launcher.closeFolder()
                    check(launcher.displayedFolder !== null, "closing retains folder contents during the animation")
                    check(namedItems(launcher.contentItem, "launcher-root-content")[0].layer.enabled,
                        "closing retains the blurred layer until the folder transition completes")
                } else if (phase === 4) {
                    if (launcher.displayedFolder !== null || launcher.folderBlurProgress > 0)
                        return
                    check(!namedItems(launcher.contentItem, "launcher-root-content")[0].layer.enabled,
                        "closing releases the root-page texture")
                    check(JSON.parse(launcher.inspectGlass()).blurSigma === closedBlurSigma,
                        "closing restores the original backdrop blur")
                    check(AppearanceConfigService.effectiveLauncherBlur === launcherBlurSetting,
                        "folder transitions do not change the user's blur setting")
                    AppearanceConfigService.shellStyle = "windows12"
                } else if (phase === 5) {
                    check(appHighlights.every(h => h.enabled), "Windows uses default glass selection")
                    AppearanceConfigService.shellStyle = "material"
                } else if (phase === 6) {
                    check(appHighlights.every(h => h.enabled), "Material uses default glass selection")
                    AppearanceConfigService.shellStyle = "macos"
                } else if (phase === 7) {
                    check(appHighlights[1].selected, "keyboard selection survives style changes")
                    const controls = namedItems(center.contentItem, "control-center-selection-highlight")
                    check(controls.length >= 10, "shipping control center wires main cards and navigation")
                    check(controls.every(h => h.pointer !== null), "card highlights observe existing input handlers")
                    AppLauncherConfigService.displayMode = "fullscreen"
                } else if (phase === 8) {
                    // Fit two rows exactly so enlarged labels move row two
                    // onto a new page regardless of the compositor height.
                    const area = namedItems(launcher.contentItem, "launcher-root-content")[0]
                    const grid = area.children.find(item => item.fullscreenAvailableHeight !== undefined)
                    AppLauncherService.dockHeight = grid.parent.height - grid.fullscreenTopClearance
                        - AppLauncherService.barHeight - 15 - 2 * grid.cellHeight
                } else if (phase === 9) {
                    const count = launcher.fullscreenPageSize
                    const apps = []
                    for (let i = 0; i < count; ++i)
                        apps.push({id: "selection-" + i + ".desktop", name: "Fixture " + i, icon: "",
                            genericName: i === 0 ? "Mail Reader" : "", keywords: i === 1 ? "Email;Mailbox" : ""})
                    launcher.applications = apps
                    launcher.applicationsDirty = false
                    launcher.query = "mail"
                    check(launcher.filteredApplications.length === 2
                        && launcher.filteredApplications[0].app.id === apps[0].id
                        && launcher.filteredApplications[1].app.id === apps[1].id,
                        "metadata search ranks generic names before keywords")
                    launcher.query = ""
                    launcher.moveSelection(-count)
                    AppearanceConfigService.textScale = 1.5
                } else if (phase === 10) {
                    check(launcher.fullscreenPageCount === 2 && launcher.pagerGridAtSlot(1).clampedPage === 1,
                        "enlarging labels populates the new adjacent page")
                    launcher.moveSelection(launcher.applications.length - 1)
                    AppearanceConfigService.textScale = 1
                } else if (phase === 11) {
                    check(launcher.fullscreenPage === 0, "restoring 100% returns to the only page")
                    AppearanceConfigService.textScale = 1.5
                } else if (phase === 12) {
                    const current = launcher.pagerGridAtSlot(0)
                    check(launcher.fullscreenPage === 1 && current.clampedPage === 1,
                        "reflow keeps the selected app on the visible page")
                    check(namedItems(current, "launcher-app-selection-highlight").filter(h => h.selected).length === 1,
                        "keyboard highlight survives repagination")
                    // Drag above the search field, clear of every app tile.
                    const area = launcher.contentItem
                    events.mousePress(area, 12, 10, Qt.LeftButton, Qt.NoModifier, 5)
                    events.mouseMove(area, 52, 10, 10, Qt.LeftButton, Qt.NoModifier)
                    events.mouseMove(area, 96, 10, 10, Qt.LeftButton, Qt.NoModifier)
                } else if (phase === 13) {
                    check(launcher.fullscreenSwipeState === 1 && launcher.fullscreenSwipeSuppressClick,
                        "horizontal drag suppresses the pending click")
                    AppearanceConfigService.textScale = 1
                } else if (phase === 14) {
                    check(launcher.fullscreenPageCount === 1 && launcher.fullscreenSwipeState === 0,
                        "repagination cancels the held swipe")
                    events.mouseRelease(launcher.contentItem, 96, 10, Qt.LeftButton, Qt.NoModifier, 5)
                } else if (phase === 15) {
                    check(!launcher.fullscreenSwipeSuppressClick, "the next click must work after repagination")
                    console.log("SELECTION_SURFACES_PASS")
                    Qt.quit()
                }
                phase++
            } catch (error) {
                console.log("FAIL " + error)
                Qt.quit()
            }
        }
    }
    Timer { interval: 6000; running: true; onTriggered: { console.log("FAIL timeout"); Qt.quit() } }
}
