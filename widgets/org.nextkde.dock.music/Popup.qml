import QtQuick
import QtQuick.Effects

// Hover detail: full now-playing surface with artwork ambient tint & seekable
// progress bar. Host owns the popup shell (300px wide).
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance

    readonly property real textScale: appearance?.textScale ?? 1
    property var host: null

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var mediaData: liveMode ? (host.media ?? snapshot) : snapshot
    readonly property bool material: appearance?.style === "material"
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property var pal: material ? (appearance?.palette ?? ({})) : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? appearance?.foreground ?? "#1e293b")
        : (appearance?.foreground ?? (appearance?.isDark ? "#fbfcff" : "#0e1015"))
    readonly property color accent: material
        ? (pal.primary ?? "#2563eb")
        : (appearance?.isDark ? "#ffffff" : "#007aff")
    readonly property color accentInk: material
        ? (pal.onPrimary ?? "#ffffff")
        : (appearance?.isDark ? "#111318" : "#ffffff")
    readonly property string artworkUrl: String(mediaData?.artworkUrl ?? "")
    readonly property bool playing: Boolean(mediaData?.hasPlayer) && Boolean(mediaData?.playing)
    readonly property bool canSeek: Boolean(mediaData?.canSeek)
    readonly property real lengthSeconds: Number(mediaData?.lengthSeconds ?? 0)
    readonly property real progress: lengthSeconds > 0
        ? Math.max(0, Math.min(1, Number(mediaData?.positionSeconds ?? 0) / lengthSeconds))
        : 0

    function fmt(seconds) {
        const v = Math.max(0, Math.floor(Number(seconds) || 0))
        return Math.floor(v / 60) + ":" + String(v % 60).padStart(2, "0")
    }
    function act(action, payload) {
        if (liveMode) host.invokeAction(action, payload ?? ({}))
    }
    function artTint(hexStr, alpha) {
        if (!hexStr || String(hexStr).length === 0) return "transparent"
        return Qt.alpha(Qt.color(String(hexStr)), alpha)
    }

    implicitHeight: col.implicitHeight + 28

    // Cover-art ambient horizontal wash inside the host popup shell (macOS mode)
    Rectangle {
        anchors.fill: parent
        radius: 18
        visible: !root.material && Boolean(root.mediaData?.artworkColors?.ready)
        color: "transparent"
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: root.artTint(root.mediaData?.artworkColors?.primary, 0.28) }
            GradientStop { position: 0.52; color: root.artTint(root.mediaData?.artworkColors?.secondary, 0.20) }
            GradientStop { position: 1.0; color: root.artTint(root.mediaData?.artworkColors?.primary, 0.10) }
        }
    }

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 10

        Row {
            width: parent.width
            spacing: 12

            Item {
                width: 72
                height: 72

                Rectangle {
                    id: coverMask
                    anchors.fill: parent
                    radius: 8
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
                        maskSource: coverMask
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 8
                    visible: !art.visible
                    color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.14)
                    Text {
                        anchors.centerIn: parent
                        text: "♫"
                        color: root.accent
                        font { pixelSize: 30; weight: Font.Bold }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.act("media.raise-player")
                }
            }

            Column {
                width: parent.width - 84
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Text {
                    width: parent.width
                    text: String(root.mediaData?.title || (root.isZh ? "未播放曲目" : root.isPt ? "Nenhuma faixa tocando" : "No track playing"))
                    color: root.ink
                    elide: Text.ElideRight
                    // Only the placeholder: a long title is shortened instead.
                    fontSizeMode: root.mediaData?.title ? Text.FixedSize : Text.HorizontalFit
                    minimumPixelSize: 10
                    font { pixelSize: Math.round(16 * root.textScale); weight: Font.Bold }
                    textFormat: Text.PlainText
                }
                Text {
                    width: parent.width
                    text: String(root.mediaData?.artist || (root.isZh ? "未知艺术家" : root.isPt ? "Artista desconhecido" : "Unknown artist"))
                    color: root.ink
                    opacity: 0.72
                    elide: Text.ElideRight
                    font.pixelSize: Math.round(12 * root.textScale)
                    textFormat: Text.PlainText
                }
                Text {
                    width: parent.width
                    text: String(root.mediaData?.album || "")
                    color: root.ink
                    opacity: 0.62
                    elide: Text.ElideRight
                    font.pixelSize: Math.round(11 * root.textScale)
                    textFormat: Text.PlainText
                }
            }
        }

        Item {
            id: progressArea
            width: parent.width
            height: root.textScale > 1 ? Math.ceil(track.y + track.height + elapsed.implicitHeight) : 20

            Rectangle {
                id: track
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 4 }
                height: 4
                radius: 2
                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
                Rectangle {
                    width: track.width * root.progress
                    height: parent.height
                    radius: 2
                    color: root.accent
                }
            }

            MouseArea {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 14
                acceptedButtons: Qt.LeftButton
                cursorShape: root.liveMode && root.canSeek && root.lengthSeconds > 0
                    ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: function(mouse) {
                    if (!root.liveMode || !root.canSeek || root.lengthSeconds <= 0 || width <= 0)
                        return
                    const ratio = Math.max(0, Math.min(1, mouse.x / width))
                    root.act("media.seek", { positionSeconds: Math.round(ratio * root.lengthSeconds) })
                }
            }

            Text {
                id: elapsed
                anchors { left: parent.left; bottom: parent.bottom }
                text: root.fmt(root.mediaData?.positionSeconds)
                color: root.ink
                opacity: 0.6
                font.pixelSize: Math.round(10 * root.textScale)
            }
            Text {
                anchors { right: parent.right; bottom: parent.bottom }
                text: root.fmt(root.lengthSeconds)
                color: root.ink
                opacity: 0.6
                font.pixelSize: Math.round(10 * root.textScale)
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 18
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
                    width: primary ? 40 : 32
                    height: width
                    ink: primary ? root.accentInk : root.ink
                    fill: primary ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.14)
                    onClicked: root.act(mediaAction)
                }
            }
        }

        Text {
            width: parent.width
            visible: String(root.mediaData?.lyric ?? "").length > 0
            text: String(root.mediaData?.lyric ?? "")
            color: root.ink
            opacity: 0.78
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: Math.round(12 * root.textScale)
            textFormat: Text.PlainText
        }
    }
}
