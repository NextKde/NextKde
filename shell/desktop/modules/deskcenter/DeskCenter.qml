import Quickshell
import QtQuick
import qs.desktop.modules.common
import qs.desktop.modules.wallpaper

// A desktop surface is intentionally independent from application windows.
// ScreenLifecycle temporarily hides it while KWin has no real output.
Scope {
    id: root

    // Keep one scene per known connector alive across hotplug. Qt may replace
    // QScreen wrappers while settling; hiding/rebinding retained surfaces
    // avoids tearing down live widget scenes in that interval.
    // Each output owns its persisted widget selection, size and layout.
    Variants {
        model: ScreenLifecycle.knownOutputNames

        delegate: Component {
            Scope {
                id: outputScope
                required property var modelData
                readonly property var targetScreen: ScreenLifecycle.usableScreens.find(
                    candidate => candidate.name === String(modelData)) || null
                readonly property var wallpaper: WallpaperService.stateFor(String(modelData))
                readonly property var wallpaperPreview: WallpaperPreviewService.stateFor(String(modelData))
                readonly property var spatial: SpatialWallpaperService.stateFor(String(modelData))
                readonly property var theme: ThemeWallpaperService.stateFor(String(modelData))
                readonly property bool outputAvailable: ScreenLifecycle.outputAvailable && targetScreen !== null

                // Keep this surface mapped before the widget surface. Both use
                // the Bottom layer so Plasma cannot cover the wallpaper.
                SpatialWallpaperWindow {
                    configuredOutput: String(outputScope.modelData)
                    id: wallpaperWindow
                    screen: outputScope.targetScreen
                    visible: outputScope.outputAvailable
                        && (outputScope.wallpaperPreview.active || outputScope.wallpaper.takeoverEnabled || outputScope.wallpaper.config.videoEnabled || outputScope.spatial.ready)
                    pointerX: outputScope.wallpaperPreview.active
                        ? previewWindow.depthPointerX : widgetWindow.depthPointerX
                    pointerY: outputScope.wallpaperPreview.active
                        ? previewWindow.depthPointerY : widgetWindow.depthPointerY
                }

                DeskCenterWindow {
                    id: widgetWindow
                    configuredOutput: String(outputScope.modelData)
                    screen: outputScope.targetScreen
                    visible: outputScope.outputAvailable
                    spatialWallpaperActive: wallpaperWindow.active
                }

                ThemeForegroundWindow {
                    configuredOutput: String(outputScope.modelData)
                    id: foregroundWindow
                    screen: outputScope.targetScreen
                    visible: outputScope.outputAvailable && outputScope.theme.active
                        && !outputScope.theme.locked && foregroundWindow.clippingReady
                }

                // Map after the ordinary desktop surfaces so the transient
                // scene covers every QML surface on this output.
                SpatialPreparationWindow {
                    configuredOutput: String(outputScope.modelData)
                    screen: outputScope.targetScreen
                    visible: outputScope.outputAvailable && !outputScope.wallpaperPreview.active
                        && (outputScope.spatial.preparationRequested || outputScope.spatial.errorMessage.length > 0)
                }

                WallpaperPreviewBar {
                    configuredOutput: String(outputScope.modelData)
                    id: previewWindow
                    screen: outputScope.targetScreen
                    visible: outputScope.outputAvailable && outputScope.wallpaperPreview.active
                }
            }
        }
    }
}
