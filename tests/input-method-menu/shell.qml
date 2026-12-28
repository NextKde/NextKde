import QtQuick
import Quickshell
import Quickshell.Wayland
import "shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.inputmethod

// The menu of the input method button is as wide as its longest entry in every
// language, and stops growing at a limit.
ShellRoot {
    id: test

    property int step: -1
    property int ticks: 0
    // The other popup of the button is its tooltip.
    readonly property var popup: Array.from(button.data).find(item => item.grabFocus === true)
    function property(label) { return { id: "/Fcitx/" + label, label, shortText: "", icon: "" } }
    function texts(item) {
        return (item.elide !== undefined && item.visible && item.text ? [item] : [])
            .concat(...Array.from(item.children).map(texts))
    }
    function shown(first) {
        const entries = texts(popup.contentItem)
        return popup.visible && popup.width === popup.implicitWidth && entries.length > 3
            && entries.some(entry => entry.text.startsWith(first))
    }
    // Nothing is shortened, and the longest entry ends inside the menu.
    function fits() {
        return texts(popup.contentItem).every(entry => !entry.truncated
            && entry.mapToItem(popup.contentItem, 0, 0).x + entry.implicitWidth <= popup.width - 8)
    }

    // `input` or `run` starts a step; `until` says when it is done.
    readonly property var steps: [
        { input: "move 316 22 click right", until: () => shown("Reload Input Method") && fits() && popup.width > 200 },
        { run: () => I18n.language = "pt-BR", until: () => shown("Recarregar") && fits() && popup.width > 200 },
        { run: () => I18n.language = "zh-CN", until: () => shown("重新加载") && fits() && popup.width === 200 },

        // Entries of the input method itself.
        { run: () => InputMethodService.properties = [property("Full width characters and punctuation"), property("B")],
          until: () => shown("Full width") && fits() && popup.width > 200 },
        { run: () => InputMethodService.properties = [property("Full width ".repeat(20)), property("B")],
          until: () => shown("Full width") && !fits() && popup.width === 480 }
    ]

    PanelWindow {
        anchors { top: true; left: true }
        implicitWidth: 600
        implicitHeight: 44
        color: "transparent"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        InputMethodStatus { id: button; x: 304; y: 10 }
    }

    Timer {
        interval: 50; running: true; repeat: true
        onTriggered: {
            try {
                const current = test.steps[test.step]
                if (current && !current.until()) {
                    if (++test.ticks < 100)
                        return
                    throw new Error("step " + test.step + " did not settle: open " + button.menuOpen + ", visible " + test.popup.visible
                        + ", width " + test.popup.width + ", " + test.texts(test.popup.contentItem)
                            .map(entry => entry.text + " " + Math.ceil(entry.implicitWidth)).join(", "))
                }
                test.ticks = 0
                const next = test.steps[++test.step]
                if (!next) {
                    console.log("INPUT_METHOD_MENU_PASS")
                    Qt.quit()
                } else if (next.run) {
                    next.run()
                } else {
                    console.log("INPUT " + next.input)
                }
            } catch (error) {
                console.error("INPUT_METHOD_MENU_FAIL", error)
                Qt.exit(1)
            }
        }
    }
}
