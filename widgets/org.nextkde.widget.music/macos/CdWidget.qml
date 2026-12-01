import QtQuick
import ".." as Shared

Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance
    property var host: null
    property var lastActionResult: null
    signal actionRequested(string action, var payload)

    readonly property var media: (host && !host.isPreview && host.media) ? host.media : snapshot
    readonly property bool isDark: Boolean(appearance?.isDark)
    readonly property bool isGlass: Boolean(appearance?.transparent)
    readonly property color glassFg: appearance?.foreground ?? "#ffffff"

    // Matte light-gray card matching the spinning CD aesthetic in color mode
    // (or dark charcoal in dark theme). In glass mode, DeskWidgetCard renders
    // the compositor glass surface and ignores backgroundSpec.
    readonly property var backgroundSpec: isDark
        ? ({
            orientation: "vertical",
            startColor: "#28282c",
            midColor: "#212125",
            midPosition: 0.55,
            endColor: "#1a1a1e"
        })
        : ({
            orientation: "vertical",
            startColor: "#f3f3f5",
            midColor: "#ededef",
            midPosition: 0.55,
            endColor: "#e6e6e9"
        })

    Shared.CdMusicContent {
        anchors.fill: parent
        widgetSize: root.widgetSize
        appearance: root.appearance
        mediaData: root.media
        host: root.host
        lastActionResult: root.lastActionResult
        onActionRequested: (action, payload) => root.actionRequested(action, payload)

        primaryInk: root.isGlass ? root.glassFg : (root.isDark ? "#f2f2f4" : "#1c1c1e")
        subtleInk: root.isGlass
            ? Qt.rgba(root.glassFg.r, root.glassFg.g, root.glassFg.b, 0.66)
            : (root.isDark ? "#98989d" : "#8a8a8e")
        progressTrackColor: root.isGlass
            ? Qt.rgba(root.glassFg.r, root.glassFg.g, root.glassFg.b, 0.24)
            : (root.isDark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.14))
        progressActiveColor: root.isGlass
            ? root.glassFg
            : (root.isDark ? "#e5e5ea" : "#4a4a4e")
        hubCenterColor: root.isGlass
            ? Qt.rgba(0.18, 0.18, 0.22, 0.45)
            : (root.isDark ? "#232327" : "#ececef")
        controlBgColor: root.isDark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.58)
        controlInkColor: "#ffffff"
        cornerRadius: 22
    }
}
