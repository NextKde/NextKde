import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.inputmethod
import qs.desktop.modules.platform
import qs.desktop.modules.quicksearch

ShellRoot {
    id: test
    readonly property string term: Quickshell.env("SEARCH_TEST_QUERY")
    property int stage: 0
    property var field: null
    property bool pending: false
    property bool released: false
    property int closes: 0
    // The desktop keeps this surface mapped even when there are no candidates.
    InputMethodPopup { id: inputPanel }
    QuickSearch { id: controller }
    Window {
        id: editor
        title: "Quick Search focus target"
        TextInput { id: document; focus: true }
    }
    QuickSearchWindow {
        id: search
        open: true
        mode: "all"
        onModeRequested: modeName => mode = modeName
        onCloseRequested: test.closes++
        TestEvent { id: events }
    }
    function findField(item) {
        if (item.objectName === "quicksearch-input") return item
        for (const child of item.children || []) {
            const found = findField(child)
            if (found) return found
        }
        return null
    }
    function check(ok, message) {
        if (!ok) throw new Error(message)
    }
    function checkFile() {
        const result = search.results[0]
        check(result?.kind === "file" && result.title === term + ".pdf"
            && result.path === Quickshell.env("SEARCH_TEST_PATH"), "wrong file " + JSON.stringify(result))
    }
    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            try {
                switch (test.stage) {
                case 0:
                    if (!PlatformClient.supports("file.search") || !search.visible) return
                    check(search.WlrLayershell.namespace === "on-screen-display"
                        && search.exclusionMode === ExclusionMode.Ignore, "search lost its special window role")
                    test.field = findField(search.contentItem)
                    check(!!test.field, "missing search field")
                    search.query = "old-fixture"
                    break
                case 1:
                    if (!test.pending) {
                        PlatformClient.request("test.pending", {}, reply => test.pending = reply.result.pending)
                        return
                    }
                    search.query = test.term
                    break
                case 2:
                    if (!search.resultCount) return
                    checkFile()
                    PlatformClient.request("test.release", {}, reply => test.released = reply.result.released)
                    break
                case 3:
                    if (!test.released) return
                    checkFile()
                    test.field.forceActiveFocus()
                    events.keyClick(Qt.Key_2, Qt.ControlModifier, 0)
                    break
                case 4:
                    check(search.mode === "file", "Ctrl+2 did not select files")
                    check(search.query === test.term && test.field.text === test.term, "switch cleared query")
                    if (!search.resultCount) return
                    checkFile()
                    const file = search.results[0]
                    check(file.subtitle === "/fixture/工作 #1" && file.detail.includes("2024-"),
                        "missing path or date")
                    search.moveSelection(1)
                    search.fileResults = [Object.assign({}, file, { title: "New result", path: "/fixture/new.pdf",
                        score: 945})].concat(search.fileResults)
                    check(search.selectedIndex === 1 && search.results[1].path === file.path,
                        "late results displaced keyboard selection")
                    test.field.forceActiveFocus()
                    events.keyClick(Qt.Key_Return, Qt.NoModifier, 0)
                    break
                case 5:
                    if (search.actionPending) return
                    check(test.closes === 1, "open was not acknowledged")
                    events.keyClick(Qt.Key_Return, Qt.ControlModifier, 0)
                    break
                case 6:
                    if (search.actionPending) return
                    check(test.closes === 2, "reveal was not acknowledged")
                    events.keyClick(Qt.Key_Return, Qt.AltModifier, 0)
                    break
                case 7:
                    if (search.actionPending) return
                    check(test.closes === 3, "properties were not acknowledged")
                    PlatformClient.request("test.fail-action", {}, () => search.activateSelection(false, false))
                    break
                case 8:
                    if (!search.actionError) return
                    check(test.closes === 3 && search.query === test.term, "failed action dismissed the search")
                    search.query = "scope-fixture"
                    break
                case 9:
                    if (search.searching) return
                    check(search.limited && !search.watching, "index warnings were discarded")
                    search.open = false
                    search.mode = "clipboard"
                    search.open = true
                    search.query = "private-clip-fixture"
                    break
                case 10:
                    if (!search.resultCount) return
                    check(search.results.every(item => item.kind === "clipboard"), "file in clipboard")
                    search.mode = "all"
                    break
                case 11:
                    check(search.query === "", "private clipboard query retained")
                    check(!search.results.some(item => item.kind === "clipboard"), "clipboard in global results")
                    PlatformClient.request("test.legacy", {}, () => PlatformClient.probeCapabilities())
                    break
                case 12:
                    if (!PlatformClient.capabilityProbeComplete || !search.searchUnsupported) return
                    search.query = "legacy-platform-fixture"
                    break
                case 13:
                    if (search.searching) return
                    check(search.unavailable && search.fileResults.length === 0,
                        "older platform did not degrade cleanly")
                    check(search.includesApps, "older platform disabled app search")
                    search.open = false
                    break
                case 14:
                    if (search.visible) return
                    editor.showFullScreen()
                    break
                case 15:
                    if (!editor.active || editor.visibility !== Window.FullScreen) return
                    controller.toggle("all")
                    break
                case 16:
                    if (editor.active) return
                    check(controller.overlayActive && controller.open, "overlay lost during map")
                    console.log("INPUT key a key escape")
                    break
                case 17:
                    if (controller.overlayActive || !editor.active) return
                    check(!controller.open && !document.text, "search keys leaked to the application")
                    console.log("INPUT key b")
                    break
                case 18:
                    if (!document.text) return
                    check(document.text === "b", "keyboard did not return to the application")
                    controller.toggle("all")
                    break
                case 19:
                    if (editor.active || !controller.open) return
                    console.log("INPUT move 20 20 click left")
                    break
                case 20:
                    if (controller.overlayActive || !editor.active) return
                    controller.show("file")
                    break
                case 21:
                    if (editor.active || !controller.open) return
                    controller.toggle("all")
                    check(!controller.open, "search shortcut failed to dismiss file mode")
                    break
                case 22:
                    if (controller.overlayActive || !editor.active) return
                    check(editor.visibility === Window.FullScreen, "application lost fullscreen")
                    controller.toggle("all")
                    break
                case 23:
                    if (editor.active || !controller.open) return
                    // Place a single candidate inside the search card, then let
                    // KWin dispatch the click across the two Wayland surfaces.
                    PlatformClient.eventReceived("inputmethod.state", {
                        enabled: true, visible: true, lookupVisible: true, cursorIndex: 0,
                        spot: { mode: "absolute", x: editor.width / 2, y: editor.height * 0.16 + 36,
                            width: 1, height: 20, scale: 1 },
                        candidates: [{ label: "1", text: "青岚" }]
                    })
                    break
                case 24: {
                    const panel = Object.values(inputPanel.inspect()).find(p => p.target)
                    if (!panel?.mapped || panel.progress < 1) return
                    const card = panel.card
                    console.log("INPUT move", Math.round(card.x + card.width / 2),
                        Math.round(card.y + card.height / 2), "click left")
                    break
                }
                case 25:
                    check(controller.open && !editor.active, "candidate click dismissed search")
                    if (InputMethodService.visible) return
                    console.log("INPUT key escape")
                    break
                case 26:
                    if (controller.overlayActive || !editor.active) return
                    check(editor.visibility === Window.FullScreen, "candidate selection lost fullscreen")
                    console.log("QUICKSEARCH_PASS")
                    Qt.quit()
                    break
                }
                test.stage++
            } catch (error) {
                console.error("QUICKSEARCH_FAIL", test.stage, error)
                Qt.quit()
            }
        }
    }
    Timer {
        interval: 14000
        running: true
        onTriggered: {
            console.error("QUICKSEARCH_FAIL timeout", test.stage, search.query, search.resultCount)
            Qt.quit()
        }
    }
}
