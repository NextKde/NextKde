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
    property var wired: null
    property string wifiDeviceName: ""
    property bool wifiHardwareEnabled: true
    property bool wifiConnected: false
    property string wifiActiveConnection: ""
    property bool _legacyDisconnect: false
    property string wifiSsid: ""
    property int wifiSignalStrength: -1
    readonly property bool wifiAvailable: available && networkingEnabled && wifiHardwareEnabled && !!wifiDeviceName
    readonly property bool canToggleWifi: wifiAvailable && !wifiToggleInProgress
    readonly property bool wifiScanning: wifiScanInProgress || wifiEnableScanTimer.running || _scanPending
    property bool wifiScanFailed: false
    readonly property string wifiNotice: !available ? I18n.tr("Network service unavailable")
        : !networkingEnabled ? I18n.tr("Networking is disabled")
        : !wifiDeviceName ? I18n.tr("No Wi‑Fi adapter found")
        : !wifiHardwareEnabled ? I18n.tr("Wi‑Fi is blocked by hardware")
        : !wifiEnabled ? I18n.tr("Wi‑Fi is off")
        : wifiScanning ? I18n.tr("Scanning…")
        : wifiScanFailed ? I18n.tr("Wi‑Fi scan failed") : I18n.tr("No Wi‑Fi networks found")
    property string connectionName: ""
    property string ssid: ""
    property int signalStrength: -1
    property string ipv4: ""
    property string macAddress: ""
    property var nearbyWifi: []
    property bool wifiScanInProgress: false
    property int wifiScanRevision: 0
    property bool wifiConnectInProgress: false
    property bool wifiDisconnectInProgress: false
    property bool wifiForgetInProgress: false
    property string wifiForgetError: ""
    property bool wifiToggleInProgress: false
    property string wifiToggleError: ""
    signal wifiForgetFinished(string ssid, bool success)
    property int _refreshId: 0
    // Coalesce requests while waiting for a device, radio transition or old scan.
    property bool _scanPending: false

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
        const previousDevice = deviceName
        const previousWifi = wifiDeviceName
        const previousActive = wifiActiveConnection
        const previousSsid = wifiSsid
        const wasEnabled = wifiEnabled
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
        wired = result.wired || null
        connectionName = result.connectionName || ""
        ssid = result.ssid || ""
        const primaryWifi = connectionType === "wifi" && deviceState === "connected"
        wifiDeviceName = String(result.wifiDeviceName ?? (primaryWifi ? deviceName : ""))
        wifiHardwareEnabled = result.wifiHardwareEnabled !== false
        const usable = wifiAvailable && wifiEnabled
        wifiConnected = usable && (result.wifiConnected ?? primaryWifi)
        _legacyDisconnect = primaryWifi && result.wifiActiveConnection === undefined
        wifiActiveConnection = wifiConnected ? String(result.wifiActiveConnection || "") : ""
        wifiSsid = wifiConnected ? String(result.wifiSsid ?? ssid) : ""
        wifiSignalStrength = wifiConnected ? Number(result.wifiSignalStrength ?? result.signalStrength ?? -1) : -1
        if (!wifiAvailable || wifiEnabled !== wasEnabled || previousWifi !== wifiDeviceName)
            wifiToggleError = ""
        if (previousDevice !== deviceName || deviceState !== "connected")
            resetTraffic("")
        ipv4 = String(result.ipv4 || "").replace(/\/\d+$/, "")
        macAddress = deviceState === "connected" ? String(result.macAddress || "") : ""
        signalStrength = primaryWifi ? wifiSignalStrength : -1
        if (deviceState === "connected" && deviceName && result.macAddress === undefined)
            _refreshDetails(_refreshId) // Older platform snapshots lack full details.

        if (!usable) {
            if (_scanPending || wifiScanInProgress || nearbyWifi.length || wifiScanFailed)
                _invalidateScan(false)
            wifiEnableScanTimer.stop()
            wifiPostDisconnectScanTimer.stop()
        } else if (previousWifi !== wifiDeviceName || previousActive !== wifiActiveConnection
                || previousSsid !== wifiSsid || !wasEnabled) {
            _invalidateScan(_scanPending || _panelOpen || wifiScanInProgress || nearbyWifi.length > 0)
        }
        _drainScan()
    }

    function _refreshDetails(id) {
        PlatformClient.request("network.details", { device: deviceName }, function(response) {
            if (!response?.ok || id !== _refreshId)
                return
            const result = response.result || ({})
            ipv4 = String(result.ipv4 || "").replace(/\/\d+$/, "")
            macAddress = String(result.macAddress || "")
            if (connectionType === "wifi") {
                ssid = wifiSsid = String(result.ssid || ssid)
                signalStrength = wifiSignalStrength = Number(result.signalStrength ?? -1)
            }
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
        const id = ++_refreshId
        PlatformClient.request("network.refresh", {}, function(response) {
            if (id === _refreshId)
                _applySnapshot(response?.ok ? response.result || ({}) : {available: false})
        })
    }

    function _invalidateScan(rescan) {
        ++wifiScanRevision
        nearbyWifi = []
        wifiScanFailed = false
        _scanPending = rescan
    }

    function _drainScan() {
        if (_scanPending && !wifiEnableScanTimer.running && !wifiPostDisconnectScanTimer.running)
            refreshWifiNetworks()
    }

    function refreshWifiNetworks() {
        if (!available || !wifiDeviceName) {
            _scanPending = true
            return
        }
        if (!wifiEnabled || !wifiAvailable || wifiScanInProgress || wifiEnableScanTimer.running || wifiPostDisconnectScanTimer.running)
            return
        _scanPending = false
        wifiScanInProgress = true
        wifiScanFailed = false
        const revision = wifiScanRevision
        const device = wifiDeviceName
        PlatformClient.request("network.scan", { device: device }, function(response) {
            wifiScanInProgress = false
            if (revision === wifiScanRevision && wifiEnabled && device === wifiDeviceName) {
                wifiScanFailed = !response?.ok
                nearbyWifi = Array.isArray(response?.result?.networks)
                    ? response.result.networks.map(row => wifiSelection(row)) : []
            }
            _drainScan()
        })
    }

    function wifiSelection(row) {
        // Direct dialog callers may only have a saved profile. Capture its
        // context once, without refreshing the identity of an older scan row.
        const selection = Object.assign({}, row)
        if (row.device === undefined && row.scanRevision === undefined) {
            selection.device = wifiDeviceName
            selection.scanRevision = wifiScanRevision
        }
        const legacyOwe = row.security === "OWE" || row.security === "OWE-TM"
        selection.keyManagement = row.keyManagement || (legacyOwe ? "unsupported" : "")
        selection.needsPassword = selection.keyManagement
            ? !["open", "owe", "unsupported"].includes(selection.keyManagement)
            : !!(row.enterprise || row.secured || (row.security && row.security !== "none"))
        return selection
    }

    function currentSelection(row) {
        return !!row && wifiAvailable && wifiEnabled && !wifiToggleInProgress
            && row.device === wifiDeviceName && row.scanRevision === wifiScanRevision
    }

    function _connect(row, operation, payload, finish) {
        if (!currentSelection(row) || !row.ssid || wifiDisconnectInProgress || wifiConnectInProgress || wifiForgetInProgress)
            return false
        if (row.keyManagement === "unsupported") {
            finish("Unsupported Wi‑Fi security", false)
            return true
        }
        wifiConnectInProgress = true
        payload.device = row.device
        payload.ssid = row.ssid
        payload.savedProfileUuid = row.savedProfileUuid || ""
        PlatformClient.request(operation, payload, function(response) {
            wifiConnectInProgress = false
            const code = response?.error?.code
            const connected = !!response?.ok || code === "network-save-failed"
            const error = response?.ok ? ""
                : connected ? "Connected, but the network could not be saved"
                : code === "network-pending" ? "Connection still pending. Check the network status"
                : code === "network-profile-changed" ? "Network changed. Select it again"
                : code === "network-unavailable" ? "Network service unavailable"
                : code === "network-device-unavailable" ? "No Wi‑Fi adapter found"
                : code === "network-profile-protected" ? "Edit this network in Network settings"
                : row.enterprise ? "802.1X authentication failed. Check the identity, password and EAP method"
                : row.needsPassword ? "Could not connect. Check the password or network status"
                : "Could not connect to this network"
            if (wifiAvailable && wifiEnabled && row.device === wifiDeviceName)
                finish(error, code === "network-failed" && !!row.savedProfileUuid && row.needsPassword)
            else
                finish("Network changed. Select it again", false)
            if (connected || code === "network-profile-changed") {
                _invalidateScan(true)
                refresh()
            }
        })
        return true
    }

    function connectWifi(ssid, password, uuid, row, finish) {
        if (!row || row.ssid !== ssid || (row.savedProfileUuid || "") !== uuid)
            return false
        return _connect(row, "network.connect", {password: password, keyManagement: row.keyManagement}, finish)
    }

    function connectEnterpriseWifi(row, identity, password, eapMethod, anonymousIdentity, finish) {
        return _connect(row, "network.connect-enterprise", {identity: identity, password: password,
            eapMethod: eapMethod, anonymousIdentity: anonymousIdentity}, finish)
    }

    function canDisconnect(row) {
        return !!row?.active && wifiConnected && row.ssid === wifiSsid && !wifiConnectInProgress
            && !wifiDisconnectInProgress && !wifiToggleInProgress && row.scanRevision === wifiScanRevision
            && (wifiActiveConnection.length > 1 || (_legacyDisconnect && deviceName === wifiDeviceName))
    }

    function disconnectActiveWifi(row, finish) {
        if (!canDisconnect(row))
            return false
        wifiDisconnectInProgress = true
        const payload = { device: wifiDeviceName }
        if (wifiActiveConnection)
            payload.wifiActiveConnection = wifiActiveConnection
        PlatformClient.request("network.disconnect", payload, function(response) {
            wifiDisconnectInProgress = false
            if (response?.ok) {
                _invalidateScan(true)
                // The radio only learns the full AP set after the link is
                // down; rescan shortly after disconnect so the list is not
                // stuck at the one previously-connected SSID.
                wifiPostDisconnectScanTimer.restart()
            }
            if (finish)
                finish(response?.ok ? "" : "Could not disconnect from this Wi‑Fi")
            refresh()
        })
        return true
    }

    function forgetWifiProfile(ssid, profileUuid) {
        const target = String(ssid || "")
        const uuid = String(profileUuid || "").trim()
        if (wifiForgetInProgress || !target || !uuid)
            return false
        wifiForgetInProgress = true
        wifiForgetError = ""
        PlatformClient.request("network.forget", { uuid: uuid }, function(response) {
            wifiForgetInProgress = false
            const success = !!response?.ok
            if (success) {
                _invalidateScan(true)
                refreshWifiNetworks()
            }
            else
                wifiForgetError = "Could not forget this network"
            wifiForgetFinished(target, success)
        })
        return true
    }

    function setWifiEnabled(enabled) {
        const desired = !!enabled
        if (!canToggleWifi || desired === wifiEnabled)
            return false
        wifiToggleInProgress = true
        wifiToggleError = ""
        PlatformClient.request("network.wifi-power", { enabled: desired }, function(response) {
            wifiToggleInProgress = false
            if (response?.ok) {
                wifiEnabled = desired
                _invalidateScan(desired)
                wifiPostDisconnectScanTimer.stop()
                if (desired)
                    wifiEnableScanTimer.restart()
                else
                    wifiEnableScanTimer.stop()
                refresh()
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
        onTriggered: service.refresh()
    }
    property Timer wifiPostDisconnectScanTimer: Timer {
        interval: 400
        repeat: false
        onTriggered: service.refresh()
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
                ++_refreshId
                _applySnapshot({available: false})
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
