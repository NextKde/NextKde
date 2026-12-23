import QtQuick
import QtTest
import Kos.Test.WifiOffNotice

// The shipping notice, with a stand-in for NetworkService.
Item {
    id: scene
    width: 310
    height: 365

    QtObject {
        id: service
        property bool wifiEnabled: false
        property bool wifiToggleInProgress: false
        property string wifiToggleError: ""
        property var requests: []
        function setWifiEnabled(enabled) {
            requests = requests.concat([enabled])
            wifiToggleInProgress = true
            wifiToggleError = ""
        }
    }

    WifiOffNotice {
        id: notice
        anchors.centerIn: parent
        width: parent.width - 40
        network: service
    }

    TestCase {
        name: "WifiOffNotice"
        when: windowShown

        function init() {
            service.wifiEnabled = false
            service.wifiToggleInProgress = false
            service.wifiToggleError = ""
            service.requests = []
        }

        function test_onlyWhileTheRadioIsOff() {
            compare(notice.visible, true)
            service.wifiEnabled = true
            compare(notice.visible, false)
        }

        function test_turnsTheRadioOnOnce() {
            const button = findChild(notice, "wifi-turn-on")
            mouseClick(button)
            compare(service.requests, [true])
            // The radio takes a moment; a second click must not queue another.
            mouseClick(button)
            compare(service.requests, [true])
        }

        function test_failureIsShownAndCanBeRetried() {
            const button = findChild(notice, "wifi-turn-on")
            const error = findChild(notice, "wifi-turn-on-error")
            compare(error.visible, false)
            mouseClick(button)
            service.wifiToggleInProgress = false
            service.wifiToggleError = "Could not toggle Wi‑Fi. Check NetworkManager"
            compare(error.visible, true)
            verify(error.width <= notice.width)
            mouseClick(button)
            compare(service.requests, [true, true])
            compare(error.visible, false)
        }
    }
}
