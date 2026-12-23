import QtQuick
import qs.desktop.modules.common
import qs.desktop.modules.platform
import "../../../Kos/Ui"

// Opt-in orchestration for the desktop wallpaper pipeline. The generator and
// model live in the platform's child process; this service only tracks which
// wallpaper is current and publishes cached paths to the renderer.
QtObject {
    id: root
    property string outputName: ""
    property bool initialized: false
    property int requestEpoch: 0
    readonly property var wallpaper: initialized ? WallpaperService.stateFor(outputName) : null
    readonly property var preview: initialized ? WallpaperPreviewService.stateFor(outputName) : null
    readonly property var theme: initialized ? ThemeWallpaperService.stateFor(outputName) : null

    property string imagePath: ""
    property string depthPath: ""
    property string backgroundPath: ""
    property string mattePath: ""
    property string influencePath: ""
    property string requestedPath: ""
    property bool requestInFlight: false
    property bool preparationRequested: false
    property int retryCount: 0
    property string errorMessage: ""
    property bool previewEnabled: false
    property bool activationPending: false
    property bool waitingForResources: false
    readonly property bool enabled: initialized && wallpaper.config.spatialEnabled
    readonly property url wallpaperUrl: !initialized ? "" : preview.active
        ? preview.image : wallpaper.wallpaperUrl
    // The preview draft may be an image while the committed desktop is a theme.
    readonly property bool imageMode: initialized && (preview.active
        ? preview.mode === "image" : wallpaper.mode !== "theme")
    readonly property bool ready: imageMode && !theme.active
        && SpatialResourceService.enabled
        && (preview.active ? (previewEnabled || activationPending)
            : (enabled || activationPending)) && depthPath.length > 0
        && imagePath === currentImagePath()
    readonly property bool prepared: depthPath.length > 0
        && imagePath === currentImagePath()
    readonly property bool layeredReady: ready && backgroundPath.length > 0
        && mattePath.length > 0 && influencePath.length > 0

    function setEnabled(value) {
        if (!initialized) return false
        if (!value) cancelPreparation()
        wallpaper.setSpatialEnabled(value)
        if (value) refreshWallpaper()
        return true
    }

    function currentImagePath() {
        const value = wallpaperUrl.toString()
        if (value.startsWith("/"))
            return value
        if (!value.startsWith("file://"))
            return ""
        try {
            return decodeURIComponent(value.replace(/^file:\/\//, ""))
        } catch (error) {
            console.warn("[SpatialWallpaper] invalid wallpaper URL: " + error)
            return ""
        }
    }

    function refreshWallpaper() {
        const nextPath = currentImagePath()
        if (nextPath !== imagePath) {
            cancelPreparation()
            imagePath = nextPath
            depthPath = ""
            backgroundPath = ""
            mattePath = ""
            influencePath = ""
            errorMessage = ""
            retryCount = 0
            retryTimer.stop()
        }
        if (enabled && wallpaper.mode !== "theme" && !preview.active && SpatialResourceService.enabled && nextPath)
            requestDelay.restart()
    }

    function requestDepthIfNeeded() {
        if ((!enabled && !preparationRequested) || !SpatialResourceService.enabled || !imagePath
                || requestInFlight || depthPath)
            return
        requestedPath = imagePath
        requestInFlight = true
        console.log("[SpatialWallpaper] requesting depth for " + requestedPath)
        const epoch = ++requestEpoch
        const path = requestedPath
        PlatformClient.request("depth.generate", { imagePath: path, prepareSpatial: true }, response => {
            if (epoch !== requestEpoch || path !== requestedPath) return
            if (!response?.ok) {
                generationFailed(path, response?.error?.code || "depth-generation-failed",
                    response?.error?.message || "深度图生成失败", !!response?.error?.retryable)
                return
            }
            const result = response.result || ({})
            generationFinished(path, String(result.depthPath || ""),
                String(result.backgroundPath || ""), String(result.mattePath || ""),
                String(result.influencePath || ""))
        })
    }

    function cancelActivation() {
        if (!preview.active) wallpaper.setSpatialEnabled(false)
        cancelPreparation()
    }
    function cancelPreparation() {
        requestDelay.stop()
        retryTimer.stop()
        presentationWatchdog.stop()
        requestEpoch++
        requestedPath = ""
        requestInFlight = false
        preparationRequested = false
        waitingForResources = false
        activationPending = false
        previewEnabled = false
        depthPath = ""
        backgroundPath = ""
        mattePath = ""
        influencePath = ""
        errorMessage = ""
        // Resource downloads are shared; retiring this output must leave
        // another output's initialization/generation request running.
    }
    function prepareForEnable() {
        if (!wallpaper.initialized) wallpaper.initialize()
        if (preparationRequested || requestInFlight) return false
        refreshWallpaper()
        if (!imageMode || !imagePath) {
            errorMessage = "请先选择图片壁纸"
            return false
        }
        errorMessage = ""
        retryCount = 0
        preparationRequested = true
        activationPending = true
        if (!SpatialResourceService.enabled) {
            waitingForResources = true
            if (!SpatialResourceService.initialize()) {
                waitingForResources = false
                preparationRequested = false
                activationPending = false
                errorMessage = SpatialResourceService.errorMessage || "资源正在检查，请稍后重试"
                return false
            }
        } else requestDepthIfNeeded()
        return true
    }
    // Called only after the textures/renderer have loaded, before the visual fade-in.
    function presentationReady() {
        if (!activationPending || !prepared) return
        presentationWatchdog.stop()
        if (preview.active) previewEnabled = true
        else {
            wallpaper.setSlideshow(false, wallpaper.slideshowIntervalMinutes, JSON.stringify(wallpaper.slideshowImages))
            wallpaper.setTakeoverEnabled(true)
            wallpaper.setSpatialEnabled(true)
        }
        activationPending = false
        preparationRequested = false
    }
    property Connections resources: Connections {
        target: SpatialResourceService
        function onEnabledChanged() {
            if (SpatialResourceService.enabled && root.enabled && !preview.active)
                root.refreshWallpaper()
        }
        function onInitialized() {
            if (!root.waitingForResources) return
            root.waitingForResources = false
            root.requestDepthIfNeeded()
        }
        function onErrorMessageChanged() {
            if (root.waitingForResources && SpatialResourceService.errorMessage) {
                root.errorMessage = SpatialResourceService.errorMessage
                root.preparationRequested = false
                root.activationPending = false
                root.waitingForResources = false
            }
        }
    }

    property Timer presentationWatchdog: Timer {
        interval: 20000
        onTriggered: {
            console.warn("[SpatialWallpaper] presentation timed out: " + JSON.stringify({
                wallpaperMode: wallpaper.mode,
                previewActive: preview.active,
                previewMode: preview.mode,
                imageMode: root.imageMode,
                ready: root.ready,
                prepared: root.prepared,
                image: root.imagePath,
                depth: root.depthPath,
                background: root.backgroundPath,
                matte: root.mattePath,
                influence: root.influencePath
            }))
            root.cancelPreparation()
            root.errorMessage = "空间素材加载失败，请重试"
        }
    }

    // Wallpaper services can publish several URLs during startup. Let the
    // final URL settle before occupying the worker's bounded request queue.
    property Timer requestDelay: Timer {
        interval: 350
        repeat: false
        onTriggered: root.requestDepthIfNeeded()
    }

    property Timer retryTimer: Timer {
        repeat: false
        onTriggered: root.requestDepthIfNeeded()
    }

    property Connections wallpaperChanges: Connections {
        target: root
        function onWallpaperUrlChanged() { root.refreshWallpaper() }
    }

    property Connections settingChanges: Connections {
        // Observe the derived flag after its binding has updated. Listening
        // to Settings directly can run before enabled reflects that change
        // and accidentally discard the textures we are committing.
        target: root
        function onEnabledChanged() {
            if (root.enabled)
                root.refreshWallpaper()
            else {
                root.requestDelay.stop()
                root.retryTimer.stop()
                root.depthPath = ""
                root.backgroundPath = ""
                root.mattePath = ""
                root.influencePath = ""
                root.errorMessage = ""
            }
        }
    }

    function generationFinished(sourcePath, resultPath, backgroundPath, mattePath, influencePath) {
        if (!requestInFlight || sourcePath !== requestedPath) return
        requestInFlight = false
        if ((enabled || preparationRequested) && sourcePath === imagePath && resultPath) {
            retryCount = 0
            errorMessage = ""
            root.backgroundPath = backgroundPath
            root.mattePath = mattePath
            root.influencePath = influencePath
            depthPath = resultPath
            if (activationPending) presentationWatchdog.restart()
            SpatialResourceService.inspect()
        } else if (enabled || preparationRequested) requestDelay.restart()
    }
    function generationFailed(sourcePath, code, message, retryable) {
        if (!requestInFlight || sourcePath !== requestedPath) return
        requestInFlight = false
        if ((enabled || preparationRequested) && sourcePath === imagePath) {
            errorMessage = message
            preparationRequested = false
            activationPending = false
            if (enabled && retryable && code !== "depth-generation-failed") {
                retryCount++
                retryTimer.interval = Math.min(30000, 2000 * Math.pow(2, Math.min(retryCount - 1, 4)))
                retryTimer.restart()
            }
        } else if (enabled || preparationRequested) requestDelay.restart()
    }
    onInitializedChanged: if (initialized) refreshWallpaper()
}
