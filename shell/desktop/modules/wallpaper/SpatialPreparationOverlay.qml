import QtQuick
import qs.desktop.modules.common

// Preparation and failures use the same global dialog as trash confirmation.
DesktopConfirmDialog {
    id: root

    property string configuredOutput: ""
    readonly property string outputName: configuredOutput || root.targetScreen?.name || ""
    readonly property var wallpaper: WallpaperService.stateFor(outputName)
    readonly property var wallpaperPreview: WallpaperPreviewService.stateFor(outputName)
    readonly property var spatial: SpatialWallpaperService.stateFor(outputName)
    readonly property var theme: ThemeWallpaperService.stateFor(outputName)
    property bool presentationAllowed: true
    readonly property bool preparing: root.spatial.preparationRequested
    readonly property string message: root.spatial.errorMessage
    readonly property bool hasStatus: preparing || message.length > 0

    titleText: preparing ? "正在生成空间壁纸" : "空间壁纸未开启"
    bodyText: preparing
        ? ((SpatialResourceService.stage || "正在准备景深效果…")
            + (SpatialResourceService.busy && SpatialResourceService.progress >= 0
                ? " · " + Math.round(SpatialResourceService.progress * 100) + "%" : ""))
        : message
    iconName: "spatial-wallpaper"
    destructive: false
    confirmVisible: false
    cancelText: preparing ? "取消" : "关闭"
    dismissOnBackdrop: !preparing
    onRejected: root.spatial.cancelActivation()

    function syncPresentation() {
        if (presentationAllowed && hasStatus) {
            if (!requestedOpen) open()
        } else if (requestedOpen) close()
    }
    onPresentationAllowedChanged: Qt.callLater(syncPresentation)
    onHasStatusChanged: Qt.callLater(syncPresentation)
    Component.onCompleted: Qt.callLater(syncPresentation)
}
