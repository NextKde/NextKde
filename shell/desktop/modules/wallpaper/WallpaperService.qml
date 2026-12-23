pragma Singleton
import QtQuick
import qs.desktop.modules.common

QtObject {
    id: service
    property var outputStates: ({})
    property var _stateCache: ({})
    readonly property string primaryOutput: ScreenLifecycle.activeScreen?.name || ""
    property WallpaperOutputState legacyState: WallpaperOutputState {}
    property Component stateFactory: Component { WallpaperOutputState {} }
    function stateFor(outputName) {
        const name = String(outputName || primaryOutput)
        if (!name) return legacyState
        if (_stateCache[name]) return _stateCache[name]
        const state = stateFactory.createObject(service, { outputName: name })
        _stateCache[name] = state
        outputStates = Object.assign({}, _stateCache)
        Qt.callLater(state.initialize)
        return state
    }
    readonly property var primaryState: stateFor(primaryOutput)
    readonly property var config: primaryState.config
    readonly property string mode: primaryState.mode
    readonly property string themeId: primaryState.themeId
    readonly property bool themeEconomical: primaryState.themeEconomical
    readonly property bool themeAnimated: primaryState.themeAnimated
    readonly property real themeSpeed: primaryState.themeSpeed
    readonly property int themeParticleCount: primaryState.themeParticleCount
    readonly property url wallpaperUrl: primaryState.wallpaperUrl
    readonly property bool takeoverEnabled: primaryState.takeoverEnabled
    readonly property bool takeoverAvailable: primaryState.takeoverAvailable
    readonly property string fitMode: primaryState.fitMode
    readonly property string transition: primaryState.transition
    readonly property var transitionOptions: primaryState.transitionOptions
    readonly property real transitionSeed: primaryState.transitionSeed
    readonly property string slideshowFolder: primaryState.slideshowFolder
    readonly property bool slideshowEnabled: primaryState.slideshowEnabled
    readonly property int slideshowIntervalMinutes: primaryState.slideshowIntervalMinutes
    readonly property var slideshowImages: primaryState.slideshowImages
    readonly property var library: primaryState.library
    readonly property bool takeoverPending: primaryState.takeoverPending
    readonly property string errorMessage: primaryState.errorMessage
    function isLocalImage(value) { return primaryState.isLocalImage(value) }
    function localPath(value) { return primaryState.localPath(value) }
    function chooseImage(value, userSelected) { return primaryState.chooseImage(value, userSelected) }
    function chooseTheme(id) { return primaryState.chooseTheme(id) }
    function setThemeEconomical(value) { return primaryState.setThemeEconomical(value) }
    function setThemeMotion(animated, speed, count) { return primaryState.setThemeMotion(animated, speed, count) }
    function setTakeoverEnabled(enabled) { return primaryState.setTakeoverEnabled(enabled) }
    function setFitMode(value) { return primaryState.setFitMode(value) }
    function setTransition(value) { return primaryState.setTransition(value) }
    function setTransitionOptions(raw) { return primaryState.setTransitionOptions(raw) }
    function setSlideshow(enabled, minutes, rawImages, folder) { return primaryState.setSlideshow(enabled, minutes, rawImages, folder) }
    function advanceSlideshow() { return primaryState.advanceSlideshow() }
    function reportImageReady(outputName, imageUrl) { return primaryState.reportImageReady(outputName, imageUrl) }
    function reportThemeReady(outputName, id) { return primaryState.reportThemeReady(outputName, id) }
    function reportTransitionSettled(outputName, imageUrl) { return primaryState.reportTransitionSettled(outputName, imageUrl) }
    function reportImageFailed(value) { return primaryState.reportImageFailed(value) }
}
