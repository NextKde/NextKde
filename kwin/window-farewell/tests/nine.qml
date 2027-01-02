import QtQuick
import Quickshell

// Nine application windows: exercises the 90ms stagger cap and the 720ms
// spread budget of the farewell contract.
ShellRoot {
    Window {
        visible: true
        width: 220; height: 160
        x: 40; y: 40
        title: "farewell-grid-1"
        color: Qt.hsla(0.000000, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 230; height: 160
        x: 440; y: 40
        title: "farewell-grid-2"
        color: Qt.hsla(0.111111, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 240; height: 160
        x: 840; y: 40
        title: "farewell-grid-3"
        color: Qt.hsla(0.222222, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 250; height: 160
        x: 40; y: 280
        title: "farewell-grid-4"
        color: Qt.hsla(0.333333, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 260; height: 160
        x: 440; y: 280
        title: "farewell-grid-5"
        color: Qt.hsla(0.444444, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 270; height: 160
        x: 840; y: 280
        title: "farewell-grid-6"
        color: Qt.hsla(0.555556, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 280; height: 160
        x: 40; y: 520
        title: "farewell-grid-7"
        color: Qt.hsla(0.666667, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 290; height: 160
        x: 440; y: 520
        title: "farewell-grid-8"
        color: Qt.hsla(0.777778, 0.85, 0.55, 1.0)
    }
    Window {
        visible: true
        width: 300; height: 160
        x: 840; y: 520
        title: "farewell-grid-9"
        color: Qt.hsla(0.888889, 0.85, 0.55, 1.0)
    }
}
