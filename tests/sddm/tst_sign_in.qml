import QtQuick
import QtTest

// The sign-in screen with what SDDM puts into its context.
Item {
    id: greeter
    width: 1200
    height: 800

    property var logins: []
    property QtObject sddm: QtObject {
        signal loginFailed()
        function login(user, password, session) {
            greeter.logins = greeter.logins.concat([[user, password, session]])
        }
        function reboot() {}
        function powerOff() {}
    }
    property ListModel userModel: ListModel {
        // SDDM's model is no ListModel and has no such function.
        readonly property var get: undefined
        property int lastIndex: 1
        ListElement { name: "alice"; realName: "Alice Example"; icon: "file:///faces/alice.face.icon"; needsPassword: true }
        ListElement { name: "bob"; realName: ""; icon: ""; needsPassword: true }
        ListElement { name: "guest"; realName: "Guest"; icon: ""; needsPassword: false }
    }
    property ListModel sessionModel: ListModel {
        property int lastIndex: 0
        ListElement { name: "KOS" }
    }
    property var config: ({})

    Loader {
        id: theme
        anchors.fill: parent
        source: "../../apps/sddm/Main.qml"
    }

    TestCase {
        when: windowShown

        function find(item, test) {
            if (test(item))
                return item
            for (let i = 0; i < item.children.length; ++i) {
                const found = find(item.children[i], test)
                if (found)
                    return found
            }
            return null
        }
        function label(text) { return find(theme.item, item => item.text === text && item.visible) }
        function field() { return find(theme.item, item => item.echoMode === TextInput.Password) }

        function init() {
            greeter.logins = []
            field().text = ""
        }

        function test_1_last_user_signs_in() {
            compare(theme.status, Loader.Ready)
            verify(field().activeFocus, "typing starts right away")
            keyClick(Qt.Key_Return)
            compare(greeter.logins.length, 0, "not without a password")
            keyClick(Qt.Key_X)
            keyClick(Qt.Key_Return)
            compare(greeter.logins, [["bob", "x", 0]])
        }

        function test_2_another_user_can_be_picked() {
            const alice = label("Alice Example")
            verify(alice, "the full name is shown")
            verify(label("bob"), "or the account name")
            verify(find(theme.item, item => String(item.source) === "file:///faces/alice.face.icon"),
                "SDDM hands over the picture as a URL")
            mouseClick(alice)
            keyClick(Qt.Key_Y)
            keyClick(Qt.Key_Return)
            compare(greeter.logins, [["alice", "y", 0]])
        }

        function test_3_no_password_needed() {
            mouseClick(label("Guest"))
            keyClick(Qt.Key_Return)
            compare(greeter.logins, [["guest", "", 0]])
        }

        function test_4_failure_clears_the_field() {
            field().text = "wrong"
            greeter.sddm.loginFailed()
            compare(field().text, "")
        }
    }
}
