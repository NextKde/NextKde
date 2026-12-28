import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.applauncher

// input_fixture.py sends the INPUT commands to a private KWin. Keep the real
// folder delegate, application actions and popup, but never start a process.
ShellRoot {
    id: test
    AppLauncherWindow { id: launcher; outputAvailable: true }

    property int step: 0
    property int ticks: 0
    property var tile: null
    property int rightClicks: 0
    property int rightHolds: 0
    property var launches: []
    readonly property var menu: ContextMenuCoordinator.activeMenu
    readonly property var apps: [
        { id: "fixture-a.desktop", name: "Alpha", icon: "", execute: () => test.launches.push("Alpha") },
        { id: "fixture-b.desktop", name: "Beta", icon: "", execute: () => test.launches.push("Beta") }
    ]

    function findTile(item) {
        if (item.objectName === "launcher-folder-app-input" && item.parent.modelData.id === apps[1].id)
            return item
        for (const child of item.children) {
            const match = findTile(child)
            if (match) return match
        }
        return null
    }
    function input(command) {
        const center = tile.mapToItem(launcher.contentItem, tile.width / 2, tile.height / 2)
        console.log("INPUT move " + (center.x + launcher.margins.left)
            + " " + (center.y + launcher.margins.top) + " " + command)
    }
    function check(ok, message) {
        if (!ok) throw new Error(message)
    }

    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            try {
                test.check(++test.ticks < 160, "timeout at step " + test.step)
                switch (test.step) {
                case 0:
                    AppLauncherService.dockWidth = 600
                    AppLauncherService.dockHeight = 60
                    launcher.applications = test.apps
                    launcher.applicationsDirty = false
                    launcher.open = true
                    break
                case 1:
                    if (!JSON.parse(launcher.inspectGlass()).settledOpen) return
                    launcher.showFolder({id: "fixture", name: "Folder", apps: test.apps}, null)
                    break
                case 2:
                    if (launcher.folderBlurProgress < 1) return
                    test.tile = test.findTile(launcher.contentItem)
                    if (!test.tile) return
                    test.tile.clicked.connect(mouse => {
                        if (mouse.button === Qt.RightButton) test.rightClicks++
                    })
                    test.tile.pressAndHold.connect(mouse => {
                        if (mouse.button === Qt.RightButton) test.rightHolds++
                    })
                    test.input("click right")
                    break
                case 3:
                    if (!test.menu?.visible) return
                    test.check(test.menu.application.id === test.apps[1].id, "menu opened for the wrong app")
                    test.check(test.menu.anchorItem === test.tile.parent, "menu anchored to the wrong tile")
                    test.check(test.menu.rootItems.some(item => item.cmd === "open"), "missing Open action")
                    test.check(!launcher.folderEditMode && !test.launches.length, "right click launched or edited")
                    launcher.dismissApplicationMenu()
                    break
                case 4:
                    if (test.menu) return
                    test.input("down right")
                    break
                case 5:
                    if (!test.rightHolds) return
                    test.check(!launcher.folderEditMode, "holding the right button entered edit mode")
                    console.log("INPUT up right")
                    break
                case 6:
                    if (test.tile.pressed) return
                    launcher.dismissApplicationMenu()
                    break
                case 7:
                    if (test.menu) return
                    test.input("down left")
                    break
                case 8:
                    if (!launcher.folderEditMode) return
                    console.log("INPUT up left")
                    break
                case 9:
                    if (test.tile.pressed) return
                    test.rightClicks = 0
                    test.input("click right")
                    break
                case 10:
                    // Wait for delivery before asserting that the click did nothing.
                    if (!test.rightClicks) return
                    test.check(launcher.folderEditMode && !test.menu && !test.launches.length,
                               "editing must suppress the menu and launch")
                    launcher.folderEditMode = false
                    test.input("click left")
                    break
                case 11:
                    if (!test.launches.length) return
                    test.check(test.launches.join() === "Beta" && !test.menu, "left click must launch only Beta")
                    console.log("FOLDER_APP_INPUT_PASS")
                    Qt.quit()
                    return
                }
                test.step++
                test.ticks = 0
            } catch (error) {
                console.error("FOLDER_APP_INPUT_FAIL", test.step, error)
                Qt.exit(1)
            }
        }
    }
}
