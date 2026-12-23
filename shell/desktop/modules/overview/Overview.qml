import QtQuick
import Quickshell
import Quickshell.Io
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../bar/ControlCenterRouting.mjs" as PopupRouting

// Workspace overview controller. KWin owns the actual virtual-desktop
// switching; this module reads WindowService's desktop/window model and shows
// a Stage-Manager-style grid for the current desktop.
Scope {
    id: root

    property bool open: false
    property string requestedOutput: ""
    property var lastPointer: null
    property var lastRequest: ({})
    readonly property var targetScreen: ScreenLifecycle.usableScreens.find(
        output => output.name === requestedOutput) ?? ScreenLifecycle.activeScreen

    function show() {
        if (open)
            return
        // Sample the application before this focusable layer takes focus.
        const route = PopupRouting.resolveOutput(ScreenLifecycle.usableScreens,
            WindowService.records, WindowService.activeWindowId, lastPointer,
            ScreenLifecycle.activeScreen?.name || "")
        lastRequest = { outputName: route.outputName, source: route.source,
            error: route.error || "", at: Date.now() }
        if (route.error)
            return
        requestedOutput = route.outputName
        open = true
    }
    function hide() { open = false }
    function toggle() {
        if (open)
            hide()
        else
            show()
    }

    function snapshotJson() {
        const output = overviewWindow.screen || targetScreen
        return JSON.stringify({ open: open, requestedOutput: requestedOutput,
            outputName: output?.name || "", outputAvailable: ScreenLifecycle.outputAvailable,
            visible: overviewWindow.visible,
            width: overviewWindow.width, height: overviewWindow.height,
            request: lastRequest })
    }

    Connections {
        target: WindowService
        function onGlobalPointerPressed(x, y, button, timestamp) {
            root.lastPointer = { x: Number(x), y: Number(y) }
        }
    }

    IpcHandler {
        target: "overview"
        function show(): void { root.show() }
        function hide(): void { root.hide() }
        function toggle(): void { root.toggle() }
        function snapshot(): string { return root.snapshotJson() }
    }

    OverviewWindow {
        id: overviewWindow
        screen: root.targetScreen
        open: root.open && ScreenLifecycle.outputAvailable
            && root.targetScreen !== null
        onCloseRequested: root.hide()
    }
}
