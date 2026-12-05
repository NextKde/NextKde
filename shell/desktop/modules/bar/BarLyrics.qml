import QtQuick
import QtQuick.Effects
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.platform
import "../common/TimedLyrics.mjs" as TimedLyrics
import "../../../shared/qml/i18n"

// Immersive inline top-bar lyrics slot.
// - Follows KOS ambient-quiet philosophy: fades out & collapses to 0 width when
//   idle or paused beyond the quiet timeout, with zero opaque black capsule.
// - Inherits adaptive Bar ink & outline so it blends into transparent, frosted,
//   and maximized-window tinted top bars.
// - Borrows SPlayer-Next's fluid clock interpolation, single-direction singing
//   scroll, and soft karaoke sweep; plus lyrics-on-panel's player switcher and
//   configurable hover/always playback controls.
Item {
    id: root

    property real maximumWidth: 360
    property bool leftSide: false
    readonly property bool popupOpen: lyricsPopup.requestedOpen

    // Ambient-quiet pause timeout (15s): hides gracefully when paused and untouched.
    property bool _pauseTimedOut: false
    property bool _hovered: hoverHandler.hovered || controlsHoverDelayed
    property bool controlsHoverDelayed: false

    readonly property bool featureEnabled: AppearanceConfigService.barShowLyrics
    readonly property bool isPlaying: Boolean(MediaService.activePlayer?.isPlaying)
    readonly property bool hasMedia: MediaService.hasPlayer
        && (MediaService.currentLyric.length > 0
            || String(MediaService.activePlayer?.trackTitle ?? "").length > 0)
    readonly property bool shouldShow: featureEnabled
        && hasMedia
        && (isPlaying || !_pauseTimedOut || _hovered || popupOpen)

    readonly property bool alwaysShowControls: AppearanceConfigService.barLyricsControlsMode === "always"
    readonly property bool controlsVisible: shouldShow && (alwaysShowControls || _hovered || popupOpen)

    readonly property string fallbackTitle: {
        const title = String(MediaService.activePlayer?.trackTitle ?? "").trim()
        const artist = String(MediaService.activePlayer?.trackArtist ?? "").trim()
        if (title && artist) return title + " - " + artist
        return title
    }
    // Only fall back to "Title - Artist" when the track has no lyrics at all
    // or during the intro before the first timed line. Blank interludes inside
    // synced lyrics render a quiet "···" instead of flashing the track title.
    readonly property bool isInterlude: MediaService.lyricsAvailable
        && MediaService.currentLyric.trim().length === 0
        && (MediaService.richLines.length === 0 || MediaService.currentRichIndex >= 0)
    readonly property string displayLine: {
        const line = MediaService.currentLyric.trim()
        if (line.length > 0) return line
        if (isInterlude) return "···"
        return fallbackTitle
    }
    readonly property var currentWords: (!isInterlude
        && MediaService.currentWordTimed
        && MediaService.currentRichLine
        && Array.isArray(MediaService.currentRichLine.words)
        && MediaService.currentRichLine.words.length > 1)
        ? MediaService.currentRichLine.words : []
    readonly property bool usePerWordKaraoke: currentWords.length > 1

    readonly property color barInk: leftSide ? ThemeService.barLeftInk : ThemeService.barInk
    readonly property bool barOutline: (leftSide ? ThemeService.barLeftIsLightInk : ThemeService.barRightIsLightInk)
        && !AppearanceTokens.bar.macStyle

    // Keep MediaService's FrameAnimation alive only while BarLyrics is visible.
    Binding {
        target: MediaService
        property: "barLyricsActive"
        value: root.shouldShow
    }

    Timer {
        id: pauseHideTimer
        interval: 15000
        repeat: false
        onTriggered: root._pauseTimedOut = true
    }

    onIsPlayingChanged: {
        if (isPlaying) {
            pauseHideTimer.stop()
            _pauseTimedOut = false
        } else if (hasMedia) {
            pauseHideTimer.restart()
        }
    }
    onHasMediaChanged: {
        if (!hasMedia) {
            pauseHideTimer.stop()
            _pauseTimedOut = false
        } else if (!isPlaying) {
            pauseHideTimer.restart()
        }
    }

    Timer {
        id: hoverReleaseTimer
        interval: 350
        repeat: false
        onTriggered: root.controlsHoverDelayed = false
    }

    HoverHandler {
        id: hoverHandler
        onHoveredChanged: {
            if (hovered) {
                hoverReleaseTimer.stop()
                root.controlsHoverDelayed = true
                root._pauseTimedOut = false
            } else {
                hoverReleaseTimer.restart()
                if (!root.isPlaying && root.hasMedia)
                    pauseHideTimer.restart()
            }
        }
    }

    // ── Bridge to kos-data-service for multi-source lyric resolution ──
    property string _lastResolveKey: ""
    function requestExternalLyrics() {
        if (!root.featureEnabled || !MediaService.needsExternalLyrics)
            return
        const player = MediaService.activePlayer
        const key = MediaService.currentTrackKey
        if (!player || !key) return
        if (key === _lastResolveKey) return
        _lastResolveKey = key

        const payload = {
            busName: String(player.dbusName ?? ""),
            trackId: String(MediaService.metadataString("mpris:trackid") ?? ""),
            title: String(player.trackTitle ?? ""),
            artist: String(player.trackArtist ?? ""),
            album: String(player.trackAlbum ?? ""),
            durationMs: Math.max(0, Math.round(Number(player.length ?? 0) * 1000)),
            url: String(MediaService.metadataString("xesam:url") ?? ""),
            allowOnline: AppearanceConfigService.barLyricsOnlineFetch
        }
        DataClient.request("lyrics.resolve", payload, function(response) {
            if (!response || !response.ok || !response.result?.lyrics) return
            const snap = response.result.lyrics
            if (snap.status === "ready" && snap.trackKey === MediaService.currentTrackKey) {
                MediaService.setExternalLyrics(snap.trackKey, snap)
            }
        })
    }

    function pullLatestResolvedSnapshot() {
        if (!root.featureEnabled || !MediaService.needsExternalLyrics)
            return
        DataClient.request("lyrics.snapshot", {}, function(response) {
            if (!response || !response.ok || !response.result?.lyrics) return
            const snap = response.result.lyrics
            if (snap.status === "ready" && snap.trackKey === MediaService.currentTrackKey) {
                MediaService.setExternalLyrics(snap.trackKey, snap)
            }
        })
    }

    Connections {
        target: MediaService
        function onCurrentTrackKeyChanged() {
            root._lastResolveKey = ""
            root.requestExternalLyrics()
        }
        function onNeedsExternalLyricsChanged() {
            root.requestExternalLyrics()
        }
    }

    Connections {
        target: AppearanceConfigService
        function onBarLyricsOnlineFetchChanged() {
            root._lastResolveKey = ""
            root.requestExternalLyrics()
        }
        function onBarShowLyricsChanged() {
            if (AppearanceConfigService.barShowLyrics)
                root.requestExternalLyrics()
        }
    }

    Connections {
        target: DataClient
        function onEventReceived(eventName) {
            if (eventName === "lyrics.changed")
                root.pullLatestResolvedSnapshot()
        }
        function onTransportChanged(connected) {
            if (connected) {
                root._lastResolveKey = ""
                root.requestExternalLyrics()
            }
        }
    }

    Component.onCompleted: requestExternalLyrics()

    // ── Sizing (fixed stable slot width so interactive controls never jump) ──
    readonly property string resolvedFontFamily:
        AppearanceConfigService.barLyricsFontFamily.length > 0
            && Qt.fontFamilies().indexOf(AppearanceConfigService.barLyricsFontFamily) >= 0
            ? AppearanceConfigService.barLyricsFontFamily
            : AppearanceTokens.typography.textFamily

    readonly property font lyricFont: Qt.font({
        family: resolvedFontFamily,
        pixelSize: AppearanceConfigService.barLyricsFontSize,
        weight: Font.Medium,
        hintingPreference: Font.PreferFullHinting
    })

    TextMetrics {
        id: lineMetrics
        font: root.lyricFont
        text: root.displayLine
    }

    readonly property string alignmentMode: AppearanceConfigService.barLyricsPosition || "center"
    function alignedTextX(viewportW, contentW) {
        if (alignmentMode === "left") return 0
        if (alignmentMode === "right") return Math.max(0, Math.round(viewportW - contentW))
        return Math.max(0, Math.round((viewportW - contentW) * 0.5))
    }

    readonly property real controlsExpandedWidth: 88
    readonly property real controlsSlotWidth: controlsVisible ? controlsExpandedWidth : 0
    readonly property real inlineIconAdvance: 17
    readonly property real stableSlotWidth: Math.min(maximumWidth, 520)
    readonly property real targetWidth: shouldShow ? stableSlotWidth : 0

    implicitWidth: targetWidth
    implicitHeight: 24
    width: implicitWidth
    height: implicitHeight
    opacity: shouldShow ? 1 : 0
    visible: opacity > 0.01 && maximumWidth >= 72
    clip: true

    Behavior on implicitWidth {
        NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
    }
    Behavior on opacity {
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }

    // Anchored layout: controls pinned right (never jump), lyric viewport fills
    // the generous remaining width with the music note icon sitting inline
    // directly in front of the lyric text.
    Item {
        id: contentContainer
        anchors.fill: parent

        // ── Fluid Lyric Viewport with inline note icon, vertical roll, single-direction scroll & edge fade ──
        Item {
            id: lyricViewport
            anchors.left: parent.left
            anchors.right: controlsSlot.left
            anchors.rightMargin: controlsSlot.width > 1 ? 8 : 0
            anchors.verticalCenter: parent.verticalCenter
            height: 22
            clip: true

            readonly property real totalContentWidth: root.inlineIconAdvance + lineMetrics.advanceWidth
            readonly property bool overflows: totalContentWidth > width + 1
            property real scrollX: 0
            property real livePosMs: 0
            property real _lastPosMs: 0

            FrameAnimation {
                id: scrollAndSweepClock
                running: root.visible && root.isPlaying && MediaService.currentRichLine !== null
                    && (lyricViewport.overflows || root.usePerWordKaraoke)
                onTriggered: {
                    const line = MediaService.currentRichLine
                    if (!line) return
                    const posMs = MediaService.currentPositionMs()
                    lyricViewport.livePosMs = posMs

                    // Hold horizontal scroll steady during vertical line-roll entry.
                    if (lineRollAnim.running) {
                        lyricViewport._lastPosMs = posMs
                        return
                    }

                    if (lyricViewport.overflows) {
                        const targetX = TimedLyrics.computeLyricScrollOffset(
                            line, posMs, lyricViewport.width, incomingRow.implicitWidth
                        )
                        const userSeekedBack = posMs < lyricViewport._lastPosMs - 800
                        // Monotonic forward scroll within a line prevents start/end bounce flicker.
                        if (userSeekedBack || targetX < lyricViewport.scrollX)
                            lyricViewport.scrollX = targetX
                    } else if (lyricViewport.scrollX !== 0) {
                        lyricViewport.scrollX = 0
                    }
                    lyricViewport._lastPosMs = posMs
                }
            }

            // Dual-layer vertical line roll (zero queue on rapid seek)
            property string _activeText: ""
            function updateLineText(nextText, animate) {
                if (nextText === _activeText) return
                lineRollAnim.stop()
                outgoingText.text = _activeText
                outgoingLayer.y = 0
                outgoingLayer.opacity = 0
                _activeText = nextText
                incomingText.text = nextText
                lyricViewport.scrollX = 0
                lyricViewport.livePosMs = MediaService.currentPositionMs()
                lyricViewport._lastPosMs = lyricViewport.livePosMs
                incomingLayer.y = 0
                incomingLayer.opacity = 1
                if (animate && root.visible && outgoingText.text.length > 0 && nextText.length > 0)
                    lineRollAnim.start()
            }

            Connections {
                target: root
                function onDisplayLineChanged() { lyricViewport.updateLineText(root.displayLine, true) }
            }
            Component.onCompleted: updateLineText(root.displayLine, false)

            ParallelAnimation {
                id: lineRollAnim
                NumberAnimation { target: incomingLayer; property: "y"; from: 12; to: 0; duration: 260; easing.type: Easing.OutCubic }
                NumberAnimation { target: incomingLayer; property: "opacity"; from: 0; to: 1; duration: 220; easing.type: Easing.OutCubic }
                NumberAnimation { target: outgoingLayer; property: "y"; from: 0; to: -12; duration: 260; easing.type: Easing.OutCubic }
                NumberAnimation { target: outgoingLayer; property: "opacity"; from: 0.9; to: 0; duration: 200; easing.type: Easing.OutCubic }
            }

            Item {
                id: maskedTextContent
                anchors.fill: parent
                layer.enabled: lyricViewport.overflows
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: edgeFadeMask
                }

                Item {
                    id: outgoingLayer
                    x: lyricViewport.overflows ? 0
                        : root.alignedTextX(lyricViewport.width, outgoingRow.implicitWidth)
                    y: 0
                    width: outgoingRow.implicitWidth
                    height: parent.height
                    opacity: 0

                    Row {
                        id: outgoingRow
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5

                        BundledIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "media.fallback"
                            size: 12
                            color: root.barInk
                            opacity: 0.72
                        }

                        GlassText {
                            id: outgoingText
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.barInk
                            outlineEnabled: root.barOutline
                            renderType: Text.NativeRendering
                            font: root.lyricFont
                        }
                    }
                }

                Item {
                    id: incomingLayer
                    x: lyricViewport.overflows
                        ? lyricViewport.scrollX
                        : root.alignedTextX(lyricViewport.width, incomingRow.implicitWidth)
                    y: 0
                    width: Math.max(lyricViewport.width, incomingRow.implicitWidth)
                    height: parent.height

                    Row {
                        id: incomingRow
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5

                        BundledIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "media.fallback"
                            size: 12
                            color: root.barInk
                            opacity: root.isPlaying ? 0.86 : 0.52
                        }

                        // Line-timed text (shown when word-level timing is unavailable)
                        GlassText {
                            id: incomingText
                            visible: !root.usePerWordKaraoke
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.barInk
                            outlineEnabled: root.barOutline
                            renderType: Text.NativeRendering
                            font: root.lyricFont
                            opacity: root.isInterlude ? 0.48 : 0.94
                        }

                        // Per-word pixel-accurate karaoke sweep (YRC / AMLL TTML / eLRC)
                        Row {
                            visible: root.usePerWordKaraoke
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0

                            Repeater {
                                model: root.currentWords
                                delegate: Item {
                                    required property var modelData
                                    readonly property real wordStart: Number(modelData?.startMs ?? 0)
                                    readonly property real wordEnd: Math.max(wordStart + 1, Number(modelData?.endMs ?? (wordStart + 200)))
                                    readonly property real progress: Math.max(0, Math.min(1,
                                        (lyricViewport.livePosMs - wordStart) / (wordEnd - wordStart)))

                                    width: wordBase.implicitWidth
                                    height: wordBase.implicitHeight

                                    GlassText {
                                        id: wordBase
                                        text: String(modelData?.text ?? "")
                                        color: root.barInk
                                        outlineEnabled: root.barOutline
                                        renderType: Text.NativeRendering
                                        font: root.lyricFont
                                        opacity: 0.42
                                    }

                                    Item {
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        anchors.left: parent.left
                                        width: Math.round(wordBase.implicitWidth * parent.progress)
                                        clip: true

                                        GlassText {
                                            text: wordBase.text
                                            color: root.barInk
                                            outlineEnabled: root.barOutline
                                            renderType: Text.NativeRendering
                                            font: root.lyricFont
                                            opacity: 0.98
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Constant soft left/right edge fade when overflowing (avoids FBO flicker)
            Rectangle {
                id: edgeFadeMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "#00ffffff" }
                    GradientStop { position: 0.05; color: "#ffffffff" }
                    GradientStop { position: 0.95; color: "#ffffffff" }
                    GradientStop { position: 1.0; color: "#00ffffff" }
                }
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton) {
                        lyricsPopup.toggle(root)
                    } else {
                        MediaService.togglePlayPause()
                    }
                }
            }
        }

        // ── Compact playback controls + player switcher (pinned right, never jumps) ──
        Item {
            id: controlsSlot
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: root.controlsSlotWidth
            height: 22
            clip: true
            opacity: root.controlsVisible ? 1 : 0

            Behavior on width {
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                MiniBarButton {
                    iconName: "media.previous"
                    enabled: MediaService.activePlayer?.canGoPrevious ?? false
                    onClicked: MediaService.previous()
                }
                MiniBarButton {
                    iconName: root.isPlaying ? "media.pause" : "media.play"
                    enabled: MediaService.activePlayer?.canTogglePlaying ?? false
                    onClicked: MediaService.togglePlayPause()
                }
                MiniBarButton {
                    iconName: "media.next"
                    enabled: MediaService.activePlayer?.canGoNext ?? false
                    onClicked: MediaService.next()
                }
                MiniBarButton {
                    iconName: "notification.details.expand"
                    enabled: MediaService.hasPlayer
                    onClicked: lyricsPopup.toggle(root)
                }
            }
        }
    }

    BarLyricsPopup {
        id: lyricsPopup
    }

    component MiniBarButton: Item {
        property string iconName: ""
        signal clicked()
        width: 20
        height: 20
        opacity: enabled ? (btnMouse.containsMouse ? 1.0 : 0.78) : 0.32

        Rectangle {
            anchors.fill: parent
            radius: 6
            color: btnMouse.containsMouse
                ? Qt.rgba(root.barInk.r, root.barInk.g, root.barInk.b, 0.14)
                : "transparent"
        }
        BundledIcon {
            anchors.centerIn: parent
            name: parent.iconName
            size: 12
            color: root.barInk
        }
        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }
}
