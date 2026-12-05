pragma Singleton
import QtQuick
import qs.desktop.modules.deskcenter
import "TimedLyrics.mjs" as TimedLyrics
import Quickshell.Services.Mpris

// ────────────────────────────────────────────────────────────────
// MediaService — Shared MPRIS player selection, metadata and controls.
// Used by the Dock, control center, desktop music widget and desktop lyrics.
//
// Uses a hidden Repeater to capture MprisPlayer references since
// Quickshell's UntypedObjectModel doesn't support .get(index).
// The Repeater delegate stores each player in a JS array.
// ────────────────────────────────────────────────────────────────

QtObject {
    id: svc

    // ── Active player ──
    property MprisPlayer activePlayer: null
    property bool hasPlayer: activePlayer !== null
    // Playing controls player priority; visibility uses hasPlayer so paused
    // and buffering sessions remain available for resume.
    property bool hasPlayingPlayer: false
    property var availablePlayers: []
    property string preferredPlayerBusName: ""
    property bool barLyricsActive: false
    property bool _rebuildingPlayers: false
    property int _startupRefreshCount: 0
    // Some MPRIS implementations mutate metadata on the same player object
    // without emitting a trackArtUrl notify signal. Consumers bind this
    // revision to refresh cover art and palettes after a track change.
    property int metadataRevision: 0

    // ── External lyrics (resolved via kos-data-service) & per-track offset ──
    property var externalLyrics: null
    property string externalLyricsTrackKey: ""
    property var _lyricOffsets: ({})
    property int lyricOffsetMs: 0

    // ── High-precision local clock interpolation (SPlayer-Next NowPlayingSync) ──
    // Anchors on MPRIS position with a 300ms drift threshold so periodic polls
    // never interrupt smooth 60/120fps scrolling or karaoke sweeps.
    property real _anchorPosMs: 0
    property real _anchorWallMs: 0
    property bool _anchorReady: false
    property real _playbackRate: 1.0
    property real _currentPosMs: 0
    property int _frameLineIndex: -1
    property int _lastMprisPositionSeq: 0
    readonly property string playbackStatus: {
        const revision = metadataRevision
        return metadataString("kos:playbackStatus")
    }
    readonly property bool loading: {
        const revision = metadataRevision
        return metadataString("kos:playbackState") === "Loading"
    }
    property string _metadataSignature: ""
    readonly property string _lyricText: {
        const revision = metadataRevision
        return metadataString("xesam:asText")
    }
    // Presence matters: an empty KOS line intentionally clears an interlude.
    readonly property bool _hasLiveLyrics: {
        const revision = metadataRevision
        return activePlayer?.metadata?.["kos:currentLyric"] !== undefined
            && activePlayer?.metadata?.["kos:currentLyric"] !== null
    }
    readonly property string currentTrackKey: {
        const revision = metadataRevision
        const title = String(activePlayer?.trackTitle ?? "").trim().toLowerCase()
        const artist = String(activePlayer?.trackArtist ?? "").trim().toLowerCase()
        if (!title && !artist) return ""
        const durSec = Math.round(Number(activePlayer?.length ?? 0))
        return title + "|" + artist + "|" + durSec
    }
    readonly property var _parsedLrcRich: TimedLyrics.parseRich(_lyricText)
    readonly property var _lyricLines: TimedLyrics.parse(_lyricText)
    readonly property bool _usingExternalLyrics: !_hasLiveLyrics
        && _lyricLines.length === 0
        && externalLyrics !== null
        && externalLyricsTrackKey === currentTrackKey
        && Array.isArray(externalLyrics.lines)
        && externalLyrics.lines.length > 0
    readonly property var richLines: {
        if (_parsedLrcRich.lines.length > 0) return _parsedLrcRich.lines
        if (_usingExternalLyrics) return externalLyrics.lines
        return []
    }
    readonly property bool currentWordTimed: {
        if (_parsedLrcRich.lines.length > 0) return _parsedLrcRich.wordTimed
        if (_usingExternalLyrics) return Boolean(externalLyrics.wordTimed)
        return false
    }
    readonly property string resolvedLyricsSource: {
        if (_hasLiveLyrics) return "mpris-live"
        if (_parsedLrcRich.lines.length > 0) return "mpris-lrc"
        if (_usingExternalLyrics) return String(externalLyrics.source ?? "external")
        return "none"
    }
    readonly property bool needsExternalLyrics: hasPlayer
        && currentTrackKey.length > 0
        && !_hasLiveLyrics
        && _lyricLines.length === 0
    readonly property int _lyricIndex: TimedLyrics.indexAt(_lyricLines, activePlayer?.position ?? 0)
    readonly property int currentRichIndex: {
        if (richLines.length === 0) return -1
        if (_frameLineIndex >= 0 && _frameLineIndex < richLines.length)
            return _frameLineIndex
        const posMs = ((activePlayer?.position ?? 0) * 1000) + lyricOffsetMs
        return TimedLyrics.pickAdvanceOnEndIndex(richLines, posMs)
    }
    readonly property var currentRichLine: (currentRichIndex >= 0 && currentRichIndex < richLines.length)
        ? richLines[currentRichIndex] : null
    // Any lyric source counts: KOS live lines, LRC-timed, external resolved or
    // untimed plain text.
    readonly property bool lyricsAvailable: _hasLiveLyrics || _lyricText.length > 0 || _usingExternalLyrics
    readonly property bool desktopLyricsAllowed: {
        const revision = metadataRevision
        return metadataString("kos:desktopLyricsEnabled") !== "false"
    }
    readonly property string currentLyric: {
        const revision = metadataRevision
        if (_hasLiveLyrics) return metadataString("kos:currentLyric")
        if (_lyricLines.length) return _lyricIndex < 0 ? "" : _lyricLines[_lyricIndex].text
        if (_usingExternalLyrics) return currentRichLine ? currentRichLine.text : ""
        return _lyricText
    }
    readonly property string nextLyric: {
        const revision = metadataRevision
        if (_hasLiveLyrics) return metadataString("kos:nextLyric")
        if (_lyricLines.length) return _lyricLines[_lyricIndex + 1]?.text ?? ""
        if (_usingExternalLyrics) return richLines[currentRichIndex + 1]?.text ?? ""
        return ""
    }
    readonly property bool _anyLyricsConsumerActive:
        (DeskCenterConfigService.desktopLyricsActive && svc.desktopLyricsAllowed)
        || svc.barLyricsActive

    function currentPositionMs() {
        if (_anchorReady) {
            const playing = Boolean(activePlayer?.isPlaying)
            const elapsed = playing ? Math.max(0, Date.now() - _anchorWallMs) * _playbackRate : 0
            return _anchorPosMs + elapsed + lyricOffsetMs
        }
        return ((activePlayer?.position ?? 0) * 1000) + lyricOffsetMs
    }

    function _syncClockAnchor(forceReset) {
        const player = activePlayer
        if (!player) {
            _anchorReady = false
            _currentPosMs = 0
            _frameLineIndex = -1
            return
        }
        const rawPosMs = Math.max(0, Number(player.position ?? 0) * 1000)
        const now = Date.now()
        const playing = Boolean(player.isPlaying)
        const nextRate = Number(player.rate) > 0 ? Number(player.rate) : 1.0
        if (nextRate !== _playbackRate && _anchorReady && playing) {
            _anchorPosMs += Math.max(0, now - _anchorWallMs) * _playbackRate
            _anchorWallMs = now
        }
        _playbackRate = nextRate
        if (forceReset || !_anchorReady || !playing) {
            _anchorPosMs = rawPosMs
            _anchorWallMs = now
            _anchorReady = true
        } else {
            const projected = _anchorPosMs + Math.max(0, now - _anchorWallMs) * _playbackRate
            const diff = rawPosMs - projected
            // Ignore small MPRIS quantization lag so periodic polls never snap
            // backwards by 1 line and trigger duplicate scroll/roll flicker.
            if (diff > 800 || diff < -1500) {
                _anchorPosMs = rawPosMs
                _anchorWallMs = now
            }
        }
        _currentPosMs = currentPositionMs()
        if (richLines.length > 0) {
            const idx = TimedLyrics.pickAdvanceOnEndIndex(richLines, _currentPosMs)
            if (idx !== _frameLineIndex) _frameLineIndex = idx
        } else {
            _frameLineIndex = -1
        }
    }

    function setExternalLyrics(trackKey, snapshot) {
        if (!trackKey || trackKey !== currentTrackKey) return
        externalLyricsTrackKey = trackKey
        externalLyrics = snapshot
        _frameLineIndex = -1
        _syncClockAnchor(true)
    }

    function selectPlayer(dbusName) {
        preferredPlayerBusName = String(dbusName ?? "")
        _updateActivePlayer()
    }

    function adjustLyricOffset(deltaMs) {
        const key = currentTrackKey
        if (!key) return
        const next = Math.max(-60000, Math.min(60000, lyricOffsetMs + Math.trunc(deltaMs)))
        const copy = Object.assign({}, _lyricOffsets)
        if (next === 0) delete copy[key]
        else copy[key] = next
        _lyricOffsets = copy
        lyricOffsetMs = next
        _syncClockAnchor(false)
    }

    function resetLyricOffset() {
        adjustLyricOffset(-lyricOffsetMs)
    }

    onCurrentTrackKeyChanged: {
        lyricOffsetMs = _lyricOffsets[currentTrackKey] ?? 0
        if (externalLyricsTrackKey !== currentTrackKey) {
            externalLyrics = null
            externalLyricsTrackKey = ""
        }
        _frameLineIndex = -1
        _syncClockAnchor(true)
    }

    onActivePlayerChanged: {
        _frameLineIndex = -1
        _syncClockAnchor(true)
    }

    property Connections _activePlayerClockConnections: Connections {
        target: svc.activePlayer
        ignoreUnknownSignals: true
        function onPositionChanged() { svc._syncClockAnchor(false) }
        function onPlaybackStateChanged() { svc._syncClockAnchor(true) }
        function onRateChanged() { svc._syncClockAnchor(false) }
    }

    property FrameAnimation _lyricFrameClock: FrameAnimation {
        running: svc._anyLyricsConsumerActive
            && svc.activePlayer !== null
            && svc.activePlayer.isPlaying
            && svc.richLines.length > 0
        onTriggered: {
            const posMs = svc.currentPositionMs()
            svc._currentPosMs = posMs
            const idx = TimedLyrics.pickAdvanceOnEndIndex(svc.richLines, posMs)
            if (idx !== svc._frameLineIndex)
                svc._frameLineIndex = idx
        }
    }

    // MPRIS position is lazy (the Dock music popup pokes it on the same terms):
    // poll the player only while timed lyrics are enabled, never while idle.
    property Timer lyricPositionTimer: Timer {
        interval: 500
        repeat: true
        running: svc._anyLyricsConsumerActive
            && svc.activePlayer !== null && svc.activePlayer.isPlaying
            && svc.activePlayer.positionSupported
            && !svc._hasLiveLyrics && (svc._lyricLines.length > 0 || svc._usingExternalLyrics)
        onTriggered: svc.activePlayer.positionChanged()
    }

    function metadataString(key) {
        const metadata = activePlayer?.metadata
        let value = metadata ? metadata[key] : null
        for (let depth = 0; depth < 4 && value !== null
                && typeof value === "object" && value.value !== undefined; depth++)
            value = value.value
        return value === null || value === undefined ? "" : String(value)
    }

    // ── Player tracking via Repeater ──
    property var _playerRefs: []

    // Hidden Repeater — one delegate per MPRIS player, captures the
    // actual MprisPlayer QObject via modelData into _playerRefs.
    property Repeater _playerRepeater: Repeater {
        // Rebuilding is used after a QML reload: MPRIS can be ready before
        // its model emits another change, leaving a fresh shell with no
        // delegates unless we explicitly recapture its current contents.
        model: svc._rebuildingPlayers ? [] : Mpris.players
        delegate: Item {
            id: delegate
            readonly property MprisPlayer player: modelData
            Component.onCompleted: {
                const refs = svc._playerRefs
                refs.push(player)
                svc._playerRefs = refs  // trigger change notification
                svc._updateActivePlayer()
            }
            Component.onDestruction: {
                const refs = svc._playerRefs.filter(p => p !== player)
                svc._playerRefs = refs
                svc._updateActivePlayer()
            }
            // Playback can begin in a player that is not currently selected
            // as active. Listen to every MPRIS player so the Dock information
            // slot immediately enters or leaves its carousel in that case.
            Connections {
                target: delegate.player
                ignoreUnknownSignals: true
                function onPlaybackStateChanged() { svc._updateActivePlayer() }
                function onCanControlChanged() { svc._updateActivePlayer() }
                function onMetadataChanged() {
                    svc._updateActivePlayer()
                    svc.refreshMetadata()
                }
            }
        }
    }

    function refreshPlayers() {
        _playerRefs = []
        activePlayer = null
        hasPlayingPlayer = false
        _rebuildingPlayers = true
        playerRebuildTimer.restart()
    }

    function refreshMetadata() {
        const player = activePlayer
        const signature = [player?.trackArtUrl ?? "", player?.trackTitle ?? "",
            player?.trackArtist ?? "", metadataString("kos:currentLyric"),
            metadataString("kos:nextLyric"), metadataString("xesam:asText"),
            metadataString("kos:playbackStatus"),
            metadataString("kos:playbackState"), metadataString("kos:desktopLyricsEnabled"), player?.isPlaying ?? false].join("\u001f")
        if (signature !== _metadataSignature) {
            _metadataSignature = signature
            metadataRevision++
        }
    }

    property Timer playerRebuildTimer: Timer {
        interval: 120
        repeat: false
        onTriggered: svc._rebuildingPlayers = false
    }
    property Timer startupRefreshTimer: Timer {
        interval: 600
        repeat: true
        running: svc._startupRefreshCount < 4
        onTriggered: {
            svc._startupRefreshCount++
            if (!svc.activePlayer)
                svc.refreshPlayers()
        }
    }
    property Timer metadataRefreshTimer: Timer {
        interval: 500
        repeat: true
        running: svc.activePlayer !== null
        onTriggered: svc.refreshMetadata()
    }
    Component.onCompleted: startupRefreshTimer.start()

    // ── Select the best active player ──
    // Playing > paused > any. Within a state, prefer a controllable
    // session; Bluetooth proxies can be controllable but have no track info.
    function _updateActivePlayer() {
        const refs = svc._playerRefs.slice().sort((a, b) => {
            const aControllable = a?.canControl !== false
            const bControllable = b?.canControl !== false
            if (aControllable !== bControllable)
                return aControllable ? -1 : 1
            if (aControllable && bControllable) {
                const aHasTrack = Boolean(a?.trackTitle || a?.trackArtist)
                const bHasTrack = Boolean(b?.trackTitle || b?.trackArtist)
                if (aHasTrack !== bHasTrack)
                    return aHasTrack ? -1 : 1
            }
            return String(a?.dbusName ?? "").localeCompare(String(b?.dbusName ?? ""))
        })
        if (!refs || refs.length === 0) {
            availablePlayers = []
            activePlayer = null
            hasPlayingPlayer = false
            return
        }

        availablePlayers = refs.map(p => ({
            dbusName: String(p?.dbusName ?? ""),
            identity: String(p?.identity || String(p?.dbusName ?? "").replace("org.mpris.MediaPlayer2.", "")),
            isPlaying: Boolean(p?.isPlaying),
            trackTitle: String(p?.trackTitle ?? ""),
            trackArtist: String(p?.trackArtist ?? "")
        }))

        // 0. Honor manual player selection if still present
        if (preferredPlayerBusName) {
            for (let i = 0; i < refs.length; i++) {
                const p = refs[i]
                if (p && String(p.dbusName ?? "") === preferredPlayerBusName) {
                    activePlayer = p
                    hasPlayingPlayer = refs.some(item => Boolean(item?.isPlaying))
                    refreshMetadata()
                    return
                }
            }
        }

        // 1. Prefer a playing player
        for (let i = 0; i < refs.length; i++) {
            const p = refs[i]
            if (p && p.isPlaying) {
                activePlayer = p
                hasPlayingPlayer = true
                refreshMetadata()
                return
            }
        }

        hasPlayingPlayer = false

        // 2. Fall back to a paused player
        for (let i = 0; i < refs.length; i++) {
            const p = refs[i]
            if (p && p.playbackState === MprisPlaybackState.Paused) {
                activePlayer = p
                refreshMetadata()
                return
            }
        }

        // 3. Any player
        activePlayer = refs[0] || null
        refreshMetadata()
    }

    // ── Playback helpers ──
    function togglePlayPause() {
        if (!activePlayer) return
        if (activePlayer.isPlaying || loading) {
            activePlayer.pause()
        } else {
            activePlayer.play()
        }
    }

    function next() {
        activePlayer?.next()
    }

    function previous() {
        activePlayer?.previous()
    }

}
