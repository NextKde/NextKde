import QtQuick
import QtQuick.Controls
import "org.nextkde.example.clock" as Clock

ApplicationWindow {
    id: root
    width: 460
    height: 360
    visible: true
    title: "数字时钟 · QML 组件原型"

    readonly property bool live: dataMode.currentIndex === 1
    readonly property int cellSize: 168
    readonly property int cellGap: 12
    readonly property var widgetSize: [1, 1]
    property date now: new Date()
    property bool format24h: true
    readonly property bool glassIsDark: glassDarkMode.checked
    readonly property bool effectiveDark: transparentMode.checked
        ? root.glassIsDark : root.palette.window.hsvValue < 0.5
    readonly property color effectiveForeground: transparentMode.checked
        ? (root.glassIsDark ? "#ffffff" : "#111827")
        : root.palette.windowText
    readonly property var appearance: ({
        isDark: root.effectiveDark,
        foreground: root.effectiveForeground,
        transparent: transparentMode.checked,
        style: "macos"
    })
    readonly property var clockData: live ? {
        time24h: Qt.formatTime(now, "HH:mm"),
        time12h: Qt.formatTime(now, "h:mm AP"),
        timeText: root.format24h ? Qt.formatTime(now, "HH:mm") : Qt.formatTime(now, "h:mm AP"),
        dateText: Qt.formatDate(now, "yyyy-MM-dd"),
        hours: now.getHours(),
        minutes: now.getMinutes(),
        seconds: now.getSeconds(),
        weekday: now.getDay(),
        utcOffsetMinutes: -now.getTimezoneOffset()
    } : snapshot.getSnapshot(widgetSize)

    Clock.Snapshot { id: snapshot }

    onLiveChanged: if (live) now = new Date()
    Timer {
        interval: 1000
        repeat: true
        running: root.live
        onTriggered: root.now = new Date()
    }

    header: ToolBar {
        Row {
            anchors.centerIn: parent
            spacing: 12
            ComboBox { id: dataMode; model: ["样例", "实时"] }
            CheckBox { id: transparentMode; text: "透明模式" }
            CheckBox {
                id: glassDarkMode
                text: "深色玻璃"
                checked: true
                enabled: transparentMode.checked
            }
        }
    }

    // A busy backdrop so the transparent-mode text treatment has something to
    // prove itself against -- a flat window colour behind a transparent card
    // would hide how the widget keeps its text readable on any wallpaper.
    Rectangle {
        anchors.fill: parent
        visible: transparentMode.checked
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop {
                position: 0
                color: root.glassIsDark ? "#0f172a" : "#dbeafe"
            }
            GradientStop {
                position: 0.5
                color: root.glassIsDark ? "#334155" : "#fde68a"
            }
            GradientStop {
                position: 1
                color: root.glassIsDark ? "#4c1d95" : "#fbcfe8"
            }
        }
    }

    Rectangle {
        anchors.centerIn: parent
        width: root.widgetSize[0] * root.cellSize + (root.widgetSize[0] - 1) * root.cellGap
        height: root.widgetSize[1] * root.cellSize + (root.widgetSize[1] - 1) * root.cellGap
        radius: 22
        color: transparentMode.checked ? "transparent" : root.palette.window
        border.width: transparentMode.checked ? 0 : 1
        border.color: root.palette.mid
        clip: true

        Clock.Widget {
            anchors.fill: parent
            snapshot: root.clockData
            widgetSize: root.widgetSize
            appearance: root.appearance
        }
    }

    // Demonstrates the SDK's optional Settings.qml convention (section 6 of
    // the component guide) end to end, outside Quickshell: the same view
    // this package would hand the host's floating settings popup, editing
    // the same `root.format24h` that the live clock face above reads.
    footer: ToolBar {
        Clock.Settings {
            anchors.centerIn: parent
            settings: ({ format24h: root.format24h })
            onApply: next => root.format24h = next.format24h
        }
    }
}

