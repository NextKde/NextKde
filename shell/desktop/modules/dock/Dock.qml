import Quickshell
import QtQuick
import qs.desktop.modules.common

// Each output owns its layer surface and hide controller. Models, pins and
// data remain shared; logical screen coordinates preserve mixed-DPI sizing.
Scope {
    id: root
    property Component leadingAccessory: null
    property Component trailingAccessory: null
    property bool clockInInfoCarousel: false

    Variants {
        model: ScreenLifecycle.knownOutputNames
        delegate: Component {
            Scope {
                id: outputScope
                required property string modelData
                readonly property var targetScreen: ScreenLifecycle.usableScreens.find(
                    output => output.name === modelData) ?? null
                readonly property bool surfaceReady: ConfigService.ready
                    && ScreenLifecycle.outputAvailable && targetScreen !== null
                Component {
                    id: bottomDock
                    DockWindow {
                        position: "bottom"
                        screen: outputScope.targetScreen
                        visible: outputScope.surfaceReady
                        leadingAccessory: root.leadingAccessory
                        trailingAccessory: root.trailingAccessory
                        clockInInfoCarousel: root.clockInInfoCarousel
                    }
                }
                Component {
                    id: leftDock
                    DockWindow {
                        position: "left"
                        screen: outputScope.targetScreen
                        visible: outputScope.surfaceReady
                        leadingAccessory: root.leadingAccessory
                        trailingAccessory: root.trailingAccessory
                        clockInInfoCarousel: root.clockInInfoCarousel
                    }
                }
                Component {
                    id: rightDock
                    DockWindow {
                        position: "right"
                        screen: outputScope.targetScreen
                        visible: outputScope.surfaceReady
                        leadingAccessory: root.leadingAccessory
                        trailingAccessory: root.trailingAccessory
                        clockInInfoCarousel: root.clockInInfoCarousel
                    }
                }
                Loader {
                    sourceComponent: ConfigService.position === "left"
                        ? leftDock
                        : (ConfigService.position === "right" ? rightDock : bottomDock)
                }
            }
        }
    }
}
