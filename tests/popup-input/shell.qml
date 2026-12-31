import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.bar
import qs.desktop.modules.common

// Real keys and clicks in a private KWin; tests/support/fake_input.py replays INPUT lines.
ShellRoot {
    id: test

    property int step: -1
    property int ticks: 0
    property int settled: 0
    property var actions: []
    readonly property var panels: [network, battery, traffic, bluetooth]
    function check(ok, text) { if (!ok) throw new Error(text) }
    // Shown, and the compositor gave it the keyboard.
    function focused(popup) { return popup.visible && popup.contentItem.Window.active }

    readonly property var steps: {
        const steps = [
            { input: "move 160 30 click left", until: () => focused(dashboard) },
            { input: "move 160 160 click left", until: () => dashboard.visible && dashboard.requestedOpen },
            { input: "move 1500 900 click left", until: () => !dashboard.visible && !dashboard.requestedOpen },
            { input: "move 160 30 click left", until: () => focused(dashboard) },
            { input: "move 400 30 click left", until: () => !dashboard.visible && !dashboard.requestedOpen },
            { input: "move 60 30 click right", until: () => focused(menu) },
            { input: "move 100 30 click left", until: () => !menu.visible && actions.join() === "one" },
            { input: "move 60 30 click right", until: () => focused(menu) },
            { input: "move 1500 900 click left", until: () => !menu.visible && actions.join() === "one" }
        ]
        panels.forEach((panel, index) => {
            const open = "move " + (260 + index * 200) + " 30 click left"
            // The second opening also proves that Escape left nothing behind,
            // and the third that a press on another application did not either.
            steps.push({ input: open, until: () => focused(panel) },
                { input: "key escape", until: () => !panel.visible && !panel.requestedOpen },
                { input: open, until: () => focused(panel) },
                { input: "move 1500 900 click left", until: () => !panel.visible && !panel.requestedOpen },
                { input: open, until: () => focused(panel) },
                { input: "key escape", until: () => !panel.visible && !panel.requestedOpen })
        })
        return steps
    }

    readonly property var dashboard: Array.from(temperature.data).find(item => item.objectName === "temperature-dashboard")

    // Never takes the keyboard itself, like the Bar and the Dock.
    PanelWindow {
        anchors { top: true; left: true }
        implicitWidth: 1000
        implicitHeight: 60
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        MouseArea {
            x: 40; y: 10; width: 40; height: 40
            acceptedButtons: Qt.RightButton
            onClicked: menu.show()
        }
        Item { id: menuAnchor; x: 40; y: 10; width: 40; height: 40 }
        TemperatureSensorPopups { id: temperature; x: 140; y: 10; width: 40; height: 40 }
        Repeater {
            model: test.panels
            MouseArea {
                required property var modelData
                required property int index
                x: 240 + index * 200; y: 10; width: 40; height: 40
                onClicked: modelData === bluetooth ? modelData.open(this) : modelData.toggle(this)
            }
        }
        ContextMenu {
            id: menu
            anchorItem: menuAnchor
            placeBelow: true
            rootItems: [{ label: "One", cmd: "one" }, { label: "Two", cmd: "two" }]
            onAction: cmd => test.actions = test.actions.concat(cmd)
        }
        NetworkPanel { id: network }
        BatteryPanel { id: battery }
        NetworkTrafficPanel { id: traffic }
        BluetoothPanel { id: bluetooth }
    }

    Timer {
        interval: 50; running: true; repeat: true
        onTriggered: {
            try {
                const current = test.steps[test.step]
                if (current && !current.until()) {
                    test.settled = 0
                    test.check(++test.ticks < 100, "step " + test.step + " (" + current.input
                        + ") did not settle: menu " + menu.visible + ", panels "
                        + test.panels.map(panel => panel.visible + "/" + panel.requestedOpen).join(" ")
                        + ", actions " + test.actions.join())
                    return
                }
                // Act on settled popups, as a user would.
                if (current && ++test.settled < 6)
                    return
                test.settled = test.ticks = 0
                const next = test.steps[++test.step]
                if (next) {
                    console.log("INPUT " + next.input)
                } else {
                    console.log("POPUP_INPUT_PASS")
                    Qt.quit()
                }
            } catch (error) {
                console.error("POPUP_INPUT_FAIL", error)
                Qt.exit(1)
            }
        }
    }
}
