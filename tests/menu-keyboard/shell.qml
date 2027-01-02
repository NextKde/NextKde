import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Real keys and clicks in a private KWin; tests/support/fake_input.py replays INPUT lines.
ShellRoot {
    id: test

    property int step: -1
    property int ticks: 0
    property var actions: []
    function check(ok, text) { if (!ok) throw new Error(text) }
    // Mapped, and the compositor gave it the keyboard.
    function ready() { return menu.visible && menu.contentItem.Window.active }
    function chosen() { return menu.page.items[menu.currentIndex]?.label ?? "" }
    // Check actual delegate geometry: a correct index alone can be off screen.
    function selectedVisible(item) {
        if (item.current === true && item.keyboardLeads === true) {
            const y = item.mapToItem(menu.contentItem, 0, 0).y
            return y >= 0 && y + item.height <= menu.contentItem.height
        }
        for (const child of item.children)
            if (selectedVisible(child)) return true
        return false
    }
    function elided(item) { return item.truncated === true || item.children.some(elided) }
    function labels() { return menu.page.items.map(item => item.label ?? "-").join() }

    // `input` runs once the step before it has settled; `until` says when it has.
    readonly property string open: "move 200 30 click right"
    readonly property var steps: [
        { input: open, until: () => ready() && chosen() === "" },
        { input: "key escape", until: () => !menu.visible },

        // Separators and disabled rows are skipped, and both ends wrap around.
        { input: open, until: () => ready() },
        { input: "key down", until: () => chosen() === "One" },
        { input: "key down", until: () => chosen() === "Two" },
        { input: "key down key down", until: () => chosen() === "Last" },
        { input: "key down", until: () => chosen() === "One" },
        { input: "key up", until: () => chosen() === "Last" },
        { input: "key home", until: () => chosen() === "One" },
        { input: "key end", until: () => chosen() === "Last" },
        { input: "key enter", until: () => !menu.visible && actions.join() === "last" },

        // Right enters a submenu, Left returns to the row that opened it.
        { input: open, until: () => ready() && chosen() === "" },
        { input: "key down key right", until: () => chosen() === "One" && menu.atRoot },
        { input: "key down key down key right", until: () => !menu.atRoot && chosen() === "Child A" },
        { input: "key left", until: () => menu.atRoot && chosen() === "More" },
        { input: "key enter key down key space", until: () => !menu.visible && actions.join() === "last,b" },

        // The menu keeps its row when its application replaces the entries.
        { input: open, until: () => ready() },
        { input: "key down key down", until: () => chosen() === "Two" },
        { run: () => menu.replaceItems([{ id: 9, label: "New", cmd: "new" }].concat(entries)),
          until: () => labels().startsWith("New") && chosen() === "Two" },

        // The pointer takes over once it moves, and gives way to the next key.
        { input: "move 60 30 move 60 70 move 60 140 move 60 150", until: () => !menu.keyboardLeads && chosen() === "Two" },
        { input: "key down", until: () => menu.keyboardLeads && chosen() === "More" },
        { input: "move 62 152 click left", until: () => !menu.visible && actions.join() === "last,b,two" },

        // Returning and refreshing both rebuild a scrollable parent page.
        { run: () => menu.menuMaxHeightOverride = 100, until: () => menu.menuMaxHeight === 100 },
        { input: open, until: () => ready() },
        { input: "key end key up", until: () => chosen() === "More" && selectedVisible(menu.contentItem) },
        { input: "key right", until: () => chosen() === "Child A" && menu.displayedPage === menu.page },
        { input: "key left", until: () => chosen() === "More" && selectedVisible(menu.contentItem) },
        { run: () => menu.replaceItems([{ id: 9, label: "New" }].concat(entries)),
          until: () => menu.currentIndex === 5 && selectedVisible(menu.contentItem) },
        { run: () => menu.replaceItems([{ id: 4, label: "More", enabled: false }]),
          until: () => menu.currentIndex === -1 && menu.width === 240 },

        // A long label widens the menu, up to a limit.
        { run: () => menu.replaceItems([{ id: 4, label: "Move Current Line Down in Selection", children: [{ label: "A" }] }]),
          until: () => menu.width > 240 && menu.width < menu.menuMaxWidth && !elided(menu.contentItem) },
        { run: () => menu.replaceItems([{ id: 4, label: "Move Current Line Down ".repeat(9) }]),
          until: () => menu.width === menu.menuMaxWidth && elided(menu.contentItem) },
        { input: "key escape", until: () => !menu.visible },

        // A press elsewhere dismisses it, and the next one starts afresh.
        { input: open, until: () => ready() },
        { input: "move 900 700 click left", until: () => !menu.visible },
        { input: open, until: () => ready() && chosen() === "" },
        { input: "key escape", until: () => !menu.visible && actions.join() === "last,b,two" },

        // Adding a Dock separator rebuilds the delegate that owns the open menu.
        { run: () => ConfigService.setDockItems([
            { type: "app", appId: "first.desktop" }, { type: "app", appId: "second.desktop" }]),
          until: () => DockModelService.pinnedItems.length === 2 },
        { input: "move 280 25 click right",
          until: () => DockModelService.activeContextMenu?.contentItem.Window.active },
        { input: "key end key enter", until: () => DockModelService.pinnedItems[1]?.type === "separator"
            && !DockModelService.activeContextMenu }
    ]
    readonly property var entries: [
        { id: 1, label: "One", cmd: "one" }, { separator: true },
        { id: 2, label: "Off", cmd: "off", enabled: false },
        { id: 3, label: "Two", cmd: "two" },
        { id: 4, label: "More", cmd: "more", children: [
            { id: 5, label: "Child A", cmd: "a" }, { id: 6, label: "Child B", cmd: "b" }] },
        { id: 7, label: "Last", cmd: "last" }]

    // Never takes the keyboard itself, like the Dock.
    PanelWindow {
        anchors { top: true; left: true }
        implicitWidth: 400
        implicitHeight: 60
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: { menu.setItems(test.entries); menu.show() }
        }
        Item { id: anchor; x: 20; y: 10; width: 40; height: 40 }
        Row {
            x: 260
            Repeater {
                model: DockModelService.pinnedItems
                DockIcon {
                    required property var modelData
                    isPinnedItem: true
                    appId: modelData.appId ?? ""
                    visible: modelData.type === "app"
                }
            }
        }
        ContextMenu {
            id: menu
            anchorItem: anchor
            placeBelow: true
            onAction: cmd => test.actions = test.actions.concat(cmd)
        }
    }

    Timer {
        interval: 50; running: true; repeat: true
        onTriggered: {
            try {
                const current = test.steps[test.step]
                if (current && !current.until()) {
                    test.check(++test.ticks < 100, "step " + test.step + " (" + (current.input ?? "run")
                        + ") did not settle: visible " + menu.visible + ", rows " + test.labels()
                        + ", chosen '" + test.chosen() + "', actions " + test.actions.join())
                    return
                }
                test.ticks = 0
                const next = test.steps[++test.step]
                if (!next) {
                    console.log("MENU_KEYBOARD_PASS")
                    Qt.quit()
                } else if (next.run) {
                    next.run()
                } else {
                    console.log("INPUT " + next.input)
                }
            } catch (error) {
                console.error("MENU_KEYBOARD_FAIL", error)
                Qt.exit(1)
            }
        }
    }
}
