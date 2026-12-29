import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import qs.desktop.modules.platform

// Exercise real grabs after the live host exits, both while a successfully
// saved PNG is still loading and when its cache directory disappears.
ShellRoot {
    id: test
    readonly property string gate: Quickshell.env("KOS_TEST_PREVIEW_GATE") || ""
    property bool started: false
    property bool granted: false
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
            if (WidgetPreviewCache._queue.active.length)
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
        if (!test.gate && (!response.ok || !response.result.blocked))
            return test.fail("cache write failure was not set up")
        WidgetGalleryService.galleryWidth = 940
        WidgetGalleryService.galleryHeight = 510
        // For the slow read, observe the live preview on a fully open panel.
        if (!test.gate) test.populate()
        WidgetGalleryService.show()
    }
    function populate() {
        test.populated = true
        const dir = Quickshell.env("KOS_TEST_PREVIEW")
        WidgetGalleryService.catalog = [{
            id: "org.example.test", name: "Preview", style: WidgetRegistry.activePackageStyle,
            category: "utility", containers: ["desktop"], available: true, revision: "1",
            sizes: [[1, 1]], defaultSize: [1, 1],
            widgetEntry: dir + "/Widget.qml", snapshotEntry: dir + "/Snapshot.qml"
        }]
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
                if (test.gate) test.openGallery()
                else PlatformClient.request("test.blockPreviewCache", {}, test.openGallery)
                return
            }
            const queue = WidgetPreviewCache._queue
            if (test.checked) {
                if (window.visible) return
                if (queue.active.length || queue.pending.length || test.find(window.contentItem, x => x instanceof WidgetPreviewHost))
                    return test.fail("preview resources still active after close")
                console.log("GALLERY_PREVIEW_PASS")
                Qt.quit()
                return
            }
            if (window.openProgress !== 1) return
            if (!test.populated) return test.populate()
            const card = test.find(window.contentItem, x => x.slotKey === "org.example.test@1x1")
            if (!test.granted) return
            if (!card) return test.fail("missing preview card")
            const host = test.find(card, x => x instanceof WidgetPreviewHost)
            const live = test.find(card, x => x.objectName === "preview-test-live")
            if (test.gate && host && live && !test.sawLive)
                test.sawLive = test.visiblePixels(card, "live")
            if (queue.active.length || queue.pending.length) return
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
