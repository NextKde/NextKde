import Quickshell
import Quickshell.Io
import QtQuick
import qs.desktop.modules.bar
import qs.desktop.modules.common

// Keep the layer-shell window on ScreenLifecycle's last real output while
// KWin removes and re-adds outputs around a sleep/resume cycle.
Scope {
    id: root

    property bool enabled: true

    // Bridge system tray attention signals into desktop notifications.
    TrayNotificationBridge {}

    readonly property var targetScreen: ScreenLifecycle.activeScreen

    // The global shortcut layer runs `qs ipc call control-center toggle`
    // (registered as a KDE Command Shortcut); the panel lives in BarWindow,
    // so this scope only forwards the intent through the shared service.
    IpcHandler {
        target: "control-center"
        function toggle(): void { ControlCenterService.requestToggle("") }
        function toggleOn(outputName: string): string {
            ControlCenterService.requestToggle(outputName)
            return ControlCenterService.popupSnapshotJson()
        }
        function snapshot(): string { return ControlCenterService.popupSnapshotJson() }
        function close(): void { ControlCenterService.closeControlCenters() }
    }

    Variants {
        model: ScreenLifecycle.knownOutputNames
        delegate: Component {
            BarWindow {
                required property string modelData
                readonly property var targetScreen: ScreenLifecycle.usableScreens.find(
                    output => output.name === modelData) ?? null
                screen: targetScreen
                visible: root.enabled && ScreenLifecycle.outputAvailable && targetScreen !== null
                barEnabled: root.enabled && ScreenLifecycle.outputAvailable && targetScreen !== null
            }
        }
    }
}
