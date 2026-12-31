pragma Singleton

import QtQuick
import qs.desktop.modules.platform
import "../../../Kos/Ui"

// Shell-side orchestration for the KOS "window farewell" session end.
//
// The compositor owns the per-window fade (a KWin effect reached through the
// daemon operation `session.farewell`); this singleton owns the shell's half of
// the sequence: ask the effect to play, wait for the duration it reported, fade
// a black scrim over the whole session, and only then emit commitRequested so
// ControlCenterService issues the real session action. The commit is a signal
// instead of a direct call so the bar singleton stays the only owner of the
// session operations and their error text.
//
// The scrim itself lives in SessionDepartureOverlay (one resident panel window
// per output) and reads scrimOpacity from here. Keeping the sequence out of the
// window means recreating the windows on an output hotplug cannot corrupt an
// in-flight departure, and the IpcHandler stays a thin forwarder.
//
// Failure policy: the session must still end. If the effect is absent, refuses,
// or the daemon is gone, a plain fade to black replaces the window farewell; if
// the commit itself fails, the scrim rolls back so the desktop is usable again
// instead of freezing on a black screen that never ends the session. A 2.5s
// watchdog guarantees the commit is requested even if nothing answers.
QtObject {
    id: departure

    // ── Public state (read by the overlay and the IPC endpoint) ─────────────
    property bool active: false
    property bool previewing: false
    // "poweroff" | "reboot" | "logout" for a real departure; for a preview it
    // is the kind being rehearsed (the effect itself is always asked to play
    // the "preview" fade-in-and-out).
    property string kind: ""
    property real scrimOpacity: 0
    // Dispatch stage, mirrored into the IPC state for the integration rehearsal:
    // idle | requesting | window-farewell | scrim-in | committed | rolling-back
    // | reduced-motion | fallback-fade | watchdog-commit | preview-*
    property string phase: "idle"
    property int farewellDurationMs: 0
    property int farewellWindowCount: 0
    property bool effectPlayed: false

    // Emitted once the scrim is fully black; ControlCenterService turns it into
    // the actual daemon session action.
    signal commitRequested(string kind)
    // Emitted whenever a departure ends without committing (abort, failed
    // commit, watchdog forced a rollback): the desktop is interactive again.
    signal aborted()
    signal previewFinished()

    // ── Sequence timings (ms) ───────────────────────────────────────────────
    // 120: reduced-motion hold before the commit (no effect, no fade at all)
    readonly property int reducedMotionHoldMs: 120
    // 260: black scrim after the window farewell finished
    readonly property int commitScrimMs: 260
    // 520: plain fallback fade when the effect is unavailable
    readonly property int fallbackFadeMs: 520
    // 240: rollback from black after an abort or a failed commit
    readonly property int rollbackMs: 240
    // Preview only: black 220 -> hold 200 -> fade back 320
    readonly property int previewScrimMs: 220
    readonly property int previewHoldMs: 200
    readonly property int previewRestoreMs: 320
    // 2500: hard ceiling on the whole sequence; the commit is requested even if
    // the daemon never answers
    readonly property int watchdogMs: 2500
    // 60: settle margin after the effect's own reported duration so the last
    // faded window cannot pop back before the compositor has repainted
    readonly property int effectSettleMs: 60

    // ── Internal state ──────────────────────────────────────────────────────
    property bool _committed: false
    property string _scrimPurpose: ""
    property int _requestSerial: 0

    function _normalizedKind(value) {
        const text = String(value || "")
        return text === "poweroff" || text === "reboot" || text === "logout"
            ? text : ""
    }

    // The three destructive session entries call this and then return; the
    // commit arrives later, from commitRequested. Returns false when another
    // departure is already running so a double click cannot start two.
    function begin(kindValue) {
        const normalized = _normalizedKind(kindValue)
        if (normalized === "" || active)
            return false
        _start(normalized, false)
        return true
    }

    // Preview runs the exact shell sequence but stops before the commit; the
    // effect restores its windows itself (kind "preview").
    function preview(kindValue) {
        if (active)
            return false
        _start(_normalizedKind(kindValue) || "poweroff", true)
        return true
    }

    function abort() {
        if (!active)
            return false
        _beginRollback()
        return true
    }

    // ControlCenterService reports the daemon session action failed. The screen
    // is already black, so fade back and let the caller show lastSessionError.
    function commitFailed() {
        if (!active || previewing || !_committed)
            return false
        _beginRollback()
        return true
    }

    function snapshot() {
        return JSON.stringify({
            active: active,
            previewing: previewing,
            phase: phase,
            kind: kind,
            scrimOpacity: Math.round(scrimOpacity * 1000) / 1000,
            committed: _committed,
            effectPlayed: effectPlayed,
            durationMs: farewellDurationMs,
            windowCount: farewellWindowCount,
            reduceMotion: !!AppTheme.reduceMotion,
            watchdogRunning: _watchdog.running
        })
    }

    // ── Sequence ────────────────────────────────────────────────────────────
    function _start(kindValue, isPreview) {
        _requestSerial += 1
        _stopTimers()
        _scrimAnimation.stop()
        active = true
        previewing = isPreview
        kind = kindValue
        scrimOpacity = 0
        effectPlayed = false
        farewellDurationMs = 0
        farewellWindowCount = 0
        _committed = false
        _scrimPurpose = ""
        phase = isPreview ? "preview-requesting" : "requesting"
        _watchdog.restart()
        if (isPreview) {
            _requestEffect("preview")
            return
        }
        if (AppTheme.reduceMotion) {
            // Reduced motion skips the compositor animation entirely: the screen
            // is black at once and the commit waits one short beat so the
            // session action does not race the very last compositor frame.
            phase = "reduced-motion"
            scrimOpacity = 1
            _reducedTimer.restart()
            return
        }
        _requestEffect(kindValue)
    }

    function _requestEffect(effectKind) {
        const serial = _requestSerial
        // Unknown capability probe result cannot rule the effect out (the probe
        // may still be in flight), but a completed probe that does not list
        // session.farewell means this daemon has no effect to run: do not pay a
        // request round trip for an op we know is unknown.
        if (PlatformClient.capabilityProbeComplete
                && !PlatformClient.supports("session.farewell")) {
            _applyEffectResult(false, 0, 0)
            return
        }
        PlatformClient.request("session.farewell", { kind: effectKind }, function(response) {
            if (!active || serial !== _requestSerial)
                return
            const result = (response && response.result) || ({})
            const played = !!(response && response.ok && result.played === true)
            _applyEffectResult(played,
                played ? Math.max(0, Number(result.durationMs) || 0) : 0,
                played ? Math.max(0, Number(result.windowCount) || 0) : 0)
        })
    }

    function _applyEffectResult(played, durationMs, windowCount) {
        effectPlayed = played
        farewellDurationMs = durationMs
        farewellWindowCount = windowCount
        if (previewing) {
            phase = played ? "preview-playing" : "preview-fallback"
            _previewBlackTimer.interval = played
                ? durationMs + effectSettleMs : 0
            _previewBlackTimer.restart()
            return
        }
        if (!played) {
            // No effect (absent, refused, or the daemon never answered): the
            // session still has to end, so fade to black on our own and commit.
            phase = "fallback-fade"
            _fadeScrim(1, fallbackFadeMs, "commit")
            return
        }
        phase = "window-farewell"
        _holdTimer.interval = durationMs + effectSettleMs
        _holdTimer.restart()
    }

    function _beginCommitFade() {
        if (!active || previewing)
            return
        phase = "scrim-in"
        _fadeScrim(1, commitScrimMs, "commit")
    }

    function _commit() {
        if (!active || previewing || _committed)
            return
        _committed = true
        phase = "committed"
        _scrimPurpose = ""
        _stopTimers()
        _scrimAnimation.stop()
        scrimOpacity = 1
        commitRequested(kind)
    }

    function _beginRollback() {
        _stopTimers()
        phase = "rolling-back"
        _restoreEffectWindows()
        _fadeScrim(0, rollbackMs, "rollback")
    }

    // The commit failed (or an IPC abort arrived) while the compositor still
    // hides the windows at zero opacity. The effect has its own 10s safety net,
    // but a desktop whose windows are missing for ten seconds is not usable, so
    // ask it to fade them back immediately. Fire and forget: the scrim rollback
    // must not wait for the compositor, and previews restore themselves.
    function _restoreEffectWindows() {
        if (!effectPlayed || previewing || !PlatformClient.supports("session.farewell"))
            return
        PlatformClient.request("session.farewell", { kind: "restore" }, function(response) {
            if (!response?.ok)
                console.warn("[SessionDeparture] effect restore request failed")
        })
    }

    function _finishRollback() {
        const wasPreview = previewing
        _reset()
        if (wasPreview)
            previewFinished()
        else
            aborted()
    }

    // ── Preview-only sequence ───────────────────────────────────────────────
    function _beginPreviewFade() {
        if (!active || !previewing)
            return
        phase = "preview-scrim"
        _fadeScrim(1, previewScrimMs, "preview-in")
    }

    function _beginPreviewRestore() {
        if (!active || !previewing)
            return
        phase = "preview-restore"
        _fadeScrim(0, previewRestoreMs, "preview-out")
    }

    function _finishPreview() {
        if (!active)
            return
        _reset()
        previewFinished()
    }

    // ── Scrim animation plumbing ────────────────────────────────────────────
    // Duration is scaled by the remaining span so an abort mid-fade rolls back
    // proportionally instead of always waiting the full 240ms.
    function _fadeScrim(targetOpacity, durationMs, purpose) {
        _scrimPurpose = purpose
        _scrimAnimation.stop()
        _scrimAnimation.from = scrimOpacity
        _scrimAnimation.to = targetOpacity
        _scrimAnimation.duration = Math.max(1,
            Math.round(durationMs * Math.abs(targetOpacity - scrimOpacity)))
        _scrimAnimation.start()
    }

    function _onScrimFinished() {
        const purpose = _scrimPurpose
        _scrimPurpose = ""
        if (!active)
            return
        if (purpose === "commit") {
            _commit()
            return
        }
        if (purpose === "rollback") {
            _finishRollback()
            return
        }
        if (purpose === "preview-in") {
            phase = "preview-hold"
            _previewHoldTimer.restart()
            return
        }
        if (purpose === "preview-out")
            _finishPreview()
    }

    // ── Watchdog and reset ──────────────────────────────────────────────────
    function _onWatchdog() {
        if (!active)
            return
        console.warn("[SessionDeparture] watchdog reached in phase " + phase)
        if (previewing) {
            _finishPreview()
            return
        }
        // Guarantee the session ends: snap to black and commit. A departure that
        // stalled waiting for the effect must never leave the user stuck on a
        // half-faded desktop.
        phase = "watchdog-commit"
        _scrimPurpose = ""
        _stopTimers()
        _scrimAnimation.stop()
        scrimOpacity = 1
        _commit()
    }

    function _reset() {
        _requestSerial += 1
        _stopTimers()
        _scrimAnimation.stop()
        _scrimPurpose = ""
        active = false
        previewing = false
        phase = "idle"
        kind = ""
        scrimOpacity = 0
        effectPlayed = false
        farewellDurationMs = 0
        farewellWindowCount = 0
        _committed = false
    }

    function _stopTimers() {
        _holdTimer.stop()
        _reducedTimer.stop()
        _previewBlackTimer.stop()
        _previewHoldTimer.stop()
        _watchdog.stop()
    }

    // ── Child objects ───────────────────────────────────────────────────────
    property Timer _holdTimer: Timer {
        repeat: false
        onTriggered: departure._beginCommitFade()
    }

    property Timer _reducedTimer: Timer {
        interval: departure.reducedMotionHoldMs
        repeat: false
        onTriggered: departure._commit()
    }

    property Timer _previewBlackTimer: Timer {
        repeat: false
        onTriggered: departure._beginPreviewFade()
    }

    property Timer _previewHoldTimer: Timer {
        interval: departure.previewHoldMs
        repeat: false
        onTriggered: departure._beginPreviewRestore()
    }

    property Timer _watchdog: Timer {
        interval: departure.watchdogMs
        repeat: false
        onTriggered: departure._onWatchdog()
    }

    property NumberAnimation _scrimAnimation: NumberAnimation {
        target: departure
        property: "scrimOpacity"
        easing.type: Easing.InOutCubic
        duration: departure.commitScrimMs
        onFinished: departure._onScrimFinished()
    }
}
