import QtQuick
import QtTest
import "."
TestCase {
    name: "MediaService"
    MprisPlayer { id: player }
    MprisPlayer { id: otherPlayer; dbusName: "org.mpris.MediaPlayer2.z" }
    function init() {
        player.canControl = true
        otherPlayer.canControl = true
        player.trackTitle = ""
        otherPlayer.trackTitle = ""
        otherPlayer.trackArtist = ""
    }
    function cleanup() {
        MediaService._playerRefs = []
        MediaService._updateActivePlayer()
    }
    function test_controllability_data() {
        return [
            { tag: "playing-controllable", a: 1, b: 1, ca: false, cb: true, expected: 1 },
            { tag: "paused-controllable", a: 2, b: 2, ca: false, cb: true, expected: 1 },
            { tag: "stopped-controllable", a: 0, b: 0, ca: false, cb: true, expected: 1 },
            { tag: "playing-before-controllable-paused", a: 1, b: 2, ca: false, cb: true, expected: 0 },
            { tag: "paused-before-controllable-stopped", a: 2, b: 0, ca: false, cb: true, expected: 0 },
            { tag: "both-controllable-stable-name", a: 1, b: 1, ca: true, cb: true, expected: 0 },
            { tag: "playing-title-versus-bluetooth-proxy", a: 1, b: 1, ca: true, cb: true, tb: "Track", expected: 1 },
            { tag: "paused-artist-versus-proxy", a: 2, b: 2, ca: true, cb: true, artistB: "Artist", expected: 1 },
            { tag: "controllable-before-readonly-title", a: 1, b: 1, ca: true, cb: false, tb: "Track", expected: 0 },
            { tag: "playing-before-paused-title", a: 1, b: 2, ca: true, cb: true, tb: "Track", expected: 0 },
            { tag: "both-have-titles-stable-name", a: 1, b: 1, ca: true, cb: true, ta: "A", tb: "B", expected: 0 },
            { tag: "both-readonly-stable-name", a: 1, b: 1, ca: false, cb: false, expected: 0 },
            { tag: "controllable-name-first", a: 1, b: 1, ca: true, cb: false, expected: 0 }
        ]
    }
    function test_controllability(data) {
        player.dbusName = "org.mpris.MediaPlayer2.a"
        player.playbackState = data.a
        otherPlayer.playbackState = data.b
        player.isPlaying = data.a === 1
        otherPlayer.isPlaying = data.b === 1
        player.canControl = data.ca
        otherPlayer.canControl = data.cb
        player.trackTitle = data.ta ?? ""
        otherPlayer.trackTitle = data.tb ?? ""
        otherPlayer.trackArtist = data.artistB ?? ""
        for (const refs of [[otherPlayer, player], [player, otherPlayer]]) {
            MediaService._playerRefs = refs
            MediaService._updateActivePlayer()
            compare(MediaService.activePlayer, data.expected === 0 ? player : otherPlayer)
            compare(MediaService.hasPlayingPlayer, data.a === 1 || data.b === 1)
        }
        MediaService._playerRefs = [player]
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, player)
    }
    function test_selectionOrder() {
        player.dbusName = "org.mpris.MediaPlayer2.a"
        player.isPlaying = false
        otherPlayer.isPlaying = true
        player.playbackState = 2
        otherPlayer.playbackState = 1
        MediaService._playerRefs = [otherPlayer, player]
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, otherPlayer)
        // Pausing it must not hand the controls to one paused earlier.
        otherPlayer.isPlaying = false
        otherPlayer.playbackState = 2
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, otherPlayer)
        // A paused player still comes before a stopped one.
        otherPlayer.playbackState = 0
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, player)
        player.playbackState = 0
        otherPlayer.playbackState = 0
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, player)
        otherPlayer.playbackState = 2
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, otherPlayer)
        // The one that starts to play takes over.
        player.isPlaying = true
        player.playbackState = 1
        MediaService._updateActivePlayer()
        compare(MediaService.activePlayer, player)
        player.isPlaying = false
        MediaService._playerRefs = []
        MediaService._updateActivePlayer()
    }
    function test_currentLyric() {
        MediaService.activePlayer = player
        player.position = 0
        player.metadata = ({"xesam:asText":"[00:01]first\n[00:03]\n[00:05]last"})
        compare(MediaService.currentLyric, "")
        player.position = 1.5
        compare(MediaService.currentLyric, "first")
        player.position = 3
        compare(MediaService.currentLyric, "")
        player.position = 8
        compare(MediaService.currentLyric, "last")
        player.position = 2
        compare(MediaService.currentLyric, "first")
        player.metadata = ({"xesam:asText":"[00:00]fallback", "kos:currentLyric":""})
        compare(MediaService.currentLyric, "")
        player.metadata = ({"xesam:asText":"plain lyrics"})
        compare(MediaService.currentLyric, "plain lyrics")
        MediaService.activePlayer = null
        compare(MediaService.currentLyric, "")
    }
}
