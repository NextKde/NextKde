//@ pragma UseQApplication
import QtQuick
import qs.desktop.modules.applauncher as Launcher
import Quickshell
import qs.desktop.modules.dock
import qs.desktop.modules.common

// Run only with tests/support/input_fixture.py in its private 1920x1080 KWin.
ShellRoot {
    DockWindow { id: dock; visible: true; position: "bottom" }
    function findStart(item) {
        if (item.objectName === "retroStart") return item
        for (const child of item.children) {
            const match = findStart(child)
            if (match) return match
        }
        return null
    }
    Timer {
        interval: 100
        running: true
        repeat: true
        property int step: 0
        property int startStep: 0
        property int count: 0
        property real origin: 0
        property real startWidth: 0
        property int phaseTick: 0
        readonly property var styles: ["classic", "aqua", "original", "xp"]
        onTriggered: {
            StartupReveal.progress = 1
            if (++count > 180) {
                console.error("Dock finish timeout", step, ConfigService.retroFinish,
                              DockModelService.activeDockPopup, dock.screen.width, dock.screen.height)
                Qt.quit()
                return
            }
            // Private compositor has no platform service for loading the settings.
            ConfigService.ready = true
            if (count < 12) return
            if (step === 0 || step === 3) {
                const button = findStart(dock.contentItem)
                if (!button || !button.visible) return
                const left = button.mapToItem(dock.contentItem, 0, 0).x
                const y = Math.round(dock.screen.height - dock.edgeMargin - dock.dockThickness / 2)
                if (startStep === 0) {
                    ConfigService.hoverScale = 1.76
                    origin = left
                    startWidth = button.width
                    console.warn("INPUT move " + Math.round(left + startWidth + 30) + " " + y)
                    phaseTick = count
                    startStep++
                    return
                }
                if (startStep === 1) {
                    if (count - phaseTick < 5 || left >= origin - 2) return
                    if (button.width !== startWidth || Math.abs(left - dock.restX) > 1) {
                        console.error("Start detached from edge", left, dock.restX, button.width)
                        Qt.quit()
                        return
                    }
                    console.warn("RETRO_SHIFT", ConfigService.retroFinish, origin, left, button.width)
                    console.warn("INPUT move 960 400")
                    startStep++
                    return
                }
                if (startStep === 2) {
                    if (Math.abs(left - origin) > 1) return
                    console.warn("INPUT move " + Math.round(left + 42) + " " + y + " click left")
                    startStep++
                    return
                }
                if (startStep === 3) {
                    if (!Launcher.AppLauncherService.open) return
                    Launcher.AppLauncherService.hide()
                    startStep++
                    return
                }
                startStep = 0
            }
            const index = Math.floor(step / 3)
            if (index === styles.length) {
                console.warn("RETRO_INPUT_PASS")
                Qt.quit()
                return
            }
            const menu = DockModelService.activeDockPopup
            if (step % 3 === 0) {
                const y = dock.screen.height - dock.edgeMargin - dock.dockThickness + 3
                console.warn("INPUT move " + Math.round(dock.screen.width / 2) + " " + y + " click right")
            } else if (step % 3 === 1) {
                if (!menu?.visible || !menu.contentItem.Window.active) return
                console.warn("INPUT key home " + "key down ".repeat((index + 1) % 4) + "key enter")
            } else if (menu || ConfigService.retroFinish !== styles[index]) {
                return
            }
            step++
        }
    }
}