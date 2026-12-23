pragma Singleton
import QtQuick
import qs.desktop.modules.common

QtObject {
    id: service
    property var outputStates: ({})
    property var _stateCache: ({})
    readonly property string primaryOutput: ScreenLifecycle.activeScreen?.name || ""
    property Component stateFactory: Component { ThemeWallpaperState {} }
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
    readonly property string themeId: primaryState.themeId
    readonly property bool economical: primaryState.economical
    readonly property bool locked: primaryState.locked
    readonly property real phase: primaryState.phase
    readonly property bool running: primaryState.running
    readonly property bool hasVisibleWindows: primaryState.hasVisibleWindows
    readonly property var idleDelay: primaryState.idleDelay
    readonly property bool preview: primaryState.preview
    readonly property var dockRects: primaryState.dockRects
    readonly property var componentRects: primaryState.componentRects
    readonly property var interactionByScreen: primaryState.interactionByScreen
    readonly property bool active: Object.keys(outputStates).some(name => outputStates[name].active)
    function covered(screen) { return stateFor(screen?.name).covered(screen) }
    function setDockRect(screenName, rect) { stateFor(screenName).setDockRect(screenName, rect) }
    function setWidgetRects(screenName, rects) { stateFor(screenName).setWidgetRects(screenName, rects) }
    function pointerMoved(screenName, x, y, inside) { stateFor(screenName).pointerMoved(screenName, x, y, inside) }
    function pointerPressed(screenName, x, y) { stateFor(screenName).pointerPressed(screenName, x, y) }
}
