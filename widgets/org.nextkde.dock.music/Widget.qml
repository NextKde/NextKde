import QtQuick
import QtQuick.Effects

// Dock music card. Host owns the slot shell; macOS paints cover colours via
// `backgroundSpec`. Hidden while no MPRIS player exists.
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance
    property var host: null

    readonly property bool vertical: host?.orientation === "vertical"
    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var mediaData: liveMode ? (host.media ?? snapshot) : snapshot
    readonly property bool material: appearance?.style === "material"
    readonly property var pal: appearance?.palette ?? ({})
    readonly property color ink: material
        ? (pal.onSurface ?? "#1e293b")
        : (appearance?.transparent
            ? (appearance?.foreground ?? "white")
            : "white")
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property bool hasPlayer: Boolean(mediaData?.hasPlayer)
    readonly property bool playing: hasPlayer && Boolean(mediaData?.playing)
    readonly property string artworkUrl: String(mediaData?.artworkUrl ?? "")

    readonly property var backgroundSpec: {
        const colors = mediaData?.artworkColors
        if (!colors || !colors.ready) return null
        return {
            startColor: Qt.alpha(Qt.color(String(colors.primary)), 0.82),
            midColor: Qt.alpha(Qt.color(String(colors.secondary)), 0.64),
            endColor: Qt.alpha(Qt.color(String(colors.primary)), 0.38),
            orientation: "horizontal"
        }
    }

    function act(action) {
        if (liveMode) host.invokeAction(action, {})
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: root.act("media.raise-player")
    }

    Row {
        visible: !root.vertical
        anchors.fill: parent
        anchors.margins: 2
        spacing: Math.round(root.height * 0.18)

        Item {
            id: artBox
            width: parent.height
            height: parent.height

            Rectangle {
                id: artMask
                anchors.fill: parent
                radius: 6
                visible: false
                layer.enabled: true
            }

            Image {
                id: art
                anchors.fill: parent
                source: root.artworkUrl
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                smooth: true
                visible: root.artworkUrl.length > 0 && status === Image.Ready
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: artMask
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: 6
                visible: !art.visible
                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.16)
                Text {
                    anchors.centerIn: parent
                    text: "♫"
                    color: root.ink
                    font { pixelSize: Math.round(parent.height * 0.5); weight: Font.Bold }
                }
            }
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(1, parent.width - artBox.width - controls.width - parent.spacing * 2)
            Text {
                width: parent.width
                text: String(root.mediaData?.title || (root.isZh ? "未在播放" : root.isPt ? "Nada tocando" : "Nothing playing"))
                color: root.ink
                // Without an artist the second line is free.
                wrapMode: artist.visible ? Text.NoWrap : Text.WordWrap
                maximumLineCount: artist.visible ? 1 : 2
                elide: Text.ElideRight
                font { pixelSize: Math.max(10, Math.round(root.height * 0.30)); weight: Font.DemiBold }
                textFormat: Text.PlainText
            }
            Text {
                id: artist
                visible: text.length > 0
                width: parent.width
                text: String(root.mediaData?.artist || "")
                color: root.ink
                opacity: 0.70
                elide: Text.ElideRight
                font { pixelSize: Math.max(8, Math.round(root.height * 0.25)); weight: Font.Medium }
                textFormat: Text.PlainText
            }
        }

        Row {
            id: controls
            anchors.verticalCenter: parent.verticalCenter
            spacing: Math.round(root.height * 0.10)
            Repeater {
                model: 3
                delegate: MediaControlButton {
                    required property int index
                    readonly property string mediaAction: index === 0 ? "media.previous"
                        : index === 2 ? "media.next" : "media.toggle-play-pause"
                    objectName: mediaAction
                    primary: index === 1
                    iconName: index === 0 ? "previous" : index === 2 ? "next"
                        : root.playing ? "pause" : "play"
                    text: index === 0 ? (root.isZh ? "上一首" : root.isPt ? "Anterior" : "Previous")
                        : index === 2 ? (root.isZh ? "下一首" : root.isPt ? "Próxima" : "Next")
                        : root.playing ? (root.isZh ? "暂停" : root.isPt ? "Pausar" : "Pause") : (root.isZh ? "播放" : root.isPt ? "Reproduzir" : "Play")
                    enabled: Boolean(root.mediaData?.hasPlayer) && Boolean((index === 0 ? root.mediaData?.canPrevious
                        : index === 2 ? root.mediaData?.canNext : root.mediaData?.canTogglePlayPause) ?? !root.liveMode)
                    busy: primary && Boolean(root.mediaData?.loading)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(root.height * 0.46)
                    height: width
                    discInset: primary ? 0 : 2
                    iconSize: Math.max(12, Math.min(primary ? 16 : 14, height - 6))
                    ink: root.ink
                    fill: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, primary ? 0.20 : 0.09)
                    onClicked: root.act(mediaAction)
                }
            }
        }
    }

    Text {
        visible: root.vertical
        anchors.centerIn: parent
        text: "♫"
        color: root.ink
        font { pixelSize: Math.max(12, Math.round(root.height * 0.5)); weight: Font.Bold }
    }
}
