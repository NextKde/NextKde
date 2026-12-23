import QtQuick
import QtMultimedia
import Kos.SurfaceShape as NativePerformance
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "VideoWallpaperPolicy.mjs" as VideoPolicy

// Separate wallpaper surface: widget glass asks KWin to blur the window
// behind it, so the wallpaper must not be painted inside DeskCenterWindow.
PanelWindow {
    id: root

    property string configuredOutput: ""
    readonly property string outputName: configuredOutput || root.screen?.name || ""
    readonly property var wallpaper: WallpaperService.stateFor(outputName)
    readonly property var wallpaperPreview: WallpaperPreviewService.stateFor(outputName)
    readonly property var spatial: SpatialWallpaperService.stateFor(outputName)
    readonly property var theme: ThemeWallpaperService.stateFor(outputName)

    readonly property bool videoCovered: {
        const revision = WindowService.revision + WindowService.placementRevision
        return VideoPolicy.videoCovered(root.screen, WindowService._kwinWindows,
            WindowService.records, WindowService.currentDesktopId)
    }
    readonly property bool videoSuppressed: theme.locked || videoCovered
        || !ScreenLifecycle.outputAvailable || !visible
    onVideoSuppressedChanged: wallpaper.videoAutoPaused = videoSuppressed

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    // KWin maps the layer-shell namespace to its window type.
    // A desktop wallpaper must survive Alt+Tab window highlighting.
    WlrLayershell.namespace: "desktop"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { top: true; left: true; right: true; bottom: true }
    implicitWidth: screen?.width ?? 1920
    implicitHeight: screen?.height ?? 1080
    mask: Region {}

    property var nativeFrameProbe: null
    property bool frameProbeEnabled: false
    property var decodeIntervals: []
    property real lastDecodeAt: 0
    function recordDecodedFrame() {
        if (!frameProbeEnabled) return
        const now = Date.now()
        if (lastDecodeAt && decodeIntervals.length < 1800) decodeIntervals.push(now-lastDecodeAt)
        lastDecodeAt = now
    }
    Timer {
        interval: 30000
        running: root.frameProbeEnabled
        onTriggered: {
            root.frameProbeEnabled = false
            if (root.nativeFrameProbe) root.nativeFrameProbe.finish()
        }
    }
    function intervalStats(values) {
        const sorted = values.slice().sort((a,b) => a-b)
        const total = values.reduce((a,b) => a+b,0)
        return {count: values.length, fps: total ? 1000*values.length/total : 0,
            p50ms: sorted[Math.floor(sorted.length*.5)] || 0,
            p95ms: sorted[Math.floor(sorted.length*.95)] || 0,
            maxms: sorted[sorted.length-1] || 0,
            over35ms: values.filter(value=>value>35).length}
    }
    property real pointerX: 0
    property real pointerY: 0
    readonly property bool active: wallpaperLayer.active

    ThemeWallpaperLayer {
        configuredOutput: root.outputName
        rendererEnabled: root.visible && !root.wallpaper.config.videoEnabled
        anchors.fill: parent
        targetScreen: root.screen
    }

    WallpaperImageLayer {
        id: ordinaryWallpaper
        configuredOutput: root.outputName
        anchors.fill: parent
        targetScreen: root.screen
        previewTarget: root.wallpaperPreview.active
        source: root.wallpaper.config.videoEnabled && root.wallpaper.appliedProxyKey && !root.wallpaperPreview.active ? ""
            : root.theme.active ? ""
            : root.wallpaperPreview.active ? root.wallpaperPreview.image
            : root.wallpaper.takeoverEnabled ? root.wallpaper.wallpaperUrl : ""
        fitMode: root.wallpaper.fitMode
        transition: root.wallpaper.transition
        visible: !root.theme.active && (root.wallpaperPreview.active || root.wallpaper.takeoverEnabled) && ordinaryWallpaper.ready
            && wallpaperLayer.opacity < 1
    }

    DepthWallpaperLayer {
        id: wallpaperLayer
        configuredOutput: root.outputName
        anchors.fill: parent
        targetScreen: root.screen
        pointerX: root.pointerX
        pointerY: root.pointerY
    }

    Loader {
        anchors.fill: parent
        active: root.visible && root.wallpaper.config.videoEnabled && !root.wallpaperPreview.active
        sourceComponent: Item {
            anchors.fill: parent
            Component.onCompleted: root.nativeFrameProbe = frameStats
            Component.onDestruction: root.nativeFrameProbe = null
            NativePerformance.VideoFrameProbe { id: frameStats; item: videoSurface }
            Rectangle { anchors.fill: parent; color: "black" }
            MediaPlayer {
                id: videoPlayer
                source: root.wallpaper.config.video
                loops: MediaPlayer.Infinite
                activeAudioTrack: root.wallpaper.config.videoMuted ? -1 : 0
                videoOutput: videoSurface
                audioOutput: AudioOutput { muted: root.wallpaper.config.videoMuted; volume: 1 }
                function syncPlayback() {
                    if (root.wallpaper.config.videoPaused || root.videoSuppressed) pause()
                    else play()
                }
                Component.onCompleted: { root.wallpaper.videoAutoPaused = root.videoSuppressed; syncPlayback() }
                onSourceChanged: syncPlayback()
                onPlaybackStateChanged: {
                    root.wallpaper.videoPlaybackState = playbackState
                    root.wallpaper.videoPosition = position
                }
                onErrorOccurred: function(error, message) { root.wallpaper.videoError = message }
            }
            Connections {
                target: videoSurface.videoSink
                enabled: root.frameProbeEnabled
                function onVideoFrameChanged() { root.recordDecodedFrame() }
            }
            Connections {
                target: root.wallpaper.config
                function onVideoPausedChanged() { videoPlayer.syncPlayback() }
            }
            Connections {
                target: root
                function onVideoSuppressedChanged() { videoPlayer.syncPlayback() }
            }
            Timer {
                interval: 1000
                repeat: true
                running: videoPlayer.playbackState === MediaPlayer.PlayingState
                onTriggered: root.wallpaper.videoPosition = videoPlayer.position
            }
            VideoOutput {
                id: videoSurface
                anchors.fill: parent
                fillMode: root.wallpaper.config.videoFillMode
            }
        }
    }

    IpcHandler {
        target: "spatial-wallpaper-" + (root.screen?.name ?? "unknown")
        function startFrameProbe(): void {
            root.decodeIntervals = []
            root.lastDecodeAt = 0
            if (root.nativeFrameProbe) root.nativeFrameProbe.start()
            root.frameProbeEnabled = true
        }
        function finishFrameProbe(): string {
            root.frameProbeEnabled = false
            const nativeStats = root.nativeFrameProbe ? root.nativeFrameProbe.finish() : ({})
            return JSON.stringify({output: root.outputName, renderApi: nativeStats.renderApi || "inactive",
                decoded: root.intervalStats(root.decodeIntervals), presented: nativeStats})
        }
        function snapshot(): string {
            return JSON.stringify({videoCovered: root.videoCovered,
                active: wallpaperLayer.active,
                visualReady: wallpaperLayer.visualReady,
                opacity: wallpaperLayer.opacity,
                meshRenderer: wallpaperLayer.meshRendererAvailable,
                pointerX: root.pointerX, pointerY: root.pointerY,
                renderedPointerX: wallpaperLayer.renderedPointerX,
                renderedPointerY: wallpaperLayer.renderedPointerY,
                preview: root.wallpaperPreview.active})
        }
    }
}
