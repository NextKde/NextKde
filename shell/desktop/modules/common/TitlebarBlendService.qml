pragma Singleton
import QtQuick
import Quickshell
import qs.desktop.modules.platform

// ────────────────────────────────────────────────────────────────
// TitlebarBlendService — the maximized window's own top-edge palette.
//
// The samples are taken inside KWin (kos_bridge draws the window's client edge
// into an offscreen target), so no screen capture is involved. The platform
// daemon forwards that palette over the JSONL socket because Quickshell has no
// generic D-Bus client of its own.
//
// Consumers stay one per surface: `forScreen()` returns a palette only for the
// output the maximized window lives on, so a Bar on another screen keeps its
// theme colour.
// ────────────────────────────────────────────────────────────────
QtObject {
    id: svc

    // {colors: string[], foreground: "#000000" | "#ffffff"} or null
    property var palette: null
    // Output name the sampled window sits on.
    property string screen: ""

    readonly property bool available: palette !== null

    function forScreen(name) {
        if (!svc.available || !name || svc.screen !== String(name))
            return null
        return svc.palette
    }

    function _wcagInk(colors, startRatio, endRatio) {
        if (!colors || colors.length === 0)
            return ""
        const n = colors.length
        const start = Math.max(0, Math.min(n - 1, Math.floor(n * startRatio)))
        const end = Math.max(start + 1, Math.min(n, Math.ceil(n * endRatio)))
        const linear = function(c) {
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4)
        }
        let lum = 0
        let count = 0
        for (let i = start; i < end; ++i) {
            const hex = String(colors[i] || "")
            if (hex.length < 7 || hex[0] !== "#") continue
            const r = parseInt(hex.substr(1, 2), 16) / 255
            const g = parseInt(hex.substr(3, 2), 16) / 255
            const b = parseInt(hex.substr(5, 2), 16) / 255
            lum += 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
            ++count
        }
        if (count === 0)
            return ""
        lum /= count
        return (lum + 0.05) / 0.05 >= 1.05 / (lum + 0.05) ? "#000000" : "#ffffff"
    }

    // Ink that reads on the sampled strip. The sampler already resolved black
    // or white against the whole strip, while inkForRegion() resolves left and
    // right halves independently for split-pane / asymmetric windows.
    function inkFor(name) {
        const sampled = forScreen(name)
        if (!sampled)
            return ""
        return sampled.foreground === "#000000" ? "#000000" : "#ffffff"
    }

    function inkForRegion(name, startRatio, endRatio) {
        const sampled = forScreen(name)
        if (!sampled)
            return ""
        return _wcagInk(sampled.colors, startRatio, endRatio)
            || (sampled.foreground === "#000000" ? "#000000" : "#ffffff")
    }

    function _accept(payload) {
        if (!payload || payload.available !== true) {
            if (svc.palette !== null) {
                svc.palette = null
                svc.screen = ""
            }
            return
        }
        const colors = Array.isArray(payload.colors) ? payload.colors : []
        if (colors.length < 1)
            return
        const nextScreen = String(payload.screen ?? "")
        const nextForeground = payload.foreground === "#000000" ? "#000000" : "#ffffff"
        if (svc.palette !== null && svc.screen === nextScreen
                && svc.palette.foreground === nextForeground
                && svc.palette.colors.length === colors.length) {
            let same = true
            for (let i = 0; i < colors.length; ++i) {
                if (svc.palette.colors[i] !== colors[i]) {
                    same = false
                    break
                }
            }
            if (same)
                return
        }
        svc.screen = nextScreen
        svc.palette = { colors: colors, foreground: nextForeground }
    }

    function _refresh() {
        PlatformClient.request("titlebar.palette", {}, function(response) {
            if (response && response.ok)
                svc._accept(response.result)
        })
    }

    property Connections _events: Connections {
        target: PlatformClient
        function onEventReceived(eventName, payload) {
            if (eventName === "titlebar.palette")
                svc._accept(payload)
        }
        function onTransportChanged(connected) {
            if (!connected) {
                svc.palette = null
                svc.screen = ""
            } else {
                svc._refresh()
            }
        }
    }

    Component.onCompleted: _refresh()
}
