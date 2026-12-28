import QtQuick
import Quickshell
import "shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.wallpaper

// The labels of the wallpaper preview fit their place in every language and
// text size: the four modes in their segment, the theme names in their tile.
ShellRoot {
    id: test

    property int checks: 0

    function named(item, name) {
        return (item.objectName === name ? [item] : [])
            .concat(...Array.from(item.children).map(child => named(child, name)))
    }
    function check(name, count, place) {
        const labels = named(bar.contentItem, name)
        if (labels.length !== count)
            throw new Error(labels.length + " of " + count + " labels: " + name)
        for (const label of labels) {
            const room = place(label).width - 8
            if (label.truncated || label.contentWidth > room)
                throw new Error(label.text + " takes " + Math.round(label.implicitWidth) + " of " + room + " px in "
                    + I18n.language + " at " + AppearanceConfigService.textScale)
            checks++
        }
    }

    WallpaperPreviewBar { id: bar; screen: ScreenLifecycle.activeScreen }

    Component.onCompleted: WallpaperPreviewService.mode = "theme"
    Timer {
        interval: 50; running: true; repeat: true
        onTriggered: {
            if (!bar.previewContentReady)
                return
            running = false
            try {
                for (const language of ["en", "zh-CN", "pt-BR"]) {
                    I18n.language = language
                    for (const scale of [1, 1.25, 1.5]) {
                        AppearanceConfigService.textScale = scale
                        test.check("wallpaper-mode-label", 4, label => label.parent.parent)
                        test.check("wallpaper-theme-name", WallpaperPreviewService.images.length, label => label.parent)
                    }
                }
                console.log("WALLPAPER_PREVIEW_PASS " + test.checks + " labels")
                Qt.quit()
            } catch (error) {
                console.error("WALLPAPER_PREVIEW_FAIL " + error)
                Qt.exit(1)
            }
        }
    }
}
