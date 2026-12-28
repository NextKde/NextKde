pragma Singleton

import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.platform

// Network presentation model. NetworkManager is an implementation detail of
// kos-platform; no shell surface parses nmcli or starts a child process.
QtObject {
    id: service

    property bool available: false
    property bool networkingEnabled: true
    property bool wifiEnabled: true
    property string connectionType: "none"
    property string deviceState: "unknown"
    property string connectivity: "unknown"
    property string deviceName: ""
    // The wireless interface's ifname, reported by network.refresh
    // independently of which device currently carries connectivity. The
    // ethernet device wins `deviceName` whenever Wi-Fi is idle, so scans
    // must target this name or they never run while a cable is plugged in.
    property string wifiDeviceName: ""
    property string connectionName: ""
    property string ssid: ""
    property int signalStrength: -1
    // The network Wi-Fi is connected to. Unlike `ssid` it is also known while
    // a cable is the active connection.
    property string wifiSsid: ""
    property int wifiSignalStrength: -1
    property string ipv4: ""
    property string macAddress: ""
    property var nearbyWifi: []
    property bool wifiScanInProgress: false
    property int wifiScanRevision: 0
    property bool wifiConnectInProgress: false
    property string wifiConnectSsid: ""
    property string wifiConnectError: ""
    property bool wifiDisconnectInProgress: false
    property string wifiDisconnectError: ""
    property bool wifiForgetInProgress: false
    property string wifiForgetError: ""
    property bool wifiToggleInProgress: false
    property string wifiToggleError: ""
    signal wifiConnectionFinished(string ssid, bool success)
    signal wifiForgetFinished(string ssid, bool success)
    property bool _scanAfterWifiEnable: false
    // Set by refreshWifiNetworks() when no wifi ifname is known yet (the
    // first refresh is still in flight); _applySnapshot drains it once the
    // daemon reports wifiDeviceName.
    property bool _scanPendingDevice: false

    // Live transfer-rate snapshot of the active device, sampled once a second
    // while a device is connected. The tray readout and the Wi-Fi tooltip both
    // consume this; nothing here performs network-management actions.
    signal trafficSampled(string device, real download, real upload)
    property real downloadBytesPerSecond: 0
    property real uploadBytesPerSecond: 0
    property real totalRxBytes: -1
    property real totalTxBytes: -1
    property string _trafficDevice: ""
    property real _previousRx: -1
    property real _previousTx: -1
    property double _previousTimestamp: 0
    property bool _trafficSamplePending: false

    function _applySnapshot(result) {
        available = !!result.available
        networkingEnabled = result.networkingEnabled !== false
        // A radio power change is not instant: NetworkManager can still
        // report the pre-toggle state for a moment after setWifiEnabled()'s
        // own request already resolved. Applying a periodic refresh's stale
        // read here raced that resolution and flipped the toggle back and
        // forth (off -> briefly on -> off again). Trust only the toggle's
        // own response while one is in flight.
        if (!wifiToggleInProgress)
            wifiEnabled = result.wifiEnabled !== false
        connectionType = result.connectionType || "none"
        deviceState = result.deviceState || "unknown"
        connectivity = result.connectivity || "unknown"
        deviceName = result.deviceName || ""
        if (result.wifiDeviceName !== undefined)
            wifiDeviceName = String(result.wifiDeviceName)
        connectionName = result.connectionName || ""
        ssid = result.ssid || ""
        wifiSsid = String(result.wifiSsid ?? ssid)
        wifiSignalStrength = Number(result.wifiSignalStrength ?? -1)
        // network.refresh never carries real ipv4/signalStrength (nmcli's
        // device table has neither); network.details fills them in a moment
        // later via _refreshDetails(). Leaving them alone here avoids
        // clobbering the last known-good value to a placeholder every
        // refreshTimer tick, which made the tooltip/icon flicker empty and
        // resize every few seconds.
        if (deviceState === "connected") {
            if (connectionType !== "wifi")
                signalStrength = -1
            _refreshDetails()
        } else {
            ipv4 = ""
            macAddress = ""
            signalStrength = -1
            resetTraffic("")
        }
        // A scan requested before the first refresh knew the wifi ifname
        // drains here once the snapshot supplies it.
        if (_scanPendingDevice && wifiDeviceName) {
            _scanPendingDevice = false
            refreshWifiNetworks()
        }
    }

    function _refreshDetails() {
        const requestedDevice = deviceName
        if (!requestedDevice)
            return
        PlatformClient.request("network.details", { device: requestedDevice }, function(response) {
            if (!response?.ok || deviceName !== requestedDevice || deviceState !== "connected")
                return
            const result = response.result || ({})
            if (result.connectionName)
                connectionName = String(result.connectionName)
            ipv4 = String(result.ipv4 || "").replace(/\/\d+$/, "")
            macAddress = String(result.macAddress || "")
            if (connectionType === "wifi" && result.ssid)
                ssid = String(result.ssid)
            if (connectionType === "wifi" && result.signalStrength !== undefined)
                signalStrength = Number(result.signalStrength)
        })
    }

    function formatRate(bytesPerSecond) {
        const value = Math.max(0, Number(bytesPerSecond) || 0)
        if (value < 1024)
            return value.toFixed(2) + " B/s"
        if (value < 1024 * 1024)
            return (value / 1024).toFixed(2) + " KB/s"
        if (value < 1024 * 1024 * 1024)
            return (value / (1024 * 1024)).toFixed(2) + " MB/s"
        return (value / (1024 * 1024 * 1024)).toFixed(2) + " GB/s"
    }

    function resetTraffic(device) {
        _trafficDevice = device || ""
        _previousRx = -1
        _previousTx = -1
        _previousTimestamp = 0
        downloadBytesPerSecond = 0
        uploadBytesPerSecond = 0
        totalRxBytes = -1
        totalTxBytes = -1
        _trafficSamplePending = false
    }

    function sampleTraffic() {
        const device = deviceName
        if (deviceState !== "connected" || !device) {
            resetTraffic("")
            return
        }
        if (_trafficDevice !== device)
            resetTraffic(device)
        if (_trafficSamplePending)
            return
        _trafficSamplePending = true
        PlatformClient.request("network.traffic", { device: device }, function(response) {
            if (_trafficDevice !== device)
                return
            _trafficSamplePending = false
            if (deviceName !== device || deviceState !== "connected")
                return
            const result = response?.ok ? response.result || ({}) : ({})
            const rx = Number(result.rxBytes)
            const tx = Number(result.txBytes)
            const now = Date.now()
            if (response?.ok && Number.isFinite(rx) && Number.isFinite(tx)) {
                totalRxBytes = rx
                totalTxBytes = tx
                if (_previousTimestamp > 0 && rx >= _previousRx && tx >= _previousTx) {
                    const seconds = Math.max(0.25, (now - _previousTimestamp) / 1000)
                    downloadBytesPerSecond = (rx - _previousRx) / seconds
                    uploadBytesPerSecond = (tx - _previousTx) / seconds
                    trafficSampled(device, downloadBytesPerSecond, uploadBytesPerSecond)
                }
                _previousRx = rx
                _previousTx = tx
                _previousTimestamp = now
            }
        })
    }

    function refresh() {
        PlatformClient.request("network.refresh", {}, function(response) {
            if (response?.ok)
                _applySnapshot(response.result || ({}))
            else {
                available = false
                connectionType = "none"
                deviceState = "unknown"
            }
        })
    }

    function refreshWifiNetworks() {
        // Scan the wifi interface itself, not whichever device currently
        // carries connectivity: with ethernet plugged in `connectionType`
        // is "ethernet" and `deviceName` the NIC, which is exactly the
        // state where the list must still show nearby APs. If the first
        // refresh has not delivered wifiDeviceName yet, queue the scan.
        const device = wifiDeviceName
        if (!device) {
            _scanPendingDevice = wifiEnabled && !wifiScanInProgress
            return
        }
        _scanPendingDevice = false
        if (wifiScanInProgress || !wifiEnabled)
            return
        wifiScanInProgress = true
        PlatformClient.request("network.scan", { device: device }, function(response) {
            wifiScanInProgress = false
            if (!response?.ok)
                return
            nearbyWifi = Array.isArray(response.result?.networks)
                ? response.result.networks : []
            wifiScanRevision++
        })
    }

    function connectWifi(ssid, password, savedProfileUuid) {
        const target = String(ssid || "").trim()
        // Wi-Fi connections must target the wireless interface, not whichever
        // device currently carries connectivity: with ethernet plugged in
        // `deviceName` is the NIC and ActivateConnection would resolve the
        // wired path, and NM rejects activating a wifi profile on it.
        if (wifiConnectInProgress || !target || !wifiDeviceName)
            return false
        wifiConnectInProgress = true
        wifiConnectSsid = target
        wifiConnectError = ""
        PlatformClient.request("network.connect", { ssid: target, password: String(password || ""),
            savedProfileUuid: String(savedProfileUuid || ""), device: wifiDeviceName }, function(response) {
            const success = !!response?.ok
            wifiConnectInProgress = false
            wifiConnectError = success ? ""
                : I18n.tr("Could not connect. Check the password or network status")
            if (success)
                refresh()
            wifiConnectionFinished(target, success)
        })
        return true
    }

    function connectEnterpriseWifi(ssid, identity, password, eapMethod, anonymousIdentity) {
        const target = String(ssid || "").trim()
        const method = String(eapMethod || "").toLowerCase()
        // Same as connectWifi: the wireless interface, not `deviceName`.
        if (wifiConnectInProgress || !target || !identity || !password || !wifiDeviceName
                || ["peap", "ttls"].indexOf(method) < 0)
            return false
        wifiConnectInProgress = true
        wifiConnectSsid = target
        wifiConnectError = ""
        PlatformClient.request("network.connect-enterprise", { ssid: target, device: wifiDeviceName,
            identity: String(identity), password: String(password), eapMethod: method,
            anonymousIdentity: String(anonymousIdentity || "") }, function(response) {
            const success = !!response?.ok
            wifiConnectInProgress = false
            wifiConnectError = success ? ""
                : I18n.tr("802.1X authentication failed. Check the identity, password and EAP method")
            if (success)
                refresh()
            wifiConnectionFinished(target, success)
        })
        return true
    }

    function disconnectActiveWifi() {
        // With a cable plugged in as well, `deviceName` is the cable.
        const device = connectionType === "wifi" ? deviceName : wifiDeviceName
        if (wifiDisconnectInProgress || !device)
            return false
        wifiDisconnectInProgress = true
        wifiDisconnectError = ""
        PlatformClient.request("network.disconnect", { device: device }, function(response) {
            wifiDisconnectInProgress = false
            if (response?.ok) {
                refresh()
                // The radio only learns the full AP set after the link is
                // down; rescan shortly after disconnect so the list is not
                // stuck at the one previously-connected SSID.
                wifiPostDisconnectScanTimer.restart()
            }
            else
                wifiDisconnectError = I18n.tr("Could not disconnect from this Wi‑Fi")
        })
        return true
    }

    function forgetWifiProfile(ssid, profileUuid) {
        const target = String(ssid || "").trim()
        const uuid = String(profileUuid || "").trim()
        if (wifiForgetInProgress || !target || !uuid)
            return false
        wifiForgetInProgress = true
        wifiForgetError = ""
        PlatformClient.request("network.forget", { uuid: uuid }, function(response) {
            wifiForgetInProgress = false
            const success = !!response?.ok
            if (success)
                refreshWifiNetworks()
            else
                wifiForgetError = I18n.tr("Could not forget this network")
            wifiForgetFinished(target, success)
        })
        return true
    }

    function setWifiEnabled(enabled) {
        const desired = !!enabled
        if (wifiToggleInProgress || desired === wifiEnabled)
            return false
        wifiToggleInProgress = true
        wifiToggleError = ""
        PlatformClient.request("network.wifi-power", { enabled: desired }, function(response) {
            wifiToggleInProgress = false
            if (response?.ok) {
                wifiEnabled = desired
                nearbyWifi = desired ? nearbyWifi : []
                refresh()
                if (desired)
                    wifiEnableScanTimer.restart()
            } else {
                wifiToggleError = I18n.tr("Could not toggle Wi‑Fi. Check NetworkManager")
            }
        })
        return true
    }

    // Network state still comes from polling: the daemon's PropertiesChanged
    // watches only invalidate its reply cache, they never push to the shell.
    // Poll fast while a status panel is showing the data and drop to a
    // once-a-minute floor otherwise, so the tray icon still tracks
    // connectivity changes without a constant 3s churn.
    readonly property bool _panelOpen: ControlCenterService.anyPanelOpen
    property Connections _panelState: Connections {
        target: ControlCenterService
        function onAnyPanelOpenChanged() {
            if (ControlCenterService.anyPanelOpen)
                service.refresh()
        }
    }
    property Timer refreshTimer: Timer {
        interval: service._panelOpen ? 3000 : 60000
        repeat: true
        running: PlatformClient.socket.connected
        onTriggered: service.refresh()
    }
    property Timer trafficTimer: Timer {
        interval: 1000
        repeat: true
        running: service.available && service.deviceState === "connected"
            && PlatformClient.socket.connected
        triggeredOnStart: true
        onTriggered: service.sampleTraffic()
    }
    property Timer wifiEnableScanTimer: Timer {
        interval: 900
        repeat: false
        onTriggered: { service.refresh(); service.refreshWifiNetworks() }
    }
    property Timer wifiPostDisconnectScanTimer: Timer {
        interval: 400
        repeat: false
        onTriggered: service.refreshWifiNetworks()
    }
    property Connections platformTransport: Connections {
        target: PlatformClient
        function onTransportChanged(connected) {
            if (connected) {
                service.refresh()
            } else {
                // The client fails every outstanding callback on disconnect,
                // which already clears these; reset defensively so a Wi-Fi
                // control can never stay wedged by a lost response.
                wifiScanInProgress = false
                wifiConnectInProgress = false
                wifiDisconnectInProgress = false
                wifiForgetInProgress = false
                wifiToggleInProgress = false
                _trafficSamplePending = false
            }
        }
    }
    Component.onCompleted: refresh()
}
