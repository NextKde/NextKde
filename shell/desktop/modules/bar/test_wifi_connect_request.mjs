// NetworkService.connectWifi with the platform replaced: what a click on a
// scanned network sends.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("./NetworkService.qml", import.meta.url), "utf8")
const start = source.indexOf("    function connectWifi(")
const end = source.indexOf("    function connectEnterpriseWifi(", start)
assert.ok(start >= 0 && end > start)

const sent = []
const context = vm.createContext({
    wifiAvailable: true, wifiEnabled: true, wifiDisconnectInProgress: false,
    wifiConnectInProgress: false, wifiConnectSsid: "", wifiConnectError: "",
    wifiDeviceName: "wlan0",
    nearbyWifi: [
        { ssid: "Plain", keyManagement: "" },
        { ssid: "Cafe", keyManagement: "owe" },
        { ssid: "Old daemon" },
    ],
    PlatformClient: { request: (operation, payload) => sent.push({ operation, ...payload }) },
})
vm.runInContext(source.slice(start, end), context)

function connect(ssid) {
    context.wifiConnectInProgress = false
    assert.equal(context.connectWifi(ssid, "", ""), true)
    return sent.at(-1)
}
assert.deepEqual(connect("Cafe"), { operation: "network.connect", ssid: "Cafe", password: "",
    savedProfileUuid: "", device: "wlan0", keyManagement: "owe" })
assert.equal(connect("Plain").keyManagement, "")
assert.equal(connect("Old daemon").keyManagement, "")
assert.equal(connect("Not in the list").keyManagement, "")
console.log("Wi-Fi connect request: passed")
