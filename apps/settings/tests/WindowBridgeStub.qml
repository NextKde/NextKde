import QtQml

// Common window requests made by main.qml in the page interaction tests.
QtObject {
    property bool sourceTreeEntry: false
    property string sessionShellDir: ""
    property bool developmentBannerDismissed: false
    property string lastError: ""
    property var appearanceState: ({})
    property real textScale: 1
    property int scaleRefreshes: 0
    signal appearanceSnapshotChanged(var state)
    signal desktopFontSnapshotReceived(var state)
    signal integrationSnapshotChanged(var state)

    function appearanceSnapshot() {
        textScale = appearanceState.textScale ?? 1
        appearanceSnapshotChanged(appearanceState)
    }
    function refreshTextScale() {
        ++scaleRefreshes
        textScale = appearanceState.textScale ?? 1
    }
    function integrationSnapshot() { integrationSnapshotChanged({kwinAbiMismatch: false}) }
}
