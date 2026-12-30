import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import qs.desktop.modules.platform

// Exercise queued work at close, the live-to-PNG handoff, and failed writes.
ShellRoot {
    id: test
    readonly property string gate: Quickshell.env("KOS_TEST_PREVIEW_GATE") || ""
    readonly property string scenario: Quickshell.env("KOS_TEST_PREVIEW_CASE") || ""
    readonly property bool closeQueued: scenario === "close" || scenario === "close-now"
    readonly property bool closePaused: scenario === "close-paused"
    readonly property bool closeDock: scenario === "close-dock"
    property bool started: false
    property bool granted: false
    property bool queuedGranted: false
    property bool checked: false
    property bool populated: false
    property bool sawLive: false
    property string reader: "blocked"
    property bool keptPreview: false

    // Occupy the async reader before the real gallery requests its PNG.
    Image {
        id: blocker
        visible: false
        cache: false
        asynchronous: true
        source: test.populated ? test.gate : ""
    }
    TestResult { id: pixels }
    WidgetGalleryWindow {
        id: window
        shouldShow: WidgetGalleryService.open
    }
    Connections {
        target: WidgetPreviewCache
        function onQueueRevisionChanged() {
            const active = WidgetPreviewCache._queue.active
            if (test.closeQueued && active.some(entry => entry.slotKey === "org.example.queued@1x1"))
                test.queuedGranted = true
            if (active.length)
                test.granted = true
        }
    }
    function find(item, match) {
        if (match(item)) return item
        for (const child of item.children) {
            const found = find(child, match)
            if (found) return found
        }
        return null
    }
    function fail(message) {
        console.error("GALLERY_PREVIEW_FAIL", message)
        Qt.quit()
    }
    function openGallery(response) {
        if (test.scenario === "write-failure" && (!response.ok || !response.result.blocked))
            return test.fail("cache write failure was not set up")
        WidgetGalleryService.galleryWidth = 940
        WidgetGalleryService.galleryHeight = test.closeQueued ? 900 : 510
        // Populate after opening unless the case exercises initial layout.
        if (test.scenario === "close-now" || test.scenario === "write-failure") test.populate()
        WidgetGalleryService.show(null, test.closeDock ? "dock" : "all")
        if (test.scenario === "close-now") test.closeWithWork()
    }
    function populate() {
        test.populated = true
        const dir = Quickshell.env("KOS_TEST_PREVIEW")
        const entry = {
            id: "org.example.test", name: "Preview", style: WidgetRegistry.activePackageStyle,
            category: "utility", containers: [test.closeDock ? "dock" : "desktop"], available: true, revision: "1",
            sizes: [[1, 1]], defaultSize: [1, 1],
            widgetEntry: dir + "/Widget.qml",
            snapshotEntry: dir + (test.closePaused || test.closeDock ? "/Queued.qml" : "/Snapshot.qml")
        }
        if (test.closeQueued) {
            WidgetGalleryService.catalog = ["first", "second", "queued"].map((key, i) => Object.assign({}, entry, {
                id: "org.example." + key, name: "Preview " + i,
                snapshotEntry: dir + (key === "queued" ? "/Queued.qml" : "/Pending.qml")
            }))
        } else {
            WidgetGalleryService.catalog = [entry]
        }
    }
    function closeWithWork() {
        const q = WidgetPreviewCache._queue
        if (q.active.length !== 2 || q.pending.length !== 1 || q.pending[0].slotKey !== "org.example.queued@1x1")
            return test.fail("expected two running previews and a third waiting")
        console.log("GALLERY_CLOSE_REQUEST")
        test.checked = true
        WidgetGalleryService.hide()
    }
    function visiblePixels(card, stage) {
        const surface = window.contentItem
        const frame = pixels.grabImage(surface)
        const qa = Quickshell.env("KOS_WIDGET_QA")
        if (qa) frame.save(qa + "/" + stage + ".png")
        function color(offset) {
            const pos = card.mapToItem(surface, card.width / 2 + offset * card.previewWidth, card.previewHeight / 2)
            return frame.pixel(Math.round(pos.x * frame.width / surface.width), Math.round(pos.y * frame.height / surface.height))
        }
        const left = color(-0.25)
        const center = color(0)
        console.log("GALLERY_PIXELS", stage, left, center)
        return Qt.colorEqual(left, "#df692d") && Qt.colorEqual(center, "#3161bf")
    }

    function checkSavedPreview(card) {
        const file = card.desiredFileName
        const url = WidgetPreviewCache.fileUrlFor(file)
        const disk = test.find(card, x => x instanceof Image && String(x.source) === url)
        if (!card.hasExactCache || !disk) return false
        if (test.reader === "blocked") {
            test.reader = "releasing"
            const loading = disk.status === Image.Loading && blocker.status === Image.Loading
            console.log("GALLERY_LOADING", file, loading, "sawLive", test.sawLive)
            test.keptPreview = test.visiblePixels(card, "loading")
            // Release even on pixel failure so the reader can exit.
            PlatformClient.request("test.releasePreview", {file}, response => {
                if (!response.ok || !response.result.valid || !response.result.waiting || !loading || !test.sawLive)
                    return test.fail("did not exercise live preview to pending PNG")
                console.log("GALLERY_RELEASE", response.result.bytes)
                test.reader = "released"
            })
            return false
        }
        if (test.reader !== "released" || disk.status !== Image.Ready || blocker.status !== Image.Ready)
            return false
        if (!disk.visible || !test.visiblePixels(card, "ready"))
            return test.fail("saved PNG is not displayed")
        if (test.find(disk.parent, x => x instanceof Image && x !== disk && (String(x.source) || x.status !== Image.Null)))
            return test.fail("temporary preview not released")
        if (!test.keptPreview)
            return test.fail("preview disappeared while saved PNG was loading")
        return true
    }

    Timer {
        running: true
        repeat: true
        interval: 16
        onTriggered: {
            if (!test.started) {
                if (!PlatformClient.connected || !WidgetPreviewCache.dirReady || !AppearanceConfigService.textScaleReady)
                    return
                test.started = true
                if (test.scenario === "write-failure") PlatformClient.request("test.blockPreviewCache", {}, test.openGallery)
                else test.openGallery()
                return
            }
            const queue = WidgetPreviewCache._queue
            if (test.checked) {
                if (window.visible) return
                if (test.queuedGranted) return test.fail("queued preview granted during close")
                if (queue.active.length || queue.pending.length || test.find(window.contentItem, x => x instanceof WidgetPreviewHost))
                    return test.fail("preview resources still active after close")
                console.log("GALLERY_PREVIEW_PASS")
                Qt.quit()
                return
            }
            if (window.openProgress !== 1) return
            if (!test.populated) return test.populate()
            if (test.closeQueued) return test.closeWithWork()
            if (test.closeDock) {
                const dock = test.find(window.contentItem, x => x instanceof WidgetPreviewHost)
                if (!dock?.ready) return
                const revision = dock.packageRevision
                WidgetGalleryService.hide()
                if (revision === "1") {
                    if (!window.visible || window.shouldShow) return test.fail("expected a fading panel")
                    WidgetGalleryService.catalog = [Object.assign({}, WidgetGalleryService.catalog[0], { revision: "2" })]
                    console.log("GALLERY_REOPEN")
                    WidgetGalleryService.show(null, "dock")
                } else if (revision === "2") {
                    test.checked = true
                } else {
                    return test.fail("unexpected Dock package revision")
                }
                return
            }
            const card = test.find(window.contentItem, x => x.slotKey === "org.example.test@1x1")
            if (!test.granted) return
            if (!card) return test.fail("missing preview card")
            const host = test.find(card, x => x instanceof WidgetPreviewHost)
            const live = test.find(card, x => x.objectName === "preview-test-live")
            if (test.gate && host && live && !test.sawLive)
                test.sawLive = test.visiblePixels(card, "live")
            if (queue.active.length || queue.pending.length) return
            if (test.closePaused) {
                if (!host?.failed || !WidgetCrashGuard.isBlocked("org.example.test", "1"))
                    return test.fail("expected a paused preview without a slot")
                test.checked = true
                WidgetGalleryService.hide()
                if (!window.visible || window.shouldShow || !WidgetCrashGuard.reEnable("org.example.test"))
                    return test.fail("could not re-enable during fade")
                return
            }
            if (host || live) return test.fail("live preview still present after release")
            if (test.gate) {
                if (!test.checkSavedPreview(card)) return
            } else if (card.hasExactCache || !test.visiblePixels(card, "write-failure")) {
                return test.fail("preview disappeared after failed PNG write")
            }
            test.checked = true
            WidgetGalleryService.hide()
        }
    }
}
