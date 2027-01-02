import QtQuick
import QtQuick.Effects

Item {
    id: root

    required property var widgetSize
    required property var appearance
    required property var mediaData
    property var host: null
    property var lastActionResult: null
    signal actionRequested(string action, var payload)

    property color primaryInk: "#1c1c1e"
    property color subtleInk: "#8e8e93"
    property color progressTrackColor: Qt.rgba(0, 0, 0, 0.14)
    property color progressActiveColor: "#3a3a3c"
    property color hubCenterColor: "#e6e6e9"
    property color controlBgColor: Qt.rgba(0, 0, 0, 0.56)
    property color controlInkColor: "#ffffff"
    property real cornerRadius: 22

    readonly property int spanCols: (widgetSize && widgetSize.length >= 2) ? Number(widgetSize[0]) : 1
    readonly property int spanRows: (widgetSize && widgetSize.length >= 2) ? Number(widgetSize[1]) : 1
    readonly property real unit: Math.max(1, Math.min(width, height))
    // The disc and the transport occupy the upper half of this fixed cell.
    readonly property real compactScale: Math.min(1.2, appearance?.textScale ?? 1)
    function captionSize(minimum, ratio) {
        return Math.round(Math.max(minimum, Math.round(unit * ratio)) * compactScale)
    }
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property bool outlineText: Boolean(appearance?.transparent)
    readonly property int textStyle: outlineText ? Text.Outline : Text.Normal
    readonly property color textStyleColor: appearance?.isDark
        ? Qt.rgba(0, 0, 0, 0.52) : Qt.rgba(1, 1, 1, 0.64)

    readonly property string status: String(mediaData?.status ?? "idle")
    readonly property bool ready: status === "ready" && Boolean(mediaData?.hasPlayer)
    readonly property bool playing: ready && Boolean(mediaData?.playing)
    readonly property real lengthSeconds: Math.max(0, Number(mediaData?.lengthSeconds ?? 0))
    readonly property real positionSeconds: Math.max(0, Number(mediaData?.positionSeconds ?? 0))
    readonly property real progress: (ready && lengthSeconds > 0)
        ? Math.max(0, Math.min(1, positionSeconds / lengthSeconds))
        : 0
    readonly property string displayTitle: {
        const title = String(mediaData?.title ?? "").trim()
        if (ready && title.length > 0) return title
        return isZh ? "未在播放" : isPt ? "Nada tocando" : "Nothing playing"
    }
    readonly property string displayArtist: ready
        ? String(mediaData?.artist || mediaData?.album || "")
        : (isZh ? "点击打开播放器" : isPt ? "Clique para abrir o player" : "Tap to open player")
    readonly property string artworkUrl: ready ? String(mediaData?.artworkUrl ?? "") : ""

    readonly property bool isPreview: Boolean(host && host.isPreview)
    readonly property bool isActive: Boolean(host ? host.active : true)
    readonly property bool shouldAnimate: playing && isActive && !isPreview

    property string _feedbackText: ""
    function _handleActionResult(result) {
        if (!result || result.ok) {
            _feedbackText = ""
            return
        }
        if (result.code === "unavailable" && !root.ready) {
            _feedbackText = ""
            return
        }
        _feedbackText = result.code === "unavailable"
            ? (root.isZh ? "当前播放器不可用" : root.isPt ? "Player indisponível" : "Player unavailable")
            : String(result.message || (root.isZh ? "操作失败" : root.isPt ? "A ação falhou" : "Action failed"))
        feedbackClearTimer.restart()
    }
    function triggerAction(action, payload) {
        if (host && typeof host.invokeAction === "function") {
            _handleActionResult(host.invokeAction(action, payload))
            return
        }
        actionRequested(action, payload)
    }
    onLastActionResultChanged: _handleActionResult(lastActionResult)

    function formatSeconds(total) {
        const value = Math.max(0, Math.floor(Number(total) || 0))
        const mins = Math.floor(value / 60)
        const secs = value % 60
        return mins + ":" + (secs < 10 ? "0" + secs : String(secs))
    }

    Timer {
        id: feedbackClearTimer
        interval: 2600
        onTriggered: root._feedbackText = ""
    }

    HoverHandler {
        id: cardHover
    }

    // Card background click opens/raises the active player.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: root.triggerAction("media.raise-player", {})
    }

    // Rounded-rect mask for hardware-accelerated corner clipping of the peeking CD.
    Rectangle {
        id: cardMask
        anchors.fill: parent
        radius: Math.min(root.cornerRadius, Math.round(root.unit * 0.20))
        color: "#ffffff"
        visible: false
        layer.enabled: root.width > 0 && root.height > 0 && GraphicsInfo.api !== GraphicsInfo.Software
    }

    Item {
        id: discStage
        anchors.fill: parent
        clip: true
        layer.enabled: root.width > 0 && root.height > 0 && GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: cardMask
        }

        readonly property real discSize: Math.max(20, Math.round(root.unit * 0.48) * 2)
        readonly property real centerX: Math.round(root.width / 2)
        readonly property real centerY: Math.round(root.height * 0.015)

        // Smooth anti-aliased radial drop shadow underneath the CD.
        Canvas {
            id: discShadowCanvas
            anchors.fill: parent
            readonly property bool darkTheme: Boolean(root.appearance?.isDark)
            readonly property real dSize: discStage.discSize
            readonly property real cx: discStage.centerX
            readonly property real cy: discStage.centerY
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onDarkThemeChanged: requestPaint()
            onDSizeChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                if (width <= 0 || height <= 0) return
                const r = dSize / 2
                const maxSpread = Math.max(10, Math.round(root.unit * 0.075))
                const dy = Math.max(3, Math.round(root.unit * 0.022))
                const grad = ctx.createRadialGradient(cx, cy + dy, Math.max(1, r - 4), cx, cy + dy, r + maxSpread)
                const baseAlpha = darkTheme ? 0.44 : 0.22
                grad.addColorStop(0.0, "rgba(0, 0, 0, " + baseAlpha + ")")
                grad.addColorStop(0.45, "rgba(0, 0, 0, " + (baseAlpha * 0.45) + ")")
                grad.addColorStop(1.0, "rgba(0, 0, 0, 0)")
                ctx.fillStyle = grad
                ctx.beginPath()
                ctx.arc(cx, cy + dy, r + maxSpread, 0, Math.PI * 2)
                ctx.fill()
            }
        }

        // Rotating CD disc body.
        Item {
            id: discRotor
            x: discStage.centerX - width / 2
            y: discStage.centerY - height / 2
            width: discStage.discSize
            height: discStage.discSize

            NumberAnimation on rotation {
                from: 0
                to: 360
                duration: 16000
                loops: Animation.Infinite
                running: root.isActive && !root.isPreview
                paused: !root.shouldAnimate
            }

            Rectangle {
                id: discCircleMask
                anchors.fill: parent
                radius: width / 2
                color: "#ffffff"
                visible: false
                layer.enabled: width > 0 && height > 0
            }

            // Fallback vinyl/metallic disc when no album artwork image is loaded.
            Rectangle {
                id: fallbackDisc
                anchors.fill: parent
                radius: width / 2
                antialiasing: true
                visible: !artImage.visible

                readonly property var artColors: root.mediaData?.artworkColors
                readonly property bool hasPalette: root.ready && Boolean(artColors?.ready)
                    && String(artColors?.primary ?? "").length > 0
                    && String(artColors?.secondary ?? "").length > 0

                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: fallbackDisc.hasPalette ? String(fallbackDisc.artColors.primary) : "#84a9c8"
                    }
                    GradientStop {
                        position: 0.52
                        color: fallbackDisc.hasPalette ? String(fallbackDisc.artColors.secondary) : "#6d98bc"
                    }
                    GradientStop {
                        position: 1.0
                        color: fallbackDisc.hasPalette ? Qt.darker(String(fallbackDisc.artColors.secondary), 1.28) : "#4d789c"
                    }
                }

                // Subtle CD track grooves.
                Repeater {
                    model: [0.84, 0.70, 0.54]
                    delegate: Rectangle {
                        required property real modelData
                        anchors.centerIn: parent
                        width: Math.round(discRotor.width * modelData * 0.5) * 2
                        height: width
                        radius: width / 2
                        antialiasing: true
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.16)
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Math.round(parent.height * 0.14)
                    text: "♫"
                    color: Qt.rgba(1, 1, 1, 0.50)
                    font {
                        pixelSize: Math.max(16, Math.round(discRotor.width * 0.14))
                        weight: Font.DemiBold
                    }
                }
            }

            Image {
                id: artImage
                anchors.fill: parent
                source: root.artworkUrl
                fillMode: Image.PreserveAspectCrop
                smooth: true
                asynchronous: true
                visible: root.artworkUrl.length > 0 && status === Image.Ready
                    && GraphicsInfo.api !== GraphicsInfo.Software
                layer.enabled: visible && width > 0 && height > 0
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: discCircleMask
                }
            }

            // Crisp outer CD rim highlight.
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                antialiasing: true
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.28)
            }
        }

        // Non-rotating concentric CD spindle hub centered on the disc.
        Canvas {
            id: spindleHub
            x: discStage.centerX - width / 2
            y: discStage.centerY - height / 2
            width: Math.round(discStage.discSize * 0.15) * 2
            height: width
            readonly property color centerHoleColor: root.hubCenterColor
            onWidthChanged: requestPaint()
            onCenterHoleColorChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                if (width <= 0 || height <= 0) return
                const cx = width / 2
                const cy = height / 2
                const maxR = width / 2

                // Outer dark translucent shadow collar.
                ctx.fillStyle = "rgba(0, 0, 0, 0.28)"
                ctx.beginPath()
                ctx.arc(cx, cy, maxR, 0, Math.PI * 2)
                ctx.fill()

                // Crisp white inner rim.
                ctx.strokeStyle = "rgba(255, 255, 255, 0.72)"
                ctx.lineWidth = 1.2
                ctx.beginPath()
                ctx.arc(cx, cy, maxR * 0.90, 0, Math.PI * 2)
                ctx.stroke()

                // Frosted silver ring.
                ctx.fillStyle = "rgba(236, 237, 242, 0.84)"
                ctx.beginPath()
                ctx.arc(cx, cy, maxR * 0.86, 0, Math.PI * 2)
                ctx.fill()

                // Inner clamping ring.
                ctx.fillStyle = "rgba(150, 152, 160, 0.90)"
                ctx.beginPath()
                ctx.arc(cx, cy, maxR * 0.60, 0, Math.PI * 2)
                ctx.fill()

                // Center spindle hole matching card surface tone.
                ctx.fillStyle = centerHoleColor.toString()
                ctx.beginPath()
                ctx.arc(cx, cy, maxR * 0.38, 0, Math.PI * 2)
                ctx.fill()

                ctx.strokeStyle = "rgba(0, 0, 0, 0.14)"
                ctx.lineWidth = 1
                ctx.beginPath()
                ctx.arc(cx, cy, maxR * 0.38, 0, Math.PI * 2)
                ctx.stroke()
            }
        }

        // Clicking the CD toggles play/pause (or raises player when idle).
        MouseArea {
            x: discStage.centerX - width / 2
            y: 0
            width: discStage.discSize
            height: discStage.centerY + discStage.discSize / 2
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (root.ready && Boolean(root.mediaData?.canTogglePlayPause))
                    root.triggerAction("media.toggle-play-pause", {})
                else
                    root.triggerAction("media.raise-player", {})
            }
        }
    }

    // Subtle hover-only playback controls pill so resting look stays clean.
    Rectangle {
        id: hoverControls
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(root.height * 0.36)
        width: controlsRow.implicitWidth + 16
        height: Math.max(28, Math.round(root.unit * 0.15))
        radius: height / 2
        color: root.controlBgColor
        opacity: (cardHover.hovered && !root.isPreview) ? 1.0 : 0.0
        visible: opacity > 0.01
        z: 3

        Behavior on opacity {
            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
        }

        Row {
            id: controlsRow
            anchors.centerIn: parent
            spacing: Math.max(4, Math.round(root.unit * 0.02))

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
                    enabled: root.ready && Boolean(index === 0 ? root.mediaData?.canPrevious
                        : index === 2 ? root.mediaData?.canNext : root.mediaData?.canTogglePlayPause)
                    busy: primary && Boolean(root.mediaData?.loading)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(22, Math.round(hoverControls.height - 6))
                    height: width
                    discInset: 0
                    iconSize: Math.max(10, Math.round(height * 0.60))
                    ink: root.controlInkColor
                    fill: "transparent"
                    onClicked: root.triggerAction(mediaAction, {})
                }
            }
        }
    }

    // Lower half: 5-bar waveform, monospace artist & title, mini progress, timestamp.
    Item {
        id: infoSection
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            leftMargin: Math.max(12, Math.round(root.width * 0.08))
            rightMargin: Math.max(12, Math.round(root.width * 0.08))
            topMargin: Math.round(root.height * 0.54)
            bottomMargin: Math.max(8, Math.round(root.height * 0.05))
        }

        Column {
            anchors.centerIn: parent
            width: parent.width
            spacing: Math.max(3, Math.round(root.unit * 0.022))
                - Math.max(0, root.captionSize(9, 0.052) - Math.max(9, Math.round(root.unit * 0.052)))

            // 5-bar animated audio waveform icon.
            Row {
                id: waveformRow
                anchors.horizontalCenter: parent.horizontalCenter
                height: Math.max(11, Math.round(root.unit * 0.062))
                spacing: Math.max(2, Math.round(root.unit * 0.014))

                Repeater {
                    model: [
                        { rest: 0.50, peak: 0.86, trough: 0.28, dur: 460 },
                        { rest: 0.36, peak: 0.72, trough: 0.22, dur: 380 },
                        { rest: 0.24, peak: 0.62, trough: 0.20, dur: 420 },
                        { rest: 1.00, peak: 1.00, trough: 0.42, dur: 340 },
                        { rest: 0.38, peak: 0.78, trough: 0.24, dur: 490 }
                    ]
                    delegate: Item {
                        required property var modelData
                        width: Math.max(2, Math.round(root.unit * 0.013))
                        height: waveformRow.height

                        Rectangle {
                            id: waveBar
                            anchors.centerIn: parent
                            width: parent.width
                            radius: width / 2
                            color: root.subtleInk
                            height: Math.max(2, Math.round(waveformRow.height * modelData.rest))

                            SequentialAnimation on height {
                                running: root.shouldAnimate
                                loops: Animation.Infinite
                                onRunningChanged: {
                                    if (!running)
                                        waveBar.height = Math.max(2, Math.round(waveformRow.height * modelData.rest))
                                }
                                NumberAnimation {
                                    to: Math.max(2, Math.round(waveformRow.height * modelData.peak))
                                    duration: modelData.dur
                                    easing.type: Easing.InOutSine
                                }
                                NumberAnimation {
                                    to: Math.max(2, Math.round(waveformRow.height * modelData.trough))
                                    duration: modelData.dur
                                    easing.type: Easing.InOutSine
                                }
                            }
                        }
                    }
                }
            }

            // Artist name.
            Text {
                width: parent.width
                visible: root.displayArtist.length > 0
                horizontalAlignment: Text.AlignHCenter
                text: root.displayArtist
                color: root.subtleInk
                font.pixelSize: root.captionSize(9, 0.050)
                // The hint has to be read in full; a long artist is shortened.
                fontSizeMode: root.ready ? Text.FixedSize : Text.HorizontalFit
                minimumPixelSize: 8
                elide: Text.ElideRight
                style: root.textStyle
                styleColor: root.textStyleColor
                textFormat: Text.PlainText
            }

            // Track title.
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.displayTitle
                color: root.primaryInk
                font {
                    pixelSize: root.captionSize(10, 0.056)
                    weight: Font.DemiBold
                }
                elide: Text.ElideRight
                style: root.textStyle
                styleColor: root.textStyleColor
                textFormat: Text.PlainText
            }

            // Compact centered progress pill (supports click-to-seek).
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.ready && root.lengthSeconds > 0
                width: Math.max(32, Math.round(root.unit * 0.17))
                height: Math.max(10, Math.round(root.unit * 0.048))

                Rectangle {
                    id: miniTrack
                    anchors.centerIn: parent
                    width: parent.width
                    height: Math.max(2.5, Math.round(root.unit * 0.011))
                    radius: height / 2
                    color: root.progressTrackColor

                    Rectangle {
                        width: Math.max(height, Math.round(parent.width * root.progress))
                        height: parent.height
                        radius: parent.radius
                        color: root.progressActiveColor
                        visible: root.progress > 0
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    enabled: root.ready && Boolean(root.mediaData?.canSeek) && root.lengthSeconds > 0
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: mouse => {
                        const ratio = Math.max(0, Math.min(1, mouse.x / Math.max(1, width)))
                        root.triggerAction("media.seek", {
                            positionSeconds: Math.round(ratio * root.lengthSeconds)
                        })
                    }
                }
            }

            // Elapsed / total duration readout.
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.ready && root.lengthSeconds > 0
                spacing: 0

                Text {
                    text: root.formatSeconds(root.positionSeconds)
                    color: root.primaryInk
                    font {
                        pixelSize: root.captionSize(9, 0.052)
                        weight: Font.Medium
                    }
                    style: root.textStyle
                    styleColor: root.textStyleColor
                }
                Text {
                    text: " / " + root.formatSeconds(root.lengthSeconds)
                    color: root.subtleInk
                    font.pixelSize: root.captionSize(9, 0.052)
                    style: root.textStyle
                    styleColor: root.textStyleColor
                }
            }
        }
    }

    // Inline action error toast.
    Rectangle {
        visible: root._feedbackText.length > 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 8 }
        width: Math.min(parent.width - 16, feedbackLabel.implicitWidth + 16)
        height: 22 + Math.max(0, feedbackLabel.implicitHeight - 16)
        radius: height / 2
        color: Qt.rgba(0.15, 0.12, 0.18, 0.85)
        z: 4
        Text {
            id: feedbackLabel
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 16)
            elide: Text.ElideRight
            text: root._feedbackText
            color: "white"
            font { pixelSize: Math.round(10 * (root.appearance?.textScale ?? 1)); weight: Font.DemiBold }
        }
    }
}
