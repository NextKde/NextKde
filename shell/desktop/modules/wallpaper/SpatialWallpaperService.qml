pragma Singleton
import QtQuick
import qs.desktop.modules.common

QtObject {
    id: service
    property var outputStates: ({})
    property var _stateCache: ({})
    readonly property string primaryOutput: ScreenLifecycle.activeScreen?.name || ""
    property Component stateFactory: Component { SpatialWallpaperState {} }
    function stateFor(outputName) {
        const name = String(outputName || primaryOutput)
        if (_stateCache[name]) return _stateCache[name]
        const state = stateFactory.createObject(service, { outputName: name })
        _stateCache[name] = state
        outputStates = Object.assign({}, _stateCache)
        state.initialized = true
        return state
    }
    readonly property var primaryState: stateFor(primaryOutput)
    readonly property bool enabled: primaryState.enabled
    readonly property url wallpaperUrl: primaryState.wallpaperUrl
    readonly property bool imageMode: primaryState.imageMode
    readonly property bool ready: primaryState.ready
    readonly property bool prepared: primaryState.prepared
    readonly property bool layeredReady: primaryState.layeredReady
    readonly property string imagePath: primaryState.imagePath
    readonly property string depthPath: primaryState.depthPath
    readonly property string backgroundPath: primaryState.backgroundPath
    readonly property string mattePath: primaryState.mattePath
    readonly property string influencePath: primaryState.influencePath
    readonly property bool requestInFlight: Object.keys(outputStates).some(name => outputStates[name].requestInFlight)
    readonly property bool preparationRequested: Object.keys(outputStates).some(name => outputStates[name].preparationRequested)
    readonly property string errorMessage: primaryState.errorMessage
    readonly property bool previewEnabled: primaryState.previewEnabled
    readonly property bool activationPending: primaryState.activationPending
    function currentImagePath() { return primaryState.currentImagePath() }
    function refreshWallpaper() { return primaryState.refreshWallpaper() }
    function prepareForEnable() { return primaryState.prepareForEnable() }
    function presentationReady() { return primaryState.presentationReady() }
    function cancelActivation() { return primaryState.cancelActivation() }
    function cancelPreparation() {
        for (const name of Object.keys(outputStates)) outputStates[name].cancelPreparation()
    }
    function disableAll() {
        for (const name of Object.keys(outputStates)) outputStates[name].setEnabled(false)
    }
}
