import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import qs.desktop.modules.platform
import qs.desktop.modules.stage

ShellRoot {
    id: test
    // This fixture mounts only the desktop; no shell boot coordinator runs.
    Component.onCompleted: StartupReveal.finish()
    DeskCenterWindow {
        id: desktop
        // Bind key events to this window. A synthetic mouse event does not
        // grant compositor keyboard focus to a layer-shell surface.
        TestEvent { id: events }
    }
    property int stage: 0
    property var background: null
    property var grid: null
    property var cards: null
    property var combinations: []
    property real holdStartedAt: 0
    property int gestureStage: 0
    property int layoutStage: 0
    property int layoutWaitTicks: 0
    property var catcher: null
    property int revealRequests: 0
    property int revealRequestsBeforeEditing: 0

    // Show-desktop is a signal, so the fixture counts it directly: leaving
    // widget editing must never also toggle the stage.
    Connections {
        target: StageModeService
        function onDeskRevealToggleRequested() { test.revealRequests++ }
    }

    function find(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (const child of item.children || []) {
            const found = find(child, name)
            if (found) return found
        }
        return null
    }
    function check(ok, message) { if (!ok) throw new Error(message) }

    // Widget editing must be escapable by gesture, not only by Escape: a plain
    // click or right-click on the bare desktop must leave editing without
    // toggling show-desktop, and a long press on the fallback surface enters
    // editing without its release undoing it.
    function runWidgetEditGestureStage(stage) {
        switch (stage) {
        case 0: {
            driver.interval = 120
            const card = test.cards.itemAt(0)
            check(!!card && card.contentEnabled,
                "widget contents answer input outside editing")
            check(!desktop.editMode, "editing gesture checks start outside editing")
            test.revealRequestsBeforeEditing = test.revealRequests
            desktop.enterWidgetEditMode()
            break
        }
        case 1:
            check(desktop.editMode && WidgetGalleryService.open,
                "enterWidgetEditMode opens edit mode and gallery")
            check(!test.cards.itemAt(0).contentEnabled,
                "widget contents stay inert while editing")
            events.mousePress(test.background, 100, 100, Qt.LeftButton, Qt.NoModifier, 0)
            break
        case 2:
            events.mouseRelease(test.background, 100, 100, Qt.LeftButton, Qt.NoModifier, 0)
            break
        case 3:
            check(!desktop.editMode, "plain click on the bare desktop leaves widget editing")
            check(!WidgetGalleryService.open, "leaving editing closes the widget gallery")
            check(test.revealRequests === test.revealRequestsBeforeEditing,
                "leaving editing must not toggle show-desktop")
            desktop.enterWidgetEditMode()
            events.mousePress(test.background, 100, 100, Qt.RightButton, Qt.NoModifier, 0)
            break
        case 4:
            check(!desktop.editMode, "right click on the bare desktop leaves widget editing")
            events.mouseRelease(test.background, 100, 100, Qt.RightButton, Qt.NoModifier, 0)
            break
        case 5:
            test.catcher = find(desktop.contentItem, "desktop-background-catcher")
            check(!!test.catcher, "background catcher found")
            test.catcher.pressAndHoldInterval = 60
            events.mousePress(test.catcher, 5, 5, Qt.LeftButton, Qt.NoModifier, 0)
            break
        case 6:
            check(desktop.editMode, "long press on the background catcher enters editing")
            events.mouseRelease(test.catcher, 5, 5, Qt.LeftButton, Qt.NoModifier, 0)
            break
        case 7:
            check(desktop.editMode, "the release that entered editing must not leave it")
            events.mousePress(test.catcher, 5, 5, Qt.LeftButton, Qt.NoModifier, 0)
            events.mouseRelease(test.catcher, 5, 5, Qt.LeftButton, Qt.NoModifier, 0)
            break
        case 8:
            check(!desktop.editMode, "plain click on the background catcher leaves editing")
            events.mousePress(test.background, 100, 100, Qt.LeftButton, Qt.NoModifier, 0)
            events.mouseRelease(test.background, 100, 100, Qt.LeftButton, Qt.NoModifier, 0)
            break
        case 9:
            check(test.revealRequests === test.revealRequestsBeforeEditing + 1,
                "plain desktop click outside editing still toggles show-desktop")
            break
        }
    }

    // Entering widget editing follows KDE's widget explorer: the panel floats
    // between the top bar and the Dock with a margin on every side, and the
    // whole desktop (icons, widgets and the separate wallpaper surface through
    // DesktopEditCanvasService) zooms into the free area beside it. There is
    // no separate edit toolbar; the panel carries the catalog search.
    // Leaving restores the resting layout.
    function runWidgetLayoutStage() {
        const content = find(desktop.contentItem, "desktop-content")
        switch (test.layoutStage) {
        case 0:
            check(!!content, "desktop content container found")
            check(find(desktop.contentItem, "desktop-edit-toolbar") === null,
                "the separate edit toolbar is gone")
            check(desktop.galleryX === (desktop.leftDockReserved ? desktop.leftInset : 0)
                    + desktop.galleryMargin,
                "the widget gallery keeps a margin from the screen's left edge")
            check(desktop.galleryY === desktop.topInset + desktop.galleryMargin,
                "the gallery starts below the top bar, not at the screen edge")
            check(desktop.galleryWidth > 0 && desktop.galleryWidth <= 440,
                "the floating gallery keeps its panel width")
            check(desktop.galleryHeight === desktop.height - desktop.galleryY
                    - desktop.galleryBottomInset - desktop.galleryMargin,
                "the gallery leaves a gap above the dock")
            desktop.enterWidgetEditMode()
            // Let the zoom/slide animations settle before measuring.
            driver.interval = AppearanceTokens.motion.normalDuration + 300
            test.layoutStage = 1
            break
        case 1: {
            check(desktop.editMode, "layout checks run while editing")
            // The zoom is animated, and its first tick can lag the timer that
            // scheduled this check (mapping the gallery's Overlay surface
            // stalls the frame loop on a software-rendered compositor), so
            // wait for the resting geometry instead of a fixed delay. The
            // wait must be exact: the slow OutCubic tail stays within half a
            // pixel of the target for its last frames, and a loose tolerance
            // would measure mid-animation.
            const settled = content.scale === content.editScale
                && content.x === content.restingX
                && content.y === content.restingY
            if (!settled) {
                check(++test.layoutWaitTicks < 60,
                    "the edit-mode zoom settles: scale=" + content.scale
                        + " editScale=" + content.editScale + " x=" + content.x
                        + " restingX=" + content.restingX + " y=" + content.y
                        + " restingY=" + content.restingY)
                driver.interval = 100
                return
            }
            check(content.scale < 1, "edit mode zooms the desktop out")
            check(content.x > 0, "edit mode slides the desktop clear of the panel")
            // The wallpaper lives in another window; it must apply the very
            // same animated transform, or the scaled desktop would float over
            // an unscaled wallpaper.
            check(DesktopEditCanvasService.screenName === desktop.screen.name
                    && DesktopEditCanvasService.scale === content.scale
                    && DesktopEditCanvasService.x === content.x
                    && DesktopEditCanvasService.y === content.y,
                "the wallpaper surface follows the animated canvas transform")
            // The panel's right edge must sit left of the zoomed desktop's own
            // usable left edge, so it can never cover a card or a desktop icon.
            const zoomedLeft = content.x + content.scale * desktop.leftInset
            check(desktop.galleryX + desktop.galleryWidth <= zoomedLeft + 0.5,
                "the widget panel stays left of the zoomed desktop: panel right="
                    + (desktop.galleryX + desktop.galleryWidth) + " zoomed left="
                    + zoomedLeft + " x=" + content.x + " scale=" + content.scale
                    + " editScale=" + content.editScale + " leftInset="
                    + desktop.leftInset)
            check(content.x + content.scale * desktop.width
                    <= desktop.width + 0.5,
                "the zoomed desktop still fits inside the screen")
            desktop.leaveWidgetEditMode()
            test.layoutWaitTicks = 0
            driver.interval = 100
            test.layoutStage = 2
            break
        }
        case 2:
            check(!desktop.editMode, "layout checks leave editing")
            // Same exact-value wait as entering: the restore animation ends on
            // the binding's own 1/0/0 values.
            if (content.scale !== 1 || content.x !== 0 || content.y !== 0
                    || DesktopEditCanvasService.scale !== 1
                    || DesktopEditCanvasService.x !== 0
                    || DesktopEditCanvasService.y !== 0) {
                check(++test.layoutWaitTicks < 60,
                    "leaving editing restores the desktop's resting geometry: scale="
                        + content.scale + " x=" + content.x + " y=" + content.y
                        + " wallpaperScale=" + DesktopEditCanvasService.scale)
                driver.interval = 100
                return
            }
            check(content.scale === 1 && content.x === 0 && content.y === 0,
                "leaving editing restores the desktop's resting geometry")
            check(DesktopEditCanvasService.scale === 1
                    && DesktopEditCanvasService.x === 0
                    && DesktopEditCanvasService.y === 0,
                "leaving editing restores the wallpaper transform")
            driver.interval = 120
            test.layoutStage = 3
            break
        }
    }

    Timer {
        id: driver
        interval: 200
        running: true
        repeat: true
        onTriggered: {
            try {
                if (!AppearanceConfigService.ready || !IconAppearanceService.ready
                        || !SystemFontService.loaded || desktop.widgetCatalog.length === 0)
                    return
                switch (test.stage++) {
                case 0:
                    if (Quickshell.env("EXPECTED_WIDGET_STYLE") === "glass") {
                        check(AppearanceTokens.typography.textFamily === "Inter", "legacy font opt-out is ignored")
                        check(AppearanceConfigService.desktopFontFamily === "", "old profile follows system")
                    } else {
                        check(AppearanceConfigService.desktopFontFamily === Qt.fontFamilies()[0], "desktop family survives restart")
                        check(AppearanceTokens.typography.textFamily === Qt.fontFamilies()[0], "restored family reaches desktop")
                    }
                    check(AppearanceConfigService.widgetStyle === Quickshell.env("EXPECTED_WIDGET_STYLE"),
                        "persisted or migrated widget style")
                    ScreenLifecycle.activeScreen = desktop.screen
                    test.background = find(desktop.contentItem, "desktop-background-selection")
                    test.grid = find(desktop.contentItem, "desktop-file-grid")
                    test.cards = find(desktop.contentItem, "desktop-widget-repeater")
                    check(test.background && test.grid && test.cards, "actual desktop components loaded")
                    AppearanceConfigService.setDeskCenterWidgetVisible("groups", false)
                    while (desktop.widgetInstances.length > 0)
                        desktop.removeWidget(desktop.widgetInstances[0].id)
                    break
                case 1: {
                    check(test.cards.count === 0, "all widgets removed")
                    events.mousePress(test.background, 100, 100, Qt.RightButton, Qt.NoModifier, 0)
                    events.mouseRelease(test.background, 100, 100, Qt.RightButton, Qt.NoModifier, 0)
                    const edit = test.grid.buildContextItems().find(row => row.cmd === "editWidgets")
                    check(!!edit, "empty desktop offers Edit Widgets")
                    test.grid.runContextCmd(edit.cmd, edit)
                    check(desktop.editMode && WidgetGalleryService.open,
                        "menu opens widget gallery with zero widgets")
                    break
                }
                case 2: {
                    const clockEntry = desktop.widgetCatalog.find(
                        entry => entry.id === "org.nextkde.widget.clock.macos.analog")
                    check(!!clockEntry, "analog clock SDK package indexed")
                    desktop.addGalleryWidget(clockEntry, "1x1")
                    break
                }
                case 3:
                    check(test.cards.count === 1, "clock package added to desktop")
                    desktop.leaveWidgetEditMode()
                    check(!desktop.editMode && !WidgetGalleryService.open,
                        "leaveWidgetEditMode closes gallery")
                    events.mousePress(test.background, 100, 100, Qt.LeftButton, Qt.NoModifier, 0)
                    holdStartedAt = Date.now()
                    interval = 1000
                    break
                case 4:
                    if (!desktop.editMode && Date.now() - holdStartedAt
                            < test.background.pressAndHoldInterval + 1000) {
                        test.stage = 4
                        interval = 50
                        return
                    }
                    check(desktop.editMode, "file-grid background long press enters edit mode")
                    events.mouseMove(test.background, 125, 125, 0, Qt.LeftButton, Qt.NoModifier)
                    check(!test.background.parent.selectionBoxActive,
                        "long press consumes subsequent selection drag")
                    events.mouseRelease(test.background, 125, 125, Qt.LeftButton, Qt.NoModifier, 0)
                    events.keyClick(Qt.Key_Escape, Qt.NoModifier, 0)
                    check(!desktop.editMode && !WidgetGalleryService.open,
                        "Escape leaves widget editing")
                    events.mousePress(test.background, 100, 100, Qt.LeftButton, Qt.NoModifier, 0)
                    events.mouseMove(test.background, 160, 160, 0, Qt.LeftButton, Qt.NoModifier)
                    interval = test.background.pressAndHoldInterval + 250
                    break
                case 5:
                    check(!desktop.editMode, "box selection must not become a long press")
                    events.mouseRelease(test.background, 160, 160, Qt.LeftButton, Qt.NoModifier, 0)
                    events.mousePress(test.background, 100, 100, Qt.RightButton, Qt.NoModifier, 0)
                    break
                case 6:
                    check(!desktop.editMode, "right-button hold must not enter edit mode")
                    events.mouseRelease(test.background, 100, 100, Qt.RightButton, Qt.NoModifier, 0)
                    desktop.enterWidgetEditMode()
                    desktop.leaveWidgetEditMode()
                    interval = 120
                    for (const form of ["macos", "windows12", "material"])
                        for (const style of ["color", "glass"])
                            for (const icon of ["color", "grayscale", "tint"])
                                test.combinations.push({form, style, icon})
                    break
                default: {
                    const previous = test.combinations[test.stage - 9]
                    if (previous) {
                        const backdrop = previous.form === "material" || previous.style === "glass"
                        check(AppearanceTokens.content.onBackdrop === backdrop,
                            "content ink follows widget surface")
                        if (previous.form !== "material") {
                            const card = test.cards.itemAt(0)
                            check(!!card, "macos card present in " + JSON.stringify(previous))
                            check(card.usesColorArtwork === (previous.style === "color"),
                                "card artwork independent of icon colour: " + JSON.stringify(previous))
                            check(!!card.blurRegion === backdrop, "correct compositor surface backend")
                        } else {
                            check(test.cards.count === 0,
                                "macos package parks cleanly while material style is active")
                        }
                    }
                    const next = test.combinations[test.stage - 8]
                    if (next) {
                        AppearanceConfigService.shellStyle = next.form
                        AppearanceConfigService.updateWidgetStyle(next.style)
                        IconAppearanceService.mode = next.icon
                        return
                    }
                    if (AppearanceConfigService.shellStyle !== "macos") {
                        AppearanceConfigService.shellStyle = "macos"
                        AppearanceConfigService.updateWidgetStyle("color")
                        IconAppearanceService.mode = "grayscale"
                        return
                    }
                    check(test.cards.count === 1,
                        "parked macos package restores automatically when switching back from material")
                    if (test.gestureStage < 10) {
                        runWidgetEditGestureStage(test.gestureStage++)
                        return
                    }
                    if (test.layoutStage < 3) {
                        runWidgetLayoutStage()
                        return
                    }
                    AppearanceConfigService.updateWidgetStyle("color")
                    AppearanceConfigService.updateDesktopFontFamily(Qt.fontFamilies()[0])
                    // The sandbox splash image is not opened here; these checks
                    // cover the persisted path rules that its own process shares.
                    AppearanceConfigService.updateSplashBackgroundMode("solid")
                    check(AppearanceConfigService.updateSplashBackgroundImage(
                        "/home/u/start #1 100%.png"),
                        "choosing an image switches the splash to image mode")
                    check(AppearanceConfigService.splashBackgroundMode === "image"
                        && AppearanceConfigService.splashBackgroundImage
                            === "/home/u/start #1 100%.png",
                        "splash path keeps URL-significant filename characters")
                    check(!AppearanceConfigService.updateSplashBackgroundImage(
                        "https://example.com/splash.png"),
                        "splash rejects a remote image URL")
                    check(AppearanceConfigService.updateSplashBackgroundMode("solid"),
                        "splash returns to the solid surface")
                    check(AppearanceConfigService.updateSplashBackgroundImage(
                        "/home/u/start #1 100%.png"),
                        "reselecting the stored image returns to image mode")
                    check(AppearanceConfigService.splashBackgroundMode === "image",
                        "reselecting the image is not a no-op while solid")
                    console.log("WIDGET_EXPERIENCE_PASS")
                    running = false
                    finish.start()
                }
                }
            } catch (error) {
                console.error("WIDGET_EXPERIENCE_FAIL: " + error)
                Qt.quit()
            }
        }
    }
    Timer { id: finish; interval: 600; onTriggered: Qt.quit() }
    Timer { interval: 90000; running: true; onTriggered: { console.error("WIDGET_EXPERIENCE_FAIL: timeout"); Qt.quit() } }
}
