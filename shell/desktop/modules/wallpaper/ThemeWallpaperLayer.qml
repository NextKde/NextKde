import QtQuick
import qs.desktop.modules.common
import "../../../Kos/Ui/wallpapers" as ThemeVisuals

Item {
    id: root

    property string configuredOutput: ""
    readonly property string outputName: configuredOutput || root.targetScreen?.name || ""
    readonly property var wallpaper: WallpaperService.stateFor(outputName)
    readonly property var wallpaperPreview: WallpaperPreviewService.stateFor(outputName)
    readonly property var spatial: SpatialWallpaperService.stateFor(outputName)
    readonly property var theme: ThemeWallpaperService.stateFor(outputName)
    property var targetScreen: null
    property bool foreground: false
    property bool rendererEnabled: true
    readonly property bool active: root.theme.active
    readonly property var sceneItem: sceneLoader.item
    // Offscreen desktops retain their last frame, instead of receiving phase updates.
    property real framePhase: 0
    function updateFrame() {
        if (active && !root.theme.locked
            && (root.theme.preview || !root.theme.covered(targetScreen)))
            framePhase = root.theme.phase
    }
    function reportReady() {
        if (!active || foreground || !targetScreen) return
        const id = root.theme.themeId
        if (root.theme.preview)
            root.wallpaperPreview.imageReady("theme:" + id, targetScreen.name)
        else root.wallpaper.reportThemeReady(targetScreen.name, id)
    }
    Loader {
        id: sceneLoader
        anchors.fill: parent
        active: root.active && root.rendererEnabled
        sourceComponent: ThemeVisuals.ThemeWallpaperScene {
            // Pack themes (marketplace) resolve through ThemePackService; the
            // shared module itself stays free of deskcenter imports.
            packResolver: ThemePackService.entryUrl
            readonly property var interaction: root.theme.interactionByScreen[root.targetScreen?.name] || {}
            pointer: Qt.vector4d((interaction.x ?? -10000)/Math.max(1,width),
                (interaction.y ?? -10000)/Math.max(1,height),interaction.inside ? 1 : 0,0)
            clickPulse: Qt.vector4d((interaction.clickX ?? -10000)/Math.max(1,width),
                (interaction.clickY ?? -10000)/Math.max(1,height),interaction.clickTime ?? -100,0)
            themeId: root.theme.themeId
            phase: root.framePhase
            widgetRects: {
                const dock=root.theme.dockRects[root.targetScreen?.name]
                const cards=root.theme.componentRects[root.targetScreen?.name] || []
                return dock ? [dock].concat(cards).slice(0,8) : cards
            }
            foreground: root.foreground
            economical: root.theme.economical
            particleCount: 80
            windStrength: root.theme.windStrength
            windDirection: root.theme.windDirection
            weatherCode: root.theme.weatherCode
            weatherAvailable: root.theme.weatherAvailable
            isDay: root.theme.isDay
            temperature: root.theme.temperature
            city: root.theme.city
            onFrameReady: Qt.callLater(root.reportReady)
        }
        onLoaded: root.updateFrame()
    }
    Connections {
        target: root.theme
        function onPhaseChanged() { root.updateFrame() }
    }
}
