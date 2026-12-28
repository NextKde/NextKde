import QtQuick
import Quickshell
import qs.desktop.modules.dock

// The window preview opens beside a Dock at the left or right edge, not over
// the icons next to the one it belongs to.
ShellRoot {
    id: test
    readonly property var edges: ["left", "right", "bottom"]
    property int step: 0
    readonly property string edge: edges[step]

    FloatingWindow {
        id: host
        implicitWidth: 800
        implicitHeight: 600
        Item {
            id: dock
            width: test.edge === "bottom" ? host.width : 70
            height: test.edge === "bottom" ? 70 : host.height
            x: test.edge === "right" ? host.width - width : 0
            y: test.edge === "bottom" ? host.height - height : 0
            Item {
                id: icon
                anchors.centerIn: parent
                width: 48
                height: 48
            }
        }
    }
    DockWindowPreview {
        id: preview
        anchorItem: icon
        dockEdge: test.edge
        Item { id: probe }
    }

    function check() {
        const popup = probe.Window.window
        const x = popup.x - icon.Window.window.x
        const y = popup.y - icon.Window.window.y
        const place = edge + ": " + x + "," + y + " " + popup.width + "x" + popup.height
        const clear = edge === "left" ? x >= icon.width
            : edge === "right" ? x + popup.width <= host.width - icon.width
            : y + popup.height <= host.height - icon.height
        console.log("PREVIEW " + place)
        if (!clear)
            throw new Error("the preview covers the Dock, " + place)
        // It is centred on its icon along the Dock.
        const offset = edge === "bottom" ? x + popup.width / 2 - host.width / 2
            : y + popup.height / 2 - host.height / 2
        if (Math.abs(offset) > 1)
            throw new Error("the preview is not beside its icon, " + place)
    }

    Timer {
        interval: 150
        running: true
        repeat: true
        onTriggered: {
            try {
                if (!preview.visible) {
                    preview.setDockPopupVisible(true)
                    return
                }
                test.check()
                preview.dismissDockPopupImmediately()
                if (test.step + 1 < test.edges.length) {
                    ++test.step
                    return
                }
                console.log("DOCK_PREVIEW_SIDE_PASS")
            } catch (error) {
                console.error("FAIL " + error)
            }
            Qt.quit()
        }
    }
}
