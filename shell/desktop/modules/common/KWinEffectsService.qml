pragma Singleton
import QtQuick
import qs.desktop.modules.platform
import "../../../shared/qml/i18n"
import "KWinEffectsProbe.mjs" as Probe

// Whether KWin is actually painting the material every shell surface declares.
//
// KWin embeds its exact version in the effect plugin IID, so a KWin package
// upgrade silently rejects the previously built `glass`, `kos_bridge` and
// related plugins: blur, refraction and the liquid rim disappear and a
// logout/login does not help until the plugins are rebuilt. The Shell cannot
// repair the compositor itself, but it can stop painting nothing.
// LiquidGlassPanel reads this status and switches to its readable QML fallback
// while it is active, and the user gets one actionable notification instead of
// discovering a transparent desktop.
QtObject {
    id: service

    // Optimistic until the daemon answers. A pending or unavailable probe must
    // never switch every surface to its fallback on a healthy session.
    property bool checked: false
    property bool glassLoaded: true
    property bool glassSupported: true
    property bool glassFallbackActive: false

    // Confirmation, retry and recovery scheduling live in a pure-JS state
    // machine so they can run under node:test. QML only supplies the timer and
    // platform adapters.
    readonly property var probe: Probe.createKWinEffectsProbe({
        requestStatus: function(done) {
            PlatformClient.request("kwin.effects.status", {}, done)
        },
        schedule: function(callback, delay) {
            probeTimer.stop()
            service._timerSerial += 1
            service._timerHandle = service._timerSerial
            service._timerCallback = callback
            probeTimer.interval = delay
            probeTimer.start()
            return service._timerHandle
        },
        cancelSchedule: function(handle) {
            if (handle !== service._timerHandle)
                return
            probeTimer.stop()
            service._timerHandle = 0
            service._timerCallback = null
        },
        isConnected: function() {
            return PlatformClient.connected
        },
        onStateChanged: function(state) {
            service.checked = state.checked
            service.glassLoaded = state.glassLoaded
            service.glassSupported = state.glassSupported
            service.glassFallbackActive = state.glassFallbackActive
        },
        onWarn: function() {
            console.warn("[KWinEffects] The KWin glass effect is not loaded"
                + " (the installed effect plugins do not match this KWin version)"
                + "; shell surfaces are using the readable QML fallback."
                + " Rebuild the KWin plugins, then log out and back in."
                + " Source/native: ./tools/kosctl kwin-rebuild."
                + " NixOS: sudo nixos-rebuild switch --flake .#your-host.")
        },
        notify: function(done) {
            PlatformClient.request("notify", {
                summary: I18n.tr("KWin plugins need rebuilding"),
                body: I18n.tr("Glass and desktop widgets are using a readable fallback. Rebuild the KWin plugins, then log out and log back in. Source/native: ./tools/kosctl kwin-rebuild. NixOS: sudo nixos-rebuild switch --flake .#your-host."),
                icon: "dialog-warning",
                appName: "KOS",
                urgency: "normal"
            }, function(reply) {
                done(reply?.ok === true)
            })
        }
    })

    property int _timerSerial: 0
    property int _timerHandle: 0
    property var _timerCallback: null

    function refresh() {
        probe.refresh()
    }

    function disconnect() {
        probe.disconnect()
    }

    property Timer probeTimer: Timer {
        repeat: false
        onTriggered: {
            const callback = service._timerCallback
            service._timerHandle = 0
            service._timerCallback = null
            if (callback)
                callback()
        }
    }

    Component.onCompleted: refresh()

    property Connections platformConnections: Connections {
        target: PlatformClient
        function onTransportChanged(connected) {
            if (connected)
                service.refresh()
            else
                service.disconnect()
        }
    }
}
