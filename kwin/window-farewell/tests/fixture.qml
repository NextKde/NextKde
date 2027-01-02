import QtQuick
import Quickshell

ShellRoot {
    // A layer-shell panel must never be faded by the farewell effect.
    PanelWindow {
        visible: true
        anchors { top: true; left: true; right: true }
        implicitHeight: 36
        color: "#203040"
    }
    Window {
        id: one
        visible: true
        width: 300; height: 200
        title: "farewell-one"
        color: "#ff2020"
        x: 40; y: 60
    }
    Window {
        id: two
        visible: true
        width: 300; height: 200
        title: "farewell-two"
        color: "#20c020"
        x: 120; y: 120
    }
    Window {
        id: three
        visible: true
        width: 300; height: 200
        title: "farewell-three"
        color: "#2040ff"
        x: 200; y: 180
    }
    // Minimized by a KWin script before play(); must be skipped.
    Window {
        id: four
        visible: true
        width: 260; height: 160
        title: "farewell-minimized"
        color: "#e0e000"
        x: 380; y: 60
    }
}
