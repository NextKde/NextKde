import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.dock
import qs.desktop.modules.common

ShellRoot {
    DockWindow { id: leftDock; position: "left"; visible: true }
    DockWindow { id: rightDock; position: "right"; visible: true }
    DockWindow {
        id: bottomDock
        position: "bottom"; visible: true
        Component.onCompleted: { testContainer.width = 900; testContainer.height = 56 }
    }
    TestEvent { id: events }

    function checkMagnifiedInput(dock) {
        const container = dock.testContainer
        const icon = container.hitIcon
        icon.x = 120
        icon.y = -12
        dock.testController.revealProgress = 1
        container.magnifiedHitEntries = [{item: icon}]
        const regions = dock.testMask.regions
        const point = icon.mapToItem(dock.contentItem, 20, 3)
        function contains(region, x, y) {
            const bounds = region.item
                ? region.item.mapToItem(dock.contentItem, Qt.rect(0, 0, region.item.width, region.item.height))
                : region;
            return x >= bounds.x && x < bounds.x + bounds.width
                && y >= bounds.y && y < bounds.y + bounds.height
        }
        check(point.y < dock.restY, "probe point is above the Dock glass")
        check(regions.length === 3 && contains(regions[2], point.x, point.y),
            "magnified slot receives input above the glass")
        check(!Array.from(regions).some(region => contains(region, point.x + 80, point.y)),
            "transparent space beside magnified slots stays outside the mask")
        events.mouseClick(dock.contentItem, point.x, point.y, Qt.LeftButton, Qt.NoModifier, 0)
        check(container.iconClicks === 1, "the transformed icon receives the click")
        container.magnifiedHitEntries = []
        check(dock.testMask.regions.length === 2, "resting mask drops magnified slots")
    }

    function check(condition, message) {
        if (!condition) throw new Error(message)
    }
    Timer {
        interval: 100; running: true
        onTriggered: {
            try {
                for (const dock of [leftDock, rightDock, bottomDock]) {
                    const edge = dock.position
                    check(dock.edgeMargin === 7 && dock.workspaceMargin === 7,
                        edge + " margins must follow 56px thickness, not 900px length")
                    check(dock.exclusiveZone === 70, edge + " reserves only the thickness and gaps")
                    dock.testController.phase = "Bootstrapping"
                    check(dock.exclusiveZone === 0, edge + " boot readiness must not reserve workspace")
                    dock.testController.phase = "Shown"
                    dock.testController.effectiveMode = "persistent"
                    check(dock.testController.mode === "always" && dock.exclusiveZone === 0,
                        edge + " application rule releases workspace without changing the saved mode")
                    dock.publishWorkspaceLayout()
                    check(!WorkspaceLayoutService.dockReserved && WorkspaceLayoutService.workspaceGap === 0,
                        edge + " initial placement also stops avoiding the hidden Dock")
                    dock.testController.revealProgress = 0
                    dock.testController.revealProgress = 1
                    check(dock.exclusiveZone === 0, edge + " temporary reveal never reflows windows")
                    dock.testController.effectiveMode = Qt.binding(() => dock.testController.mode)
                    check(dock.exclusiveZone === 70, edge + " clearing the rule restores workspace")
                    dock.publishWorkspaceLayout()
                    check(WorkspaceLayoutService.dockReserved && WorkspaceLayoutService.workspaceGap === 7,
                        edge + " clearing the rule restores initial placement too")
                    if (edge === "left") check(dock.restX === 7, "left glass is near the edge")
                    if (edge === "right") check(dock.restX === dock.width - 63, "right glass is near the edge")
                    if (edge === "bottom") check(dock.restY === dock.height - 63, "bottom inset stays unchanged: " + dock.restY + ", height=" + dock.height + ", thickness=" + dock.testContainer.height)

                    dock.testController.revealProgress = 1
                    dock.testController.handleActive = true
                    dock.testController.handleOpacity = 0
                    check(dock.testPill.visible && dock.testRegions.regions.length === 1,
                        edge + " shown glass has only the Dock region")
                    for (const finish of ["xp", "classic", "aqua"]) {
                        ConfigService.retroFinish = finish
                        check(!dock.testPill.visible && dock.testRegions.regions.length === 0,
                            edge + " opaque " + finish + " should retire the glass region")
                    }
                    ConfigService.retroFinish = "original"
                    check(dock.testHandle.blurRegion === null,
                        edge + " faded-out hint must not keep a compositor region")
                    dock.testController.revealProgress = 0
                    dock.testController.handleOpacity = 1
                    check(!dock.testPill.visible && dock.testRegions.regions.length === 1,
                        edge + " hidden Dock retires its glass, leaving only the hint")
                    check(dock.testRegions.regions[0] === dock.testHandle.blurRegion,
                        edge + " hidden region belongs to the hint")
                    check(dock.visible && dock.testHandle.hitTarget.enabled,
                        edge + " hiding glass preserves the mapped window and edge input")
                    dock.testHandle.showIndicator = false
                    check(dock.testRegions.regions.length === 0 && dock.testHandle.hitTarget.enabled,
                        edge + " disabling the hint removes all glass but keeps edge input")
                    dock.testHandle.showIndicator = true
                    dock.testController.revealProgress = 0.5
                    check(dock.testPill.visible && dock.testRegions.regions.length === 2,
                        edge + " revealing restores the glass during the animation")
                }
                checkMagnifiedInput(bottomDock)
                ConfigService.dockStyle = "taskbar"
                check(leftDock.edgeMargin === 0 && leftDock.workspaceMargin === 0
                    && leftDock.exclusiveZone === 56, "taskbar keeps its flush edge reservation")
                console.log("DOCK_SURFACE_PASS")
            } catch (error) {
                console.log("FAIL " + error)
            }
            Qt.quit()
        }
    }
}
