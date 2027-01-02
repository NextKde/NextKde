pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "../../../shared/qml/i18n"
import "../common/AudioOutputNames.mjs" as AudioOutputNames
import qs.desktop.modules.platform
import qs.desktop.modules.common
import qs.desktop.modules.notifications

// Shared Control Centre state. The resident platform service owns PipeWire,
// BlueZ, brightness, session, screenshot and theme integration.
QtObject {
    id: service

    property bool audioAvailable: false
    property int volumePercent: 0
    property bool audioMuted: false
    property var audioApplications: []
    property bool audioApplicationsAvailable: false
    property bool audioApplicationsRefreshInProgress: false
    property var audioOutputs: []
    // PipeWire's node properties preserve the original UTF-8 description while
    // the platform's audio.outputs snapshot can carry the literal "(null)" for
    // a non-ASCII name. Keep the live node list for name resolution.
    readonly property var _audioOutputNodes: Pipewire.nodes.values
    property bool audioOutputsRefreshInProgress: false
    property bool audioOutputChangeInProgress: false
    property string _audioOutputReadError: ""
    property string _audioOutputChangeError: ""
    readonly property string audioOutputError: I18n.tr(_audioOutputChangeError || _audioOutputReadError)
    property bool volumeChangeInProgress: false
    // A slider can be let go again before its last change is applied. The
    // newest value waits here and is sent next.
    property int _queuedVolume: -1
    property var _queuedBrightness: null
    property bool brightnessAvailable: false
    property int brightnessPercent: 0
    property var brightnessDisplays: []
    property string brightnessPrimaryDisplayId: ""
    property bool brightnessChangeInProgress: false
    property string brightnessBacklightName: ""
    property bool bluetoothAvailable: false
    property bool bluetoothPowered: false
    property bool bluetoothChangeInProgress: false
    property var bluetoothDevices: []
    property bool bluetoothDevicesRefreshInProgress: false
    property bool bluetoothDeviceChangeInProgress: false
    property string bluetoothChangingAddress: ""
    property string bluetoothFailedAddress: ""
    // What the last connect or disconnect was meant to reach.
    property bool _bluetoothDeviceTarget: false
    readonly property bool doNotDisturbEnabled: NotificationPolicyService.doNotDisturbEnabled
    property bool screenshotInProgress: false
    property bool sessionActionInProgress: false
    property alias logoutInProgress: service.sessionActionInProgress
    property string _sessionError: ""
    readonly property string lastSessionError: I18n.tr(_sessionError)
    property int _quickActionId: 0
    property string _quickError: ""
    readonly property string quickActionError: I18n.tr(_quickError)
    property string currentUserName: Quickshell.env("USER") || I18n.tr("User")
    property string currentUserAvatar: ""
    property bool canSuspend: true
    property bool canHibernate: false
    property bool themeChangeInProgress: false
    property bool keepAwakeAvailable: false
    property bool keepAwakeEnabled: false
    property bool keepAwakeChangeInProgress: false
    property string _keepAwakeError: ""
    readonly property string keepAwakeError: I18n.tr(_keepAwakeError)
    property bool nightLightAvailable: true
    property bool nightLightEnabled: false
    property bool nightLightActive: false
    property bool nightLightChangeInProgress: false
    signal toggleRequested()

    // Surfaces outside the bar (e.g. the desktop context menu) route their
    // destructive session entries through here so they reuse the control
    // center's shared confirmation dialog instead of acting immediately.
    signal sessionActionRequested(string action)
    function requestSessionAction(action) { sessionActionRequested(action) }

    // Every surface that shows this service's live data (network/bluetooth
    // quick panels, the control centre itself) registers while it is open.
    // The fast poll only runs while someone can see the result; a slow floor
    // keeps the always-on consumers (DeskCenter card, first-open paint) from
    // going fully stale at a fraction of the idle cost.
    property int _openPanelCount: 0
    readonly property bool anyPanelOpen: _openPanelCount > 0
    function notePanelOpen(open) {
        _openPanelCount = Math.max(0, _openPanelCount + (open ? 1 : -1))
    }
    onAnyPanelOpenChanged: {
        if (anyPanelOpen)
            refresh()
        else
            bluetoothFailedAddress = ""
    }

    // Platform messages can include localised or third-party diagnostics.
    // Keep only the operation and code in the log, and translate at display time.
    function _failure(operation, response, fallback) {
        const code = response?.error?.code
        console.warn("[ControlCenter]", operation, code || "platform-unavailable")
        switch (code) {
        case "screenshot-unavailable": return "No screenshot tool is installed"
        case "nightlight-unavailable": return "Night Light is unavailable"
        case "nightlight-config-failed": return "Could not save the Night Light setting"
        case "invalid-audio-output": return "Invalid audio output device"
        case "theme-apply-failed": return "No compatible KDE theme is available"
        default: return fallback
        }
    }

    function refreshUserProfile() {
        PlatformClient.request("session.user", {}, function(response) {
            if (!response?.ok)
                return
            const value = response.result || ({})
            const name = String(value.displayName || value.userName || "").trim()
            if (name.length > 0)
                currentUserName = name
            currentUserAvatar = String(value.avatarUrl || "").trim()
        })
    }

    function refresh() {
        PlatformClient.request("audio.get", {}, function(response) {
            if (response?.ok) {
                const value = response.result || ({})
                audioAvailable = !!value.available
                volumePercent = Number(value.percent || 0)
                audioMuted = !!value.muted
            } else {
                audioAvailable = false
            }
        })
        refreshKeepAwake()
        refreshAudioApplications()
        if (anyPanelOpen) refreshAudioOutputs()
        PlatformClient.request("bluetooth.list", {}, function(response) {
            if (response?.ok) {
                const value = response.result || ({})
                bluetoothAvailable = !!value.available
                // setBluetoothEnabled() owns bluetoothPowered while a toggle
                // is in flight (it polls bluetooth.list itself until the
                // adapter actually confirms the desired state); applying a
                // periodic refresh's read here too could still catch BlueZ
                // mid-transition and flip the disc back and forth.
                if (!bluetoothChangeInProgress)
                    bluetoothPowered = !!value.powered
                bluetoothDevices = Array.isArray(value.devices) ? value.devices : []
            } else {
                bluetoothAvailable = false
            }
        })
        PlatformClient.request("display.brightness.get", {}, function(response) {
            if (response?.ok) {
                const value = response.result || ({})
                brightnessAvailable = !!value.available
                brightnessPercent = Number(value.percent || 0)
                brightnessBacklightName = value.device || ""
                brightnessDisplays = Array.isArray(value.displays) ? value.displays : []
                brightnessPrimaryDisplayId = value.displayId || ""
            } else {
                brightnessAvailable = false
                brightnessBacklightName = ""
                brightnessDisplays = []
                brightnessPrimaryDisplayId = ""
            }
        })
        PlatformClient.request("nightlight.get", {}, function(response) {
            if (response?.ok) {
                const value = response.result || ({})
                nightLightAvailable = value.available !== false
                if (!nightLightChangeInProgress) {
                    nightLightEnabled = !!value.enabled
                    nightLightActive = !!value.running
                }
            }
        })
    }

    function refreshKeepAwake() {
        if (!PlatformClient.supports("keepawake")) {
            keepAwakeAvailable = false
            keepAwakeEnabled = false
            return
        }
        PlatformClient.request("keepawake.get", {}, function(response) {
            if (response?.ok) {
                keepAwakeAvailable = !!response.result?.available
                if (!keepAwakeChangeInProgress)
                    keepAwakeEnabled = !!response.result?.enabled
            } else {
                keepAwakeAvailable = false
            }
        })
    }

    function toggleKeepAwake() {
        if (keepAwakeChangeInProgress || !keepAwakeAvailable)
            return false
        keepAwakeChangeInProgress = true
        _keepAwakeError = ""
        PlatformClient.request("keepawake.set", { enabled: !keepAwakeEnabled }, function(response) {
            keepAwakeChangeInProgress = false
            if (response?.ok) {
                keepAwakeEnabled = !!response.result?.enabled
                keepAwakeAvailable = !!response.result?.available
            } else {
                _keepAwakeError = _failure("keepawake.set", response, "Failed to toggle Keep Awake")
                refreshKeepAwake()
            }
        })
        return true
    }

    function refreshAudioApplications() {
        if (audioApplicationsRefreshInProgress)
            return
        audioApplicationsRefreshInProgress = true
        PlatformClient.request("audio.applications", {}, function(response) {
            audioApplicationsRefreshInProgress = false
            if (response?.ok) {
                const value = response.result || ({})
                audioApplicationsAvailable = value.available !== false
                audioApplications = Array.isArray(value.applications) ? value.applications : []
            } else {
                audioApplicationsAvailable = false
                audioApplications = []
            }
        })
    }

    function audioOutputWithName(output) {
        // pactl JSON can turn a non-ASCII description into the literal
        // "(null)". PipeWire's node properties preserve the original UTF-8;
        // AudioOutputNames owns the fallback order and is unit tested.
        return Object.assign({}, output, {
            description: AudioOutputNames.resolveAudioOutputName(
                _audioOutputNodes, output, I18n.tr("Output devices"))
        })
    }

    function refreshAudioOutputs() {
        if (audioOutputsRefreshInProgress || audioOutputChangeInProgress) return
        audioOutputsRefreshInProgress = true
        PlatformClient.request("audio.outputs", {}, function(response) {
            audioOutputsRefreshInProgress = false
            if (response?.ok) {
                audioOutputs = (response.result?.outputs || []).map(audioOutputWithName)
                _audioOutputReadError = ""
            } else {
                audioOutputs = []
                // Polling must not repeat a warning until recovery or manual retry.
                if (!_audioOutputReadError)
                    _audioOutputReadError = _failure("audio.outputs", response, "Could not read output devices")
            }
        })
    }

    function retryAudioOutputs() {
        _audioOutputChangeError = ""
        _audioOutputReadError = ""
        refreshAudioOutputs()
    }

    function setAudioOutput(name) {
        if (audioOutputChangeInProgress || audioOutputsRefreshInProgress) return
        audioOutputChangeInProgress = true
        _audioOutputChangeError = ""
        PlatformClient.request("audio.output.set-default", { name: name }, function(response) {
            audioOutputChangeInProgress = false
            if (!response?.ok)
                _audioOutputChangeError = _failure("audio.output.set-default", response, "Failed to switch output device")
            refreshAudioOutputs()
            refresh()
        })
    }

    function setVolume(percent) {
        const value = Math.round(Math.max(0, Math.min(100, Number(percent) || 0)))
        if (!audioAvailable)
            return false
        if (volumeChangeInProgress) {
            _queuedVolume = value
            return true
        }
        volumeChangeInProgress = true
        PlatformClient.request("audio.set-volume", { percent: value }, function(response) {
            if (_finishVolumeChange())
                return
            if (response?.ok)
                volumePercent = value
            else
                volumePercentChanged() // Sliders still show the refused value.
        })
        return true
    }

    // Returns whether another change follows, so the caller does not report
    // a value the slider has already left.
    function _finishVolumeChange() {
        volumeChangeInProgress = false
        const next = _queuedVolume
        _queuedVolume = -1
        if (next >= 0 && setVolume(next))
            return true
        refresh()
        return false
    }

    function setMuted(muted) {
        const desired = !!muted
        if (!audioAvailable || volumeChangeInProgress || desired === audioMuted)
            return false
        volumeChangeInProgress = true
        PlatformClient.request("audio.set-mute", { muted: desired }, function(response) {
            if (response?.ok)
                audioMuted = desired
            _finishVolumeChange()
        })
        return true
    }

    function setApplicationVolume(id, percent) {
        const value = Math.round(Math.max(0, Math.min(150, Number(percent) || 0)))
        PlatformClient.request("audio.application.set-volume", { id: id, percent: value }, function(response) {
            if (response?.ok)
                refreshAudioApplications()
        })
        return true
    }

    function setApplicationMuted(id, muted) {
        PlatformClient.request("audio.application.set-mute", { id: id, muted: !!muted }, function(response) {
            if (response?.ok)
                refreshAudioApplications()
        })
        return true
    }

    function setBrightness(percent) {
        if (brightnessPrimaryDisplayId)
            return setDisplayBrightness(brightnessPrimaryDisplayId, percent)
        const value = Math.round(Math.max(0, Math.min(100, Number(percent) || 0)))
        if (!brightnessAvailable)
            return false
        if (brightnessChangeInProgress) {
            _queuedBrightness = { displayId: "", percent: value }
            return true
        }
        brightnessChangeInProgress = true
        PlatformClient.request("display.brightness.set", { percent: value }, function(response) {
            if (_finishBrightnessChange())
                return
            if (response?.ok)
                brightnessPercent = value
            else
                brightnessPercentChanged()
        })
        return true
    }

    function _finishBrightnessChange() {
        brightnessChangeInProgress = false
        const next = _queuedBrightness
        _queuedBrightness = null
        if (next && (next.displayId ? setDisplayBrightness(next.displayId, next.percent)
                                    : setBrightness(next.percent)))
            return true
        refresh()
        return false
    }

    function setDisplayBrightness(displayId, percent) {
        const id = String(displayId || "")
        const value = Math.round(Math.max(0, Math.min(100, Number(percent) || 0)))
        if (!id || !brightnessAvailable)
            return false
        if (brightnessChangeInProgress) {
            _queuedBrightness = { displayId: id, percent: value }
            return true
        }
        brightnessChangeInProgress = true
        PlatformClient.request("display.brightness.set", { displayId: id, percent: value }, function(response) {
            if (_finishBrightnessChange())
                return
            if (response?.ok) {
                const updated = brightnessDisplays.map(function(display) {
                    if (display.id !== id)
                        return display
                    return Object.assign({}, display, { percent: value })
                })
                brightnessDisplays = updated
                if (updated.length > 0) {
                    // 主读数跟"被调节的那块屏"：外接屏行调节后回写
                    // displays[0] 会让滑条预览跳到 1 号屏的值（审计 🟡）
                    let primary = updated[0]
                    for (let i = 0; i < updated.length; i++) {
                        if (updated[i].id === brightnessPrimaryDisplayId) {
                            primary = updated[i]
                            break
                        }
                    }
                    brightnessPercent = Number(primary.percent || 0)
                    brightnessBacklightName = primary.label || primary.id || ""
                }
            } else {
                brightnessPercentChanged()
            }
        })
        return true
    }

    // bluetoothctl's own "power on/off succeeded" is not proof BlueZ has
    // actually settled: it is a separate process invocation from the one
    // that later re-reads Powered, and can return before the adapter's
    // property has propagated. Rather than guess a timeout, keep
    // bluetoothChangeInProgress set (toggle disabled, busy arc showing) and
    // re-poll bluetooth.list until it actually reports the desired state,
    // then apply it and release the toggle. A capped retry count is only a
    // safety net against a genuinely stuck adapter, not the normal path.
    property int _bluetoothPollAttempt: 0
    property bool _bluetoothPollDesired: false
    readonly property int _bluetoothPollMaxAttempts: 15
    property Timer _bluetoothPollTimer: Timer {
        interval: 200
        repeat: false
        onTriggered: service._pollBluetoothPower()
    }

    function _pollBluetoothPower() {
        PlatformClient.request("bluetooth.list", {}, function(response) {
            const value = response?.result || ({})
            const observedPowered = !!value.powered
            // The attempt cap must terminate the loop even if bluetooth.list
            // itself keeps failing, not only once it reports the desired
            // state — otherwise a failing request retries forever.
            const settled = service._bluetoothPollAttempt >= service._bluetoothPollMaxAttempts
                || (response?.ok && observedPowered === service._bluetoothPollDesired)
            if (!settled) {
                service._bluetoothPollAttempt++
                service._bluetoothPollTimer.restart()
                return
            }
            if (response?.ok) {
                bluetoothAvailable = !!value.available
                bluetoothPowered = observedPowered
                bluetoothDevices = Array.isArray(value.devices) ? value.devices : bluetoothDevices
            } else {
                bluetoothAvailable = false
            }
            bluetoothChangeInProgress = false
        })
    }

    function setBluetoothEnabled(enabled) {
        const desired = !!enabled
        if (!bluetoothAvailable || bluetoothChangeInProgress || desired === bluetoothPowered)
            return false
        bluetoothChangeInProgress = true
        PlatformClient.request("bluetooth.power", { enabled: desired }, function(response) {
            if (!response?.ok) {
                bluetoothChangeInProgress = false
                refresh()
                return
            }
            _bluetoothPollDesired = desired
            _bluetoothPollAttempt = 0
            _pollBluetoothPower()
        })
        return true
    }

    function refreshBluetoothDevices() {
        if (bluetoothDevicesRefreshInProgress)
            return
        bluetoothDevicesRefreshInProgress = true
        PlatformClient.request("bluetooth.list", {}, function(response) {
            bluetoothDevicesRefreshInProgress = false
            if (response?.ok)
                bluetoothDevices = response.result?.devices || []
        })
    }

    function setBluetoothDeviceConnected(device, connected) {
        if (!device?.address || bluetoothDeviceChangeInProgress)
            return false
        const address = device.address
        bluetoothDeviceChangeInProgress = true
        bluetoothChangingAddress = address
        bluetoothFailedAddress = ""
        _bluetoothDeviceTarget = connected
        PlatformClient.request(connected ? "bluetooth.connect" : "bluetooth.disconnect",
            { address: address }, function(response) {
            bluetoothDeviceChangeInProgress = false
            bluetoothChangingAddress = ""
            if (!response?.ok)
                bluetoothFailedAddress = address
            refreshBluetoothDevices()
        })
        return true
    }

    // One line about a device for the lists that show them.
    function bluetoothDeviceStatus(device) {
        if (!device?.address)
            return ""
        if (device.address === bluetoothChangingAddress)
            return _bluetoothDeviceTarget ? I18n.tr("Connecting…") : I18n.tr("Disconnecting…")
        if (bluetoothDeviceFailed(device))
            return _bluetoothDeviceTarget ? I18n.tr("Could not connect. Is it on and nearby?")
                                          : I18n.tr("Could not disconnect")
        return device.connected ? I18n.tr("Connected") : I18n.tr("Not connected")
    }

    // The device can still get there after the request gave up.
    function bluetoothDeviceFailed(device) {
        return !!device?.address && device.address === bluetoothFailedAddress
            && !!device.connected !== _bluetoothDeviceTarget
    }

    function clearQuickActionError() {
        ++_quickActionId
        _quickError = ""
    }

    // An interactive screenshot can finish after another tile has been used.
    // Always finish the operation, but only the newest one owns the message.
    function _quickAction(operation, payload, fallback, finish) {
        clearQuickActionError()
        const id = _quickActionId
        PlatformClient.request(operation, payload, function(response) {
            finish(response)
            if (!response?.ok && id === _quickActionId)
                _quickError = _failure(operation, response, fallback)
        })
    }

    function captureInteractiveScreenshot() {
        if (screenshotInProgress)
            return false
        screenshotInProgress = true
        _quickAction("screenshot.capture", {}, "Screenshot failed", function() {
            screenshotInProgress = false
        })
        return true
    }

    function _sessionAction(operation, errorMessage, isDeparture) {
        if (sessionActionInProgress)
            return false
        sessionActionInProgress = true
        _sessionError = ""
        PlatformClient.request(operation, {}, function(response) {
            sessionActionInProgress = false
            if (!response?.ok) {
                _sessionError = _failure(operation, response, errorMessage)
                // A session-end commit runs behind the already black scrim:
                // roll it back so a refused action shows the desktop and the
                // error instead of freezing on a black screen that never ends
                // the session.
                if (isDeparture)
                    SessionDeparture.commitFailed()
            }
        })
        return true
    }
    // Locking goes through the session, like every other action here.
    //
    // It used to stay in-process, on the argument that `loginctl lock-session`
    // would put the Plasma greeter on top of the shell's own lock surface and
    // leave two locks to get past. The shell's lock surface is gone: the skin
    // under apps/lockscreen is the Plasma shell package now, so the greeter
    // *is* the lock screen and there is nothing left to stack it on.
    //
    // It is also the only locking the compositor knows about. An in-process
    // overlay is just a window -- a very large, very convincing one, with a
    // real PAM conversation behind it, that the compositor will happily route
    // global shortcuts past and drop when the process dies.
    function lockSession() { return _sessionAction("session.lock", "Failed to lock the screen") }
    function suspendSystem() { return _sessionAction("session.suspend", "Failed to suspend") }
    function hibernateSystem() { return _sessionAction("session.hibernate", "Failed to hibernate") }
    function switchUser() { return _sessionAction("session.switch-user", "Failed to switch user") }

    // The three destructive session entries do not act immediately: they hand
    // the screen to SessionDeparture, which runs the compositor's window
    // farewell, fades the shell's scrim to black and *then* asks for the actual
    // session action through commitRequested. The operation and its error text
    // are remembered here because the commit happens later, out of that signal.
    // Lock/suspend/hibernate/switch-user keep the direct path above: they hand
    // the desktop to another session (or the greeter), not to its end.
    property string _departureOperation: ""
    property string _departureError: ""

    function _beginDeparture(kind) {
        if (SessionDeparture.active || sessionActionInProgress)
            return false
        if (kind === "poweroff") {
            _departureOperation = "session.poweroff"
            _departureError = "Failed to power off"
        } else if (kind === "reboot") {
            _departureOperation = "session.reboot"
            _departureError = "Failed to reboot"
        } else if (kind === "logout") {
            _departureOperation = "session.logout"
            _departureError = "Failed to log out"
        } else {
            return false
        }
        if (SessionDeparture.begin(kind))
            return true
        _departureOperation = ""
        _departureError = ""
        return false
    }

    function _commitDeparture(kind) {
        if (_departureOperation === "")
            return
        const operation = _departureOperation
        const errorMessage = _departureError
        _departureOperation = ""
        _departureError = ""
        // The scrim is already black when this runs, so an action that cannot
        // even start (another session action still in flight) must roll back
        // rather than leave the screen stuck.
        if (!_sessionAction(operation, errorMessage, true)) {
            _sessionError = errorMessage
            SessionDeparture.commitFailed()
        }
    }

    property Connections departureConnections: Connections {
        target: SessionDeparture
        function onCommitRequested(kind) { service._commitDeparture(kind) }
    }

    function rebootSystem() { return _beginDeparture("reboot") }
    function powerOffSystem() { return _beginDeparture("poweroff") }
    function logoutCurrentSession() { return _beginDeparture("logout") }

    function toggleDarkMode() {
        if (themeChangeInProgress)
            return false
        themeChangeInProgress = true
        _quickAction("theme.toggle", {}, "Failed to toggle theme", function() {
            themeChangeInProgress = false
        })
        return true
    }

    function toggleDoNotDisturb() {
        NotificationPolicyService.setPreference("doNotDisturbEnabled", !doNotDisturbEnabled)
        return doNotDisturbEnabled
    }

    function toggleNightLight() {
        if (nightLightChangeInProgress)
            return false
        if (!nightLightAvailable) {
            clearQuickActionError()
            _quickError = "Night Light is unavailable"
            return false
        }
        nightLightChangeInProgress = true
        const requestedEnabled = !nightLightEnabled
        const previousEnabled = nightLightEnabled
        const previousActive = nightLightActive
        nightLightEnabled = requestedEnabled
        nightLightActive = requestedEnabled
        _quickAction("nightlight.toggle", { enabled: requestedEnabled }, "Failed to toggle Night Light", function(response) {
            nightLightChangeInProgress = false
            if (response?.ok) {
                nightLightEnabled = !!response.result?.enabled
                nightLightActive = !!response.result?.running
            } else {
                nightLightEnabled = previousEnabled
                nightLightActive = previousActive
            }
        })
        return true
    }

    property Timer refreshTimer: Timer {
        interval: service.anyPanelOpen ? 3000 : 120000
        repeat: true
        running: PlatformClient.socket.connected
        onTriggered: service.refresh()
    }
    // The per-application mixer list is only visible inside the control
    // centre, so it gets no floor of its own; refresh() repopulates it on
    // open and on each slow fallback tick.
    property Timer audioApplicationsTimer: Timer {
        interval: 1800
        repeat: true
        running: PlatformClient.socket.connected && service.anyPanelOpen
        onTriggered: {
            service.refreshAudioApplications()
            service.refreshAudioOutputs()
        }
    }
    property Connections platformTransport: Connections {
        target: PlatformClient
        function onCapabilitiesChanged() { service.refreshKeepAwake() }
        function onTransportChanged(connected) {
            if (connected) {
                _audioOutputReadError = ""
                service.refreshUserProfile()
                service.refresh()
            } else {
                // The client fails every outstanding callback on disconnect,
                // which already clears these; reset defensively so no tile or
                // session button can stay wedged by a lost response.
                audioOutputsRefreshInProgress = false
                audioOutputChangeInProgress = false
                audioOutputs = []
                _audioOutputChangeError = ""
                _audioOutputReadError = "Audio service disconnected"
                audioApplicationsRefreshInProgress = false
                audioApplicationsAvailable = false
                audioApplications = []
                volumeChangeInProgress = false
                _queuedVolume = -1
                brightnessChangeInProgress = false
                _queuedBrightness = null
                bluetoothChangeInProgress = false
                bluetoothDevicesRefreshInProgress = false
                bluetoothDeviceChangeInProgress = false
                bluetoothChangingAddress = ""
                screenshotInProgress = false
                sessionActionInProgress = false
                themeChangeInProgress = false
                keepAwakeChangeInProgress = false
                keepAwakeAvailable = false
                keepAwakeEnabled = false
                _keepAwakeError = ""
                nightLightChangeInProgress = false
                _bluetoothPollTimer.stop()
            }
        }
    }
    Component.onCompleted: {
        refreshUserProfile()
        refresh()
    }
}
