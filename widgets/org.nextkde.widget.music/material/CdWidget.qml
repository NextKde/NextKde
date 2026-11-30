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

    readonly property string surfaceShape: "roundedRect"
    readonly property var media: (host && !host.isPreview && host.media) ? host.media : snapshot

    readonly property var pal: appearance?.palette ?? ({})
    readonly property color onSurface: pal.onSurface ?? appearance?.foreground ?? "#1e293b"
    readonly property color onSurfaceVariant: pal.onSurfaceVariant ?? "#64748b"
    readonly property color surfaceContainer: pal.surfaceContainer ?? "#ececef"
    readonly property color primaryCol: pal.primary ?? "#2563eb"
    readonly property color onPrimaryCol: pal.onPrimary ?? "#ffffff"

    Shared.CdMusicContent {
        anchors.fill: parent
        widgetSize: root.widgetSize
        appearance: root.appearance
        mediaData: root.media
        host: root.host
        lastActionResult: root.lastActionResult
        onActionRequested: (action, payload) => root.actionRequested(action, payload)

        primaryInk: root.onSurface
        subtleInk: root.onSurfaceVariant
        progressTrackColor: Qt.rgba(root.onSurface.r, root.onSurface.g, root.onSurface.b, 0.18)
        progressActiveColor: root.primaryCol
        hubCenterColor: root.surfaceContainer
        controlBgColor: root.primaryCol
        controlInkColor: root.onPrimaryCol
        cornerRadius: 28
    }
}
