import Quickshell
import qs.desktop.modules.common

// The shared dialog owns its overlay surface and blur region.
Scope {
    id: root
    property var screen: null
    property string configuredOutput: ""
    property bool visible: false
    SpatialPreparationOverlay {
        configuredOutput: root.configuredOutput
        targetScreen: root.screen
        presentationAllowed: root.visible
    }
}
