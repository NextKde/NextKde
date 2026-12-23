import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.platform
import qs.desktop.modules.quicksearch

ShellRoot {
    id: test
    readonly property string term: Quickshell.env("SEARCH_TEST_QUERY")
    property int stage: 0
    property var field: null
    property bool pending: false
    property bool released: false
    QuickSearchWindow {
        id: search
        open: true
        mode: "all"
        onModeRequested: modeName => mode = modeName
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
                    // No controller listens for closeRequested in this fixture,
                    // so all three actions target the same selection.
                    events.keyClick(Qt.Key_Return, Qt.NoModifier, 0)
                    events.keyClick(Qt.Key_Return, Qt.ControlModifier, 0)
                    events.keyClick(Qt.Key_Return, Qt.AltModifier, 0)
                    search.open = false
                    search.mode = "clipboard"
                    search.open = true
                    search.query = "private-clip-fixture"
                    break
                case 5:
                    if (!search.resultCount) return
                    check(search.results.every(item => item.kind === "clipboard"), "file in clipboard")
                    search.mode = "all"
                    break
                case 6:
                    check(search.query === "", "private clipboard query retained")
                    check(!search.results.some(item => item.kind === "clipboard"), "clipboard in global results")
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
