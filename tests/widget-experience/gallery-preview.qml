import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import qs.desktop.modules.platform

// A writable cache directory can disappear between mkdir and the first save.
// Exercise a real grab and inspect the card after its live host is released.
ShellRoot {
    id: test
    property bool started: false
    property bool granted: false
    property bool checked: false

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
        if (!response.ok || !response.result.blocked)
            return test.fail("cache write failure was not set up")
        const dir = Quickshell.env("KOS_TEST_PREVIEW")
        WidgetGalleryService.galleryWidth = 940
        WidgetGalleryService.galleryHeight = 510
        WidgetGalleryService.catalog = [{
            id: "org.example.test", name: "Preview", style: WidgetRegistry.activePackageStyle,
            category: "utility", containers: ["desktop"], available: true, revision: "1",
            sizes: [[1, 1]], defaultSize: [1, 1],
            widgetEntry: dir + "/Widget.qml", snapshotEntry: dir + "/Snapshot.qml"
        }]
        WidgetGalleryService.show()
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
                PlatformClient.request("test.blockPreviewCache", {}, test.openGallery)
                return
            }
            const queue = WidgetPreviewCache._queue
            if (!test.granted || queue.active.length || queue.pending.length)
                return
            if (test.checked) {
                if (window.visible) return
                console.log("GALLERY_PREVIEW_PASS")
                Qt.quit()
                return
            }
            if (window.openProgress !== 1) return
            const card = test.find(window.contentItem, x => x.slotKey === "org.example.test@1x1")
            if (!card || card.hasExactCache || test.find(card, x => x.objectName === "preview-test-live"))
                return test.fail("expected a released host and no disk entry")
            test.checked = true
            const surface = window.contentItem
            const pos = card.mapToItem(surface, card.width / 2, card.previewHeight / 2)
            const frame = pixels.grabImage(surface)
            const x = Math.round(pos.x * frame.width / surface.width)
            const y = Math.round(pos.y * frame.height / surface.height)
            if (!Qt.colorEqual(frame.pixel(x, y), "#3161bf"))
                return test.fail("preview disappeared after failed PNG write")
            WidgetGalleryService.hide()
        }
    }
}
