import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.dock

// While the Dock is edited, its "+ Widgets" button lies inside the Dock on
// every screen edge and leaves the launcher icon free.
ShellRoot {
    id: test

    property int step: -1
    property int ticks: 0
    readonly property var positions: ["bottom", "left", "right"]
    readonly property string position: positions[Math.max(0, step)] ?? ""

    function find(item, matches) {
        if (matches(item))
            return item
        for (const child of item.children) {
            const found = find(child, matches)
            if (found)
                return found
        }
        return null
    }
    // Icons are turned on a side Dock, so ask for the bounds.
    function rect(item) {
        return item.mapToItem(dock.item.contentItem, Qt.rect(0, 0, item.width, item.height))
    }
    // "" once the button of this edge is in place.
    function problem() {
        const container = dock.item && dock.item.visible
            ? find(dock.item.contentItem, item => item.editMode !== undefined && item.infoExpanded !== undefined) : null
        const icon = container && find(container, item => String(item).startsWith("DockIcon"))
        if (!icon)
            return "no Dock"
        container.editMode = true
        const button = find(container, item => item.objectName === "dock-widgets-button")
        const [b, surface, launcher] = [button, container, icon].map(rect)
        const place = [b, surface, launcher].map(r => [r.x, r.y, r.width, r.height].map(Math.round)).join(" ")
        if (!button.visible)
            return "no button"
        if (b.x < surface.x || b.y < surface.y || b.x + b.width > surface.x + surface.width
                || b.y + b.height > surface.y + surface.height)
            return "the button leaves the Dock: " + place
        if (b.x < launcher.x + launcher.width && launcher.x < b.x + b.width
                && b.y < launcher.y + launcher.height && launcher.y < b.y + b.height)
            return "the button covers the launcher: " + place
        return ""
    }

    Component.onCompleted: StartupReveal.finish()
    LazyLoader {
        id: dock
        active: test.step >= 0 && ConfigService.position === test.position
        DockWindow {
            screen: ScreenLifecycle.activeScreen
            position: test.position
        }
    }

    Timer {
        interval: 50; running: true; repeat: true
        onTriggered: {
            // Look for a while, because the Dock grows while its cards load.
            const fault = test.step < 0 ? "" : test.problem()
            if (test.step >= 0 && ++test.ticks < (fault ? 100 : 20))
                return
            test.ticks = 0
            if (!fault && ++test.step < test.positions.length) {
                ConfigService.position = test.position
                return
            }
            running = false
            if (fault)
                console.error("DOCK_EDIT_FAIL " + test.position + ": " + fault)
            else
                console.log("DOCK_EDIT_PASS")
            Qt.exit(fault ? 1 : 0)
        }
    }
}
