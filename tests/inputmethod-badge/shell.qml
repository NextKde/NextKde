import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import "shared/qml/i18n"
import qs.desktop.modules.inputmethod
import qs.desktop.modules.platform

// The input method button with the stand-in daemon of run.py: what it shows, that
// a click switches, and that the menu Fcitx sends for one of the entries is shown.
ShellRoot {
    id: test

    property int step: -1
    property int ticks: 0

    TestEvent { id: input }
    PanelWindow {
        anchors { top: true; left: true }
        implicitWidth: 600
        implicitHeight: 44
        color: "transparent"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        InputMethodStatus { id: button; x: 304; y: 10 }
    }

    function texts(item) {
        return (item.visible && item.elide !== undefined && item.text ? [item] : [])
            .concat(...Array.from(item.children).map(texts))
    }
    readonly property var popup: Array.from(button.data).find(item => item.grabFocus === true)
    readonly property var entries: popup.visible ? texts(popup.contentItem).map(entry => entry.text) : []
    function choose(text) {
        const entry = texts(popup.contentItem).find(entry => entry.text === text).parent
        input.mouseClick(entry, entry.width / 2, entry.height / 2, Qt.LeftButton, Qt.NoModifier, 0)
    }

    // `input` or `run` starts a step; `until` says when it is done.
    readonly property var steps: [
        { run: () => I18n.language = "en", until: () => button.displayLabel === "EN" },
        { run: () => I18n.language = "zh-CN", until: () => button.displayLabel === "英" },
        { input: "move 316 22 click left", until: () => button.displayLabel === "中" },
        { input: "move 316 22 click right", until: () => entries.includes("朙月拼音") && entries.includes("中州韵 · 朙月拼音") },
        { run: () => choose("朙月拼音"), until: () => entries.includes("重新部署") && !entries.includes("半角") && button.menuOpen },
        { run: () => choose("重新部署"), until: () => !button.menuOpen },
        // The next time the menu starts with its own entries again.
        { input: "move 316 22 click right", until: () => entries.includes("半角") && !entries.includes("重新部署") },
        { run: () => choose("半角"), until: () => !button.menuOpen }
    ]

    Timer {
        interval: 50; running: PlatformClient.connected; repeat: true
        onTriggered: {
            try {
                const current = test.steps[test.step]
                if (current && !current.until()) {
                    if (++test.ticks < 80)
                        return
                    throw new Error("step " + test.step + " did not settle: " + button.displayLabel
                        + ", open " + button.menuOpen + ", " + test.entries.join(", "))
                }
                test.ticks = 0
                const next = test.steps[++test.step]
                if (!next) {
                    console.log("INPUT_METHOD_BADGE_PASS")
                    Qt.quit()
                    return
                }
                if (next.run)
                    next.run()
                else
                    console.log("INPUT " + next.input)
            } catch (error) {
                console.error("INPUT_METHOD_BADGE_FAIL", error)
                Qt.exit(1)
            }
        }
    }
}
