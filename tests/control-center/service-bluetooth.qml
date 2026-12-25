import QtQuick
import Quickshell
import qs.desktop.modules.bar
import "desktop/modules/bar/controlcenter" as Parts

// Connecting takes up to a minute and fails when the device is off. The row
// has to say both.
ShellRoot {
    id: test
    property int step: 0
    property int ticks: 0
    readonly property var service: ControlCenterService
    function check(condition, message) {
        if (!condition)
            throw new Error(message)
    }
    function all(item, matches) {
        let found = matches(item) ? [item] : []
        for (const child of item.children || [])
            found = found.concat(all(child, matches))
        return found
    }
    function statuses() {
        return all(page, item => item.objectName === "bluetoothDeviceStatus").map(item => item.text)
    }
    function expect(first, second) {
        const shown = statuses()
        check(shown[0] === first && shown[1] === second, "unexpected status " + JSON.stringify(shown))
    }

    FloatingWindow {
        visible: true
        implicitWidth: 296
        implicitHeight: 340
        Parts.BluetoothPage { id: page; service: ControlCenterService; width: 296; height: 340 }
    }
    Timer {
        interval: 50
        running: true
        repeat: true
        onTriggered: {
            try {
                if (++test.ticks > 200)
                    throw new Error("timeout at step " + test.step)
                const devices = service.bluetoothDevices
                switch (test.step) {
                case 0:
                    if (statuses().length < 2)
                        return
                    service.notePanelOpen(true)
                    expect("Not connected", "Not connected")
                    service.setBluetoothDeviceConnected(devices[0], true)
                    expect("Connecting…", "Not connected")
                    break
                case 1:
                    if (service.bluetoothDeviceChangeInProgress || service.bluetoothDevicesRefreshInProgress)
                        return
                    expect("Could not connect. Is it on and nearby?", "Not connected")
                    service.setBluetoothDeviceConnected(devices[1], true)
                    expect("Not connected", "Connecting…")
                    break
                case 2:
                    if (service.bluetoothDeviceChangeInProgress || service.bluetoothDevicesRefreshInProgress)
                        return
                    expect("Not connected", "Connected")
                    service.setBluetoothDeviceConnected(devices[0], true)
                    break
                case 3:
                    if (service.bluetoothDeviceChangeInProgress || service.bluetoothDevicesRefreshInProgress)
                        return
                    check(service.bluetoothDeviceFailed(devices[0]), "the second attempt fails too")
                    // It was switched on meanwhile and connected by itself.
                    check(!service.bluetoothDeviceFailed(Object.assign({}, devices[0], { connected: true })),
                          "a device that got there is not reported as failed")
                    service.notePanelOpen(false)
                    expect("Not connected", "Connected")
                    console.log("CONTROL_CENTER_SERVICE_PASS Bluetooth rows say what happens")
                    Qt.quit()
                    break
                }
                test.step++
            } catch (error) {
                console.error("FAIL step=" + test.step + " " + error)
                Qt.quit()
            }
        }
    }
}
