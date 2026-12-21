import QtQuick
import QtMultimedia
import Quickshell.Io

// Bundled Tri-tone or user-selected local audio file, with no network requests
// or silent pre-roll. QtMultimedia is the normal path; `pw-play` keeps the
// sound alive when the multimedia backend is missing or fails to decode.
QtObject {
    id: root
    property bool busy: false
    property string customSoundPath: ""
    property real volume: 0.7
    property bool _fallbackToDefault: false

    readonly property url defaultSourceUrl: Qt.resolvedUrl("sounds/notification.wav")
    readonly property string defaultSoundPath:
        decodeURIComponent(String(defaultSourceUrl).replace(/^file:\/\//, ""))

    function _pathToFileUrl(localPath) {
        let normalized = String(localPath || "").trim()
        if (normalized.startsWith("file://"))
            normalized = normalized.slice(7)
        if (!normalized.startsWith("/")) return root.defaultSourceUrl
        return "file://" + normalized.split("/").map(seg => encodeURIComponent(seg)).join("/")
    }

    readonly property bool hasCustomSource: String(customSoundPath || "").trim().startsWith("/")
    readonly property url activeSourceUrl:
        (!_fallbackToDefault && hasCustomSource) ? _pathToFileUrl(customSoundPath) : defaultSourceUrl
    readonly property string activeSoundPath:
        (!_fallbackToDefault && hasCustomSource)
            ? String(customSoundPath).trim().replace(/^file:\/\//, "")
            : defaultSoundPath

    onCustomSoundPathChanged: {
        _fallbackToDefault = false
        if (busy) cancel()
    }

    property MediaPlayer player: MediaPlayer {
        source: root.activeSourceUrl
        audioOutput: AudioOutput { volume: Math.max(0, Math.min(1, root.volume)) }
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.EndOfMedia)
                root.cancel()
        }
        onErrorOccurred: (error, errorString) => {
            console.warn("[NotificationSoundService] QtMultimedia unavailable, falling back to pw-play: " + errorString)
            root.playFallback()
        }
    }
    property Process fallback: Process {
        command: ["pw-play", "--volume", String(Math.max(0, Math.min(1, root.volume)).toFixed(2)), root.activeSoundPath]
        onExited: (exitCode) => {
            if (exitCode !== 0 && !root._fallbackToDefault && root.hasCustomSource && root.busy) {
                root._fallbackToDefault = true
                fallback.running = true
                return
            }
            root.cancel()
        }
    }
    property Timer deadline: Timer {
        interval: 8000
        onTriggered: root.cancel()
    }
    function play() {
        if (busy) return false
        _fallbackToDefault = false
        busy = true
        deadline.restart()
        player.position = 0
        player.play()
        return true
    }
    function playFallback() {
        if (!busy) return
        player.stop()
        if (!fallback.running)
            fallback.running = true
    }
    function cancel() {
        if (!busy)
            return
        busy = false
        deadline.stop()
        player.stop()
        if (fallback.running)
            fallback.running = false
    }
}
