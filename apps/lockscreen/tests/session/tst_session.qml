import QtQuick
import QtTest
import org.kde.plasma.private.sessions
import "../../contents/lockscreen" as Lock

// KDE's own question is not visible on a locked screen, so the menu asks and
// then tells KDE not to.
TestCase {
    name: "LockSession"
    when: windowShown
    width: 800
    height: 600
    visible: true

    Component { id: component; Lock.SessionMenu { width: 800; height: 600 } }
    property var menu: null
    property var sessions: null

    function init() {
        menu = createTemporaryObject(component, this)
        sessions = Array.from(menu.data).find(item => item.calls !== undefined)
        open()
    }
    function open() {
        menu.open = true
        const card = entries()[0].parent.parent
        tryCompare(card, "opacity", 1)
        tryCompare(card, "scale", 1)
    }
    function entries(item = menu) {
        return Array.from(item.children).reduce((found, child) =>
            found.concat(child.needsConfirmation === undefined ? entries(child) : [child]), [])
    }
    function shownText(entry) { return Array.from(entry.children).find(item => item.text).text }

    function test_actions_data() {
        return [
            { tag: "switch user", index: 0, call: "switchUser" },
            { tag: "sleep", index: 1, call: "suspend" },
            { tag: "hibernate", index: 2, call: "hibernate" },
            { tag: "log out", index: 3, call: "logout:" + SessionManagement.Skip, asks: true },
            { tag: "restart", index: 4, call: "reboot:" + SessionManagement.Skip, asks: true },
            { tag: "shut down", index: 5, call: "shutdown:" + SessionManagement.Skip, asks: true }
        ]
    }
    function test_actions(data) {
        const entry = entries()[data.index]
        const label = entry.label
        compare(shownText(entry), label)
        mouseClick(entry)
        if (data.asks) {
            compare(sessions.calls, [])
            verify(menu.open)
            compare(shownText(entry), label + "?")
            mouseClick(entry)
        }
        compare(sessions.calls, [data.call])
        verify(!menu.open)
    }

    function test_question_is_dropped() {
        const [, , , logout, reboot] = entries()
        mouseClick(logout)
        mouseClick(reboot)
        verify(!logout.asking && reboot.asking)
        // A menu that was closed starts over.
        menu.close()
        open()
        verify(!reboot.asking)
        mouseClick(reboot)
        compare(sessions.calls, [])
    }
}
