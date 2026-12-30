import Quickshell
import Quickshell.Io
import QtQuick
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.wallpaper

// A desktop surface is intentionally independent from application windows.
// ScreenLifecycle temporarily hides it while KWin has no real output.
Scope {
    id: root
    signal widgetEditingRequested(bool finish)

    readonly property bool wallpaperDesktopMapped: ScreenLifecycle.outputAvailable
        && ScreenLifecycle.usableScreens.length > 0
        && (WallpaperPreviewService.active || WallpaperService.takeoverEnabled || SpatialWallpaperService.ready)
    onWallpaperDesktopMappedChanged: WindowService.shellOwnsDesktopSurface = wallpaperDesktopMapped
    Component.onCompleted: WindowService.shellOwnsDesktopSurface = wallpaperDesktopMapped
    Component.onDestruction: WindowService.shellOwnsDesktopSurface = false

    IpcHandler {
        target: "deskWidgets"
        function edit(): void { root.widgetEditingRequested(false) }
        function done(): void { root.widgetEditingRequested(true) }
    }

    // Desktop files and context menus exist independently on every usable
    // output. DeskCenterWindow itself keeps widgets restricted to the elected
    // primary screen.
    Variants {
        model: ScreenLifecycle.usableScreens

        delegate: Component {
            Scope {
                id: outputScope
                required property var modelData

                // Keep this surface mapped before the widget surface. Both use
                // the Bottom layer so Plasma cannot cover the wallpaper.
                SpatialWallpaperWindow {
                    id: wallpaperWindow
                    screen: outputScope.modelData
                    visible: root.wallpaperDesktopMapped
                    pointerX: WallpaperPreviewService.active
                        ? previewWindow.depthPointerX : widgetWindow.depthPointerX
                    pointerY: WallpaperPreviewService.active
                        ? previewWindow.depthPointerY : widgetWindow.depthPointerY
                }

                DeskCenterWindow {
                    id: widgetWindow
                    screen: outputScope.modelData
                    visible: ScreenLifecycle.outputAvailable
                    spatialWallpaperActive: wallpaperWindow.spatialActive
                }

                SpatialForegroundWindow {
                    screen: outputScope.modelData
                    widgetRects: widgetWindow.spatialWidgetRects
                    pointerX: widgetWindow.depthPointerX
                    pointerY: widgetWindow.depthPointerY
                    suspended: widgetWindow.editMode || WallpaperPreviewService.active
                }

                // Only the active screen ever opens its gallery (DeskCenterWindow
                // itself restricts edit mode the same way, see its own
                // screen.name === ScreenLifecycle.activeScreen checks), so a
                // single Overlay-layer instance per output is enough.
                WidgetGalleryWindow {
                    screen: outputScope.modelData
                    shouldShow: ScreenLifecycle.outputAvailable
                        && WidgetGalleryService.open
                        && outputScope.modelData === ScreenLifecycle.activeScreen
                }

                Connections {
                    target: root
                    function onWidgetEditingRequested(finish) {
                        if (finish) widgetWindow.leaveWidgetEditMode()
                        else if (outputScope.modelData === ScreenLifecycle.activeScreen)
                            widgetWindow.enterWidgetEditMode()
                    }
                }

                ThemeForegroundWindow {
                    screen: outputScope.modelData
                }

                // Map after the ordinary desktop surfaces so the transient
                // scene covers every QML surface on this output.
                SpatialPreparationWindow {
                    screen: outputScope.modelData
                    visible: ScreenLifecycle.outputAvailable && !WallpaperPreviewService.active
                        && outputScope.modelData === ScreenLifecycle.activeScreen
                        && (SpatialWallpaperService.preparationRequested || SpatialWallpaperService.errorMessage.length > 0)
                }

                WallpaperPreviewBar {
                    id: previewWindow
                    screen: outputScope.modelData
                    visible: ScreenLifecycle.outputAvailable && WallpaperPreviewService.active
                }
            }
        }
    }
}
