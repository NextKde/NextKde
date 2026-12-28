import QtQuick
import QtTest
import Quickshell
import qs.desktop.modules.dock

// A Dock card opens its popup when the pointer rests on it, but not while the
// Dock is edited: the widget library then covers the same place.
ShellRoot {
    id: test
    readonly property var cards: [
        { name: "bottom", item: bottom },
        { name: "side", item: side }
    ]
    property int card: 0
    property int step: 0
    property int ticks: 0
    function check(condition, message) {
        if (!condition)
            throw new Error(cards[card].name + ": " + message)
    }
    // Longer than the opening delay.
    readonly property int rest: 12

    Window {
        visible: true
        width: 600
        height: 300
        Item {
            id: scene
            anchors.fill: parent
            // Both centre themselves in the Dock's row.
            Item {
                width: 300
                height: 100
                DockInfoCarousel {
                    id: bottom
                    iconSize: 48
                    contentThickness: 60
                    dockHeight: 70
                    widthUnits: 4
                    cardOrder: ["test.card"]
                    dockPackages: [{ id: "test.card", hasPopup: true, popupEntry: "Popup.qml" }]
                }
            }
            Item {
                y: 150
                width: 300
                height: 100
                DockSideInfoCarousel {
                    id: side
                    dockEdge: "left"
                    iconSize: 48
                    contentThickness: 60
                    dockHeight: 70
                    widthUnits: 4
                    cardOrder: ["test.card"]
                    dockPackages: [{ id: "test.card", hasPopup: true, popupEntry: "Popup.qml" }]
                }
            }
            TestEvent { id: events }
        }
    }

    Timer {
        interval: 50
        running: true
        repeat: true
        onTriggered: {
            try {
                const item = test.cards[test.card].item
                const popup = item.data.find(child => child.packageEntry !== undefined && child.requestedOpen !== undefined)
                const point = x => events.mouseMove(item, x, item.height / 2, 5, Qt.NoButton, Qt.NoModifier)
                if (test.step === 0) {
                    test.check(popup !== undefined, "no popup")
                    test.check(item.width > 60 && item.height > 20, "the card has a size: " + item.width + " x " + item.height)
                    point(40 + test.ticks % 2)
                    if (++test.ticks < 80 && !popup.requestedOpen)
                        return
                    test.check(popup.requestedOpen, "resting on the card opens its popup")
                    item.editMode = true
                    test.check(!popup.requestedOpen, "editing closes the popup")
                    point(590)
                } else if (test.step === 1) {
                    point(40 + test.ticks % 2)
                    if (++test.ticks < test.rest)
                        return
                    test.check(!popup.requestedOpen, "resting on the card opened its popup while editing")
                    item.editMode = false
                    point(590)
                } else if (test.step === 2) {
                    point(40 + test.ticks % 2)
                    if (++test.ticks < 80 && !popup.requestedOpen)
                        return
                    test.check(popup.requestedOpen, "the popup is back after editing")
                    point(590)
                    popup.dismissDockPopupImmediately()
                    if (++test.card === test.cards.length) {
                        console.log("DOCK_CARD_POPUP_PASS")
                        Qt.quit()
                    }
                    test.step = -1
                }
                test.ticks = 0
                ++test.step
            } catch (error) {
                console.error("FAIL " + error)
                Qt.quit()
            }
        }
    }
}
