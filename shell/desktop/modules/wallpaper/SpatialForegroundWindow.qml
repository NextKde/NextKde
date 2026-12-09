import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common

// Dedicated Bottom-layer surface mapped after DeskCenterWindow so the
// spatial foreground composites above KWin's LiquidGlass widget borders
// and shadows, while staying below all normal application windows.
PanelWindow {
    id: root
    property var widgetRects: []
    property real pointerX: 0
    property real pointerY: 0
    property bool suspended: false

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    WlrLayershell.namespace: "kos-spatial-foreground"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors { top: true; left: true; right: true; bottom: true }
    implicitWidth: screen?.width ?? 1920
    implicitHeight: screen?.height ?? 1080
    mask: Region {}
    visible: ScreenLifecycle.outputAvailable
        && SpatialWallpaperService.layeredReady
        && !root.suspended
        && root.widgetRects.length > 0

    SpatialWidgetForeground {
        anchors.fill: parent
        targetScreen: root.screen
        widgetRects: root.widgetRects
        pointerX: root.pointerX
        pointerY: root.pointerY
        suspended: root.suspended
    }
}
