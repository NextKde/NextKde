// NetworkService.disconnectActiveWifi with the platform replaced: which device
// the Disconnect button in the Wi-Fi list acts on.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("./NetworkService.qml", import.meta.url), "utf8")
const start = source.indexOf("    function disconnectActiveWifi(")
const end = source.indexOf("    function forgetWifiProfile(", start)
assert.ok(start >= 0 && end > start)

function disconnect(state) {
    const sent = []
    const context = vm.createContext({
        wifiDisconnectInProgress: false, wifiDisconnectError: "",
        connectionType: "none", deviceName: "", wifiDeviceName: "", ...state,
        PlatformClient: { request: (operation, payload) => sent.push([operation, payload.device]) },
    })
    vm.runInContext(source.slice(start, end), context)
    assert.equal(context.disconnectActiveWifi(), sent.length > 0)
    return sent
}

assert.deepEqual(disconnect({ connectionType: "wifi", deviceName: "wlan0", wifiDeviceName: "wlan0" }),
    [["network.disconnect", "wlan0"]])
// The cable carries the traffic. The button must reach Wi-Fi and not the cable.
assert.deepEqual(disconnect({ connectionType: "ethernet", deviceName: "enp1", wifiDeviceName: "wlan0" }),
    [["network.disconnect", "wlan0"]])
// With two radios the connected one is the active device.
assert.deepEqual(disconnect({ connectionType: "wifi", deviceName: "wlan1", wifiDeviceName: "wlan0" }),
    [["network.disconnect", "wlan1"]])
assert.deepEqual(disconnect({ connectionType: "ethernet", deviceName: "enp1" }), [])
assert.deepEqual(disconnect({ connectionType: "wifi", deviceName: "wlan0", wifiDeviceName: "wlan0",
    wifiDisconnectInProgress: true }), [])
console.log("Wi-Fi disconnect: passed")
