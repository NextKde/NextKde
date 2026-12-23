pragma Singleton
import QtQuick
import qs.desktop.modules.common

QtObject {
    id: service
    property var outputStates: ({})
    property var _stateCache: ({})
    readonly property string primaryOutput: ScreenLifecycle.activeScreen?.name || ""
    property Component stateFactory: Component { WallpaperPreviewState {} }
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
    readonly property bool pending: primaryState.pending
    readonly property bool presented: primaryState.presented
    readonly property string image: primaryState.image
    readonly property string mode: primaryState.mode
    readonly property var images: primaryState.images
    readonly property var imageCatalog: primaryState.imageCatalog
    readonly property var colorCatalog: primaryState.colorCatalog
    readonly property var selectedImages: primaryState.selectedImages
    readonly property int intervalMinutes: primaryState.intervalMinutes
    readonly property string errorMessage: primaryState.errorMessage
    readonly property int direction: primaryState.direction
    readonly property real transitionSeed: primaryState.transitionSeed
    readonly property bool slideshowPlaying: primaryState.slideshowPlaying
    readonly property bool active: Object.keys(outputStates).some(name => outputStates[name].active)
    function parse(raw) { return primaryState.parse(raw) }
    function paths(values) { return primaryState.paths(values) }
    function setThumbnails(raw) { return primaryState.setThumbnails(raw) }
    function thumbnailFor(path) { return primaryState.thumbnailFor(path) }
    function begin(path, rawImages) { return primaryState.begin(path, rawImages) }
    function beginSession(path, rawSession) { return primaryState.beginSession(path, rawSession) }
    function chooseColor(path) { return primaryState.chooseColor(path) }
    function showImage(path) { return primaryState.showImage(path) }
    function imageReady(path, outputName) { return primaryState.imageReady(path, outputName) }
    function select(index) { return primaryState.select(index) }
    function toggleSelected(path) { return primaryState.toggleSelected(path) }
    function selectAll() { return primaryState.selectAll() }
    function toggleSlideshow() { return primaryState.toggleSlideshow() }
    function setMode(value) { return primaryState.setMode(value) }
    function move(delta) { return primaryState.move(delta) }
    function finish(keep) { return primaryState.finish(keep) }
    function imageFailed(path) { return primaryState.imageFailed(path) }
    readonly property bool available: ScreenLifecycle.usableScreens.length > 0
}
