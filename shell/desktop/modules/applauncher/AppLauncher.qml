import Quickshell
import Quickshell.Io
import QtQuick
import qs.desktop.modules.common
import qs.desktop.modules.dock as DockServices
import "../bar/ControlCenterRouting.mjs" as LauncherRouting

// Independent module root. Its lazy window follows the shared real-output
// lifecycle. Only the controller reads WindowService for keyboard routing;
// the shared launcher service remains independent from Dock visuals.
Scope {
    id: root

    // Load persisted presentation overrides at shell startup. The launcher
    // window is created once a usable output exists, then remains allocated
    // while hidden to avoid Qt Quick teardown crashes during output changes.
    function initializePresentationOverrides() {
        return AppLauncherConfigService.appOverrides
    }

    Component.onCompleted: {
        root.initializePresentationOverrides()
        if (targetScreen)
            windowCreated = true
        console.log("[AppLauncher] module instantiated"
            + " targetScreen=" + !!targetScreen)
    }

    property bool open: AppLauncherService.open
    // Keep the window instance alive for the scope's lifetime. Destroying a
    // Loader containing a GridView/Repeater just after its PanelWindow becomes
    // invisible can leave a delegate temporarily detached while Qt still
    // processes a geometry update, which crashes Qt Quick 6.11 in
    // QQuickItemPrivate::addToDirtyList(). The closed PanelWindow keeps its
    // output-sized layer surface but hides its card and publishes an empty
    // input region. Keeping the surface geometry stable is important: some
    // layer-shell compositors do not reliably grow an already-mapped 1x1
    // surface when its anchors change.
    property bool windowCreated: false
    property var lastPointer: null
    property int requestRevision: 0
    property var lastRequest: ({})

    function requestLauncher(operation: string, outputName: string): bool {
        // Opening the launcher can move focus away from a tracked application.
        // A second keyboard toggle still closes that same launcher.
        const closing = operation === "toggle" && !outputName && AppLauncherService.open
        let route = closing
            ? { outputName: AppLauncherService.requestedOutput || targetScreen?.name || "",
                source: "current-launcher" }
            : LauncherRouting.resolveOutput(ScreenLifecycle.usableScreens,
                DockServices.WindowService.records, DockServices.WindowService.activeWindowId,
                lastPointer, ScreenLifecycle.activeScreen?.name || "", outputName)
        if (operation === "show" && !outputName && AppLauncherService.open
                && route.source !== "active-window") {
            const current = AppLauncherService.requestedOutput || targetScreen?.name || ""
            if (ScreenLifecycle.usableScreens.some(screen => screen.name === current))
                route = { outputName: current, source: "current-launcher" }
        }
        const request = { revision: ++requestRevision, operation: operation,
            outputName: route.outputName, source: route.source, error: route.error || "",
            handled: false, at: Date.now() }
        if (closing) {
            AppLauncherService.hide()
            request.handled = true
        } else if (!request.error) {
            if (operation === "show")
                AppLauncherService.showOn(route.outputName)
            else
                AppLauncherService.toggleOn(route.outputName)
            request.handled = true
        }
        lastRequest = request
        console.info("[AppLauncher] request=" + request.revision + " operation="
            + operation + " output=" + request.outputName + " source=" + request.source
            + " handled=" + request.handled)
        return request.handled
    }

    function snapshotJson(): string {
        const window = launcherWindowLoader.item
        const output = window?.screen || targetScreen
        return JSON.stringify({
            open: AppLauncherService.open,
            requestedOutput: AppLauncherService.requestedOutput,
            outputName: output?.name || "",
            outputAvailable: ScreenLifecycle.outputAvailable,
            windowCreated: windowCreated,
            windowLoaded: !!window,
            // The resident surface remains visible with an empty input region
            // while closed; panelVisible reports the mapped launcher content.
            visible: !!window?.visible,
            mapped: !!window?.panelVisible,
            contentVisible: !!window?.panelVisible,
            geometry: { outputX: output?.x ?? 0, outputY: output?.y ?? 0,
                outputWidth: output?.width ?? 0, outputHeight: output?.height ?? 0,
                surfaceWidth: window?.width ?? 0, surfaceHeight: window?.height ?? 0,
                cardWidth: window?.launcherWidth ?? 0, cardHeight: window?.launcherHeight ?? 0 },
            request: lastRequest,
            outputs: ScreenLifecycle.usableScreens.map(screen => screen.name)
        })
    }

    Connections {
        target: DockServices.WindowService
        function onGlobalPointerPressed(x, y, button, timestamp) {
            root.lastPointer = { x: Number(x), y: Number(y) }
        }
    }

    readonly property var targetScreen: {
        const requested = AppLauncherService.requestedOutput
        return ScreenLifecycle.usableScreens.find(output => output.name === requested)
            ?? ScreenLifecycle.activeScreen
    }
    onOpenChanged: console.log("[AppLauncher] root open=" + open)
    onTargetScreenChanged: {
        console.log("[AppLauncher] target screen changed=" + !!targetScreen)
        // Once constructed, do not tear down the GridView while an output is
        // temporarily unavailable (for example, during suspend/resume).
        if (targetScreen)
            windowCreated = true
        if (targetScreen)
            AppLauncherService.useOutputPresentation(targetScreen.name)
    }

    IpcHandler {
        target: "applauncher"
        function show(): void { root.requestLauncher("show", "") }
        function hide(): void { AppLauncherService.hide() }
        function toggle(): void { root.requestLauncher("toggle", "") }
        function showOn(outputName: string): void { root.requestLauncher("show", outputName) }
        function toggleOn(outputName: string): void { root.requestLauncher("toggle", outputName) }
        function snapshot(): string { return root.snapshotJson() }
    }

    Loader {
        id: launcherWindowLoader
        // Keep an already-open launcher instantiated while outputs disappear.
        // Only its mapped state is suppressed; destroying the Loader here
        // would reintroduce the suspend-time QQuickItem cleanup path.
        active: root.windowCreated
        sourceComponent: Component {
            AppLauncherWindow {
                screen: root.targetScreen
                outputAvailable: ScreenLifecycle.outputAvailable
                open: root.open && ScreenLifecycle.outputAvailable
            }
        }
    }
}
