import QtQuick
import Quickshell
import qs.desktop.modules.common
import "desktop/modules/deskcenter/ActivityAppRows.mjs" as ActivityAppRows

Scope {
    id: test

    readonly property string fixtureRoot: Quickshell.env("KOS_ICON_RUNTIME_ROOT")
    readonly property string absoluteSvg: fixtureRoot + "/custom-svg.svg"
    readonly property string absolutePng: fixtureRoot + "/custom-image.png"
    readonly property string fileUrlSvg: "file://" + fixtureRoot + "/file-url.svg"
    readonly property string missingPath: fixtureRoot + "/missing.svg"
    readonly property string dataUrl: "data:image/svg+xml," + encodeURIComponent(
        '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">'
        + '<rect width="32" height="32" fill="#18c4c4"/></svg>')
    readonly property int themeRevision: IconThemeReloadService.revision
    readonly property bool cacheAllowed: IconThemeReloadService.pixmapCacheAllowed

    // Every theme-dependent source reads themeRevision in its own binding so
    // the production reload notification forces both resolution and painting.
    readonly property string exactSource: {
        const revision = test.themeRevision
        return revision >= 0 ? SystemIconResolver.themeIconSource("fixture-current") : ""
    }
    readonly property string inheritedSource: {
        const revision = test.themeRevision
        return revision >= 0 ? SystemIconResolver.themeIconSource("fixture-inherited") : ""
    }
    readonly property string hicolorSource: {
        const revision = test.themeRevision
        return revision >= 0 ? SystemIconResolver.themeIconSource("helium-browser") : ""
    }
    readonly property string absoluteSvgSource: {
        const revision = test.themeRevision
        return revision >= 0 ? AppPresentationService.iconSource(test.absoluteSvg) : ""
    }
    readonly property string absolutePngSource: {
        const revision = test.themeRevision
        return revision >= 0 ? AppPresentationService.iconSource(test.absolutePng) : ""
    }
    readonly property string fileUrlSource: {
        const revision = test.themeRevision
        return revision >= 0 ? AppPresentationService.iconSource(test.fileUrlSvg) : ""
    }
    readonly property string dataUrlSource: {
        const revision = test.themeRevision
        return revision >= 0 ? AppPresentationService.iconSource(test.dataUrl) : ""
    }
    readonly property string missingSource: {
        const revision = test.themeRevision
        return revision >= 0 ? SystemIconResolver.themeIconSource("fixture-missing") : ""
    }
    readonly property string emptySource: {
        const revision = test.themeRevision
        return revision >= 0 ? AppPresentationService.iconSource("") : ""
    }
    readonly property string candidateSource: {
        const revision = test.themeRevision
        return revision >= 0 ? SystemIconResolver.sourceFromCandidates(
            ["fixture-missing", "fixture-inherited"], "") : ""
    }
    readonly property string validFallbackSource: {
        const revision = test.themeRevision
        return revision >= 0 ? ActivityAppRows.usableIconSource(
            "image://icon/fixture-missing?fallback=fixture-inherited",
            name => SystemIconResolver.canResolveThemeIcon(name)) : ""
    }
    readonly property string invalidQuerySource: {
        const revision = test.themeRevision
        return revision >= 0 ? ActivityAppRows.usableIconSource(
            "image://icon/fixture-current?path=" + encodeURIComponent(test.absoluteSvg),
            name => SystemIconResolver.canResolveThemeIcon(name)) : ""
    }
    readonly property string appCurrentSource: {
        const revision = test.themeRevision
        return revision >= 0 ? AppPresentationService.iconSource("fixture-current") : ""
    }
    readonly property string normalizedSource: {
        const revision = test.themeRevision
        return revision >= 0 ? ActivityAppRows.usableIconSource(
            "fixture-inherited",
            name => SystemIconResolver.canResolveThemeIcon(name)) : ""
    }
    readonly property string absoluteMissingSource: {
        const revision = test.themeRevision
        return revision >= 0 ? ActivityAppRows.usableIconSource(
            test.missingPath,
            name => SystemIconResolver.canResolveThemeIcon(name)) : ""
    }
    readonly property string wrappedMissingSource: {
        const revision = test.themeRevision
        return revision >= 0 ? ActivityAppRows.usableIconSource(
            "image://icon/" + test.missingPath,
            name => SystemIconResolver.canResolveThemeIcon(name)) : ""
    }

    property int phase: 0
    property int attempts: 0
    property int initialRevision: 0
    property string initialExactSource: ""

    function assert(condition, message) {
        if (!condition)
            throw new Error(message)
    }

    function validateSources() {
        assert(IconThemeReloadService.activeTheme === (test.phase === 0 ? "fixture-a" : "fixture-b"),
            "Unexpected active icon theme: " + IconThemeReloadService.activeTheme)
        assert(test.exactSource.length > 0, "Current theme icon did not resolve")
        assert(test.inheritedSource.length > 0, "Inherited theme icon did not resolve")
        assert(test.hicolorSource.length > 0, "hicolor fallback icon did not resolve")
        assert(test.absoluteSvgSource.length > 0, "Absolute SVG did not resolve")
        assert(test.absolutePngSource.length > 0, "Absolute PNG did not resolve")
        assert(test.fileUrlSource === test.fileUrlSvg, "file:// source changed")
        assert(test.dataUrlSource === test.dataUrl, "data: source changed")
        assert(test.missingSource === "", "Missing theme icon leaked a source")
        assert(test.emptySource === "", "Empty source did not stay empty")
        assert(test.candidateSource.length > 0, "Candidate fallback did not resolve")
        assert(test.validFallbackSource.length > 0, "Valid fallback was rejected")
        assert(test.invalidQuerySource === "", "Invalid path query was accepted")
        assert(test.appCurrentSource.length > 0, "AppPresentationService did not resolve")
        assert(test.normalizedSource.length > 0, "Bare resolved theme name was rejected")
        assert(test.absoluteMissingSource === "file://" + test.missingPath,
            "Missing absolute path must stay a file URL")
        assert(test.wrappedMissingSource === "",
            "Missing provider-wrapped absolute path must become empty")
    }

    function checkCellReady(index) {
        const item = grid.children[index]
        assert(item, "Missing icon cell " + index)
        if (index === 14) {
            assert(item.source === test.absoluteMissingSource,
                "Missing absolute cell lost its file URL")
            return item.imageStatus === Image.Error
        }
        if (item.source === "")
            return item.imageStatus === Image.Null
        return item.imageStatus === Image.Ready
    }

    function allCellsReady() {
        for (let index = 0; index < 16; ++index) {
            if (!checkCellReady(index))
                return false
        }
        return true
    }

    function saveInitial() {
        scene.grabToImage(function(result) {
            assert(result.saveToFile(Quickshell.env("KOS_ICON_RUNTIME_INITIAL")),
                "Initial capture failed")
            test.initialRevision = IconThemeReloadService.revision
            test.initialExactSource = test.exactSource
            test.phase = 1
            initialTimer.stop()
            console.error("ICON_RUNTIME_READY")
        })
    }

    function saveUpdated() {
        assert(IconThemeReloadService.activeTheme === "fixture-b",
            "Theme reload did not reach fixture-b")
        assert(IconThemeReloadService.revision > test.initialRevision,
            "Theme revision did not increase")
        assert(!IconThemeReloadService.pixmapCacheAllowed,
            "Old-theme pixmap cache remained enabled")
        assert(test.exactSource === test.initialExactSource,
            "Stable provider URL changed during theme reload")
        validateSources()
        assert(allCellsReady(), "Rendered icon cells were not ready after theme reload")
        scene.grabToImage(function(result) {
            assert(result.saveToFile(Quickshell.env("KOS_ICON_RUNTIME_UPDATED")),
                "Updated capture failed")
            console.error("ICON_RUNTIME_PASS")
            Qt.quit()
        })
    }

    onThemeRevisionChanged: {
        if (test.phase !== 1)
            return
        assert(test.themeRevision > test.initialRevision,
            "Theme revision moved backwards")
        assert(!test.cacheAllowed, "Pixmap cache was not disabled with the revision")
        test.phase = 2
        updateTimer.restart()
    }

    FloatingWindow {
        id: window
        visible: true
        implicitWidth: 168
        implicitHeight: 168
        color: "#202020"

        Rectangle {
            id: scene
            anchors.fill: parent
            color: "#202020"

            Grid {
                id: grid
                x: 8
                y: 8
                columns: 4
                spacing: 8

                AppIcon { width: 32; height: 32; source: test.exactSource }
                AppIcon { width: 32; height: 32; source: test.inheritedSource }
                AppIcon { width: 32; height: 32; source: test.hicolorSource }
                AppIcon { width: 32; height: 32; source: test.absoluteSvgSource }
                AppIcon { width: 32; height: 32; source: test.absolutePngSource }
                AppIcon { width: 32; height: 32; source: test.fileUrlSource }
                AppIcon { width: 32; height: 32; source: test.dataUrlSource }
                AppIcon { width: 32; height: 32; source: test.missingSource }
                AppIcon { width: 32; height: 32; source: test.emptySource }
                AppIcon { width: 32; height: 32; source: test.candidateSource }
                AppIcon { width: 32; height: 32; source: test.validFallbackSource }
                AppIcon { width: 32; height: 32; source: test.invalidQuerySource }
                AppIcon { width: 32; height: 32; source: test.appCurrentSource }
                AppIcon { width: 32; height: 32; source: test.normalizedSource }
                AppIcon { width: 32; height: 32; source: test.absoluteMissingSource }
                AppIcon { width: 32; height: 32; source: test.wrappedMissingSource }
            }
        }
    }

    Timer {
        id: initialTimer
        running: true
        repeat: true
        interval: 150
        onTriggered: {
            if (test.phase !== 0)
                return
            test.attempts++
            if (test.attempts > 80)
                throw new Error("Initial icon render did not settle")
            if (IconThemeReloadService.activeTheme !== "fixture-a"
                    || !test.allCellsReady())
                return
            test.validateSources()
            test.saveInitial()
        }
    }

    Timer {
        id: updateTimer
        repeat: false
        interval: 800
        onTriggered: test.saveUpdated()
    }
}
