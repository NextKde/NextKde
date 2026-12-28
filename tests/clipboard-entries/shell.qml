import QtQuick
import Quickshell
import QtTest
import qs.desktop.modules.quicksearch

ShellRoot {
    Item {
        id: root

        // The panel needs a compositor; its rows read the service like this.
        Repeater {
            id: rows
            model: ClipboardService.entries
            Item {
                required property var modelData
                readonly property string preview: {
                    ClipboardService.thumbnailRevision
                    return ClipboardService.thumbnailSourceFor(modelData)
                }
                readonly property string pinId: {
                    ClipboardService.pinnedRevision
                    return ClipboardService.pinIdFor(modelData)
                }
            }
        }

        TestCase {
            id: test
            when: false
        }

        function check(ok, message) {
            if (!ok)
                throw new Error(message)
        }
        function until(done, message) {
            for (let i = 0; i < 100 && !done(); i++)
                test.wait(30)
            root.check(done(), message)
        }

        Timer {
            interval: 50
            running: true
            onTriggered: {
                try {
                    const row = index => rows.itemAt(index)
                    root.until(() => rows.count === 6, "the history is listed")
                    root.until(() => row(1).pinId !== "", "the pinned screenshot is pinned")
                    test.wait(300)
                    root.check(row(0).pinId === "", "the one that looks like it is not pinned")
                    const previews = [0, 1, 2, 3, 4, 5].map(index => row(index).preview)
                    root.check(previews.join(" ") === "file:///thumb/9.png file:///thumb/8.png "
                        + " file:///thumb/6.png file:///thumb/5.png ",
                        "every preview but the broken one: " + previews.join(" "))

                    ClipboardService.copyEntry({ selectionRecord: row(0).modelData.record,
                        pinId: row(0).pinId })
                    ClipboardService.pinEntry(row(0).modelData.record, row(0).modelData.preview)
                    root.until(() => row(0).pinId !== "", "both can be pinned")
                    root.check(row(1).pinId !== "" && row(1).pinId !== row(0).pinId, "as two pins")
                    ClipboardService.unpinById(row(1).pinId)
                    root.until(() => row(1).pinId === "", "one can be unpinned")
                    test.wait(100)
                    root.check(row(0).pinId !== "", "the other one stays pinned")
                    console.log("CLIPBOARD_ENTRIES_PASS")
                } catch (error) {
                    console.log("FAIL " + error)
                }
                Qt.quit()
            }
        }
    }
}
