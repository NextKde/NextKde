import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// The black scrim for the session-end sequence, one resident surface per output.
//
// The window is mapped for the shell's whole lifetime and stays invisible and
// click-through while idle: the content item is hidden (so an idle scrim costs
// no repaints) and the window mask is an empty Region (so every click reaches
// whatever is under it). Only while SessionDeparture is running does the surface
// grow a full-screen input region, swallowing the clicks a departing session
// must not deliver to the applications it is fading out.
//
// The scrim is a plain black Rectangle whose alpha follows
// SessionDeparture.scrimOpacity -- deliberately no blur/glass material: a
// compositor blur region would have to be committed every frame of the fade and
// would still sample the very windows that are disappearing.
//
// This file builds its own per-output windows (Variants over the settled screen
// list) so DesktopEnvironment only has to instantiate it once. Do not wrap it in
// another Variants: that would create one set of windows per output per output.
Scope {
    id: root

    readonly property var screens: ScreenLifecycle.usableScreens

    // Endpoint used by the integration rehearsal, e.g.
    //   qs ipc call session-departure preview poweroff
    //   qs ipc call session-departure state
    //   qs ipc call session-departure abort
    // One handler for the whole session: it only forwards to the singleton, so
    // it does not matter which output's window happens to own the surface.
    IpcHandler {
        target: "session-departure"

        function preview(kind: string): string {
            const accepted = SessionDeparture.preview(kind)
            return root.stateWithAccepted(accepted)
        }

        function abort(): string {
            const accepted = SessionDeparture.abort()
            return root.stateWithAccepted(accepted)
        }

        function state(): string {
            return root.stateWithAccepted(true)
        }
    }

    function stateWithAccepted(accepted) {
        const snapshot = JSON.parse(SessionDeparture.snapshot())
        snapshot.accepted = accepted
        snapshot.screens = root.screens.map(function(screen) {
            return screen ? String(screen.name || "") : ""
        })
        return JSON.stringify(snapshot)
    }

    Variants {
        model: root.screens

        delegate: Component {
            PanelWindow {
                id: window
                required property var modelData

                // A layer-shell surface cannot exist without a screen, and the
                // screen list only contains settled real outputs; ScreenLifecycle
                // recreates it after an output hotplug.
                screen: window.modelData
                visible: true

                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                exclusiveZone: 0
                // Above every application and every other shell surface.
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "kos-farewell"
                // The departure is pointer-only: no keyboard focus, no grab, no
                // new focus transaction during the compositor's own fade.
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                anchors { top: true; left: true; right: true; bottom: true }
                implicitWidth: window.screen ? window.screen.width : 1920
                implicitHeight: window.screen ? window.screen.height : 1080

                // Idle: hidden content and an empty mask keep this surface free
                // and click-through. Active: a full-screen mask consumes input.
                contentItem.visible: SessionDeparture.scrimOpacity > 0
                mask: SessionDeparture.active ? activeInputRegion : idleInputRegion

                Region { id: idleInputRegion }
                Region {
                    id: activeInputRegion
                    width: window.width
                    height: window.height
                }

                Rectangle {
                    anchors.fill: parent
                    color: "black"
                    opacity: SessionDeparture.scrimOpacity
                }
            }
        }
    }
}
