import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import qs.desktop.modules.dock
import "../../../shared/qml/i18n"

AnimatedPopupWindow {
    id: panel

    property Item anchorItem: null
    readonly property var targetScreen: anchorItem
        ? (anchorItem.QsWindow.window?.screen ?? ScreenLifecycle.activeScreen)
        : ScreenLifecycle.activeScreen

    implicitWidth: 300
    implicitHeight: Math.min(540, Math.max(220, (targetScreen?.height ?? 900) - 80))
    readonly property real surfaceHeight: Math.min(bodyCol.implicitHeight + 28, height)

    mask: interactive ? panelInputRegion : panelEmptyRegion
    Region { id: panelInputRegion; item: panelSurface }
    Region { id: panelEmptyRegion }
    color: "transparent"
    grabFocus: interactive
    motionOrigin: Item.Top

    PopupAnchorBinding { popupAnchor: panel.anchor; sourceItem: panel.anchorItem }
    anchor {
        edges: Edges.Bottom
        gravity: Edges.Bottom
        adjustment: PopupAdjustment.Slide
        margins.bottom: -8
    }

    BackgroundEffect.blurRegion: panel.visible && panel.revealProgress > 0
        && AppearanceTokens.surface.usesBackdrop ? surface.blurRegion : null

    function toggle(item) {
        if (requestedOpen) { close(); return }
        anchorItem = item
        show()
    }
    function close() { hide() }

    onAnchorItemChanged: if (!anchorItem && requestedOpen) close()
    onClosed: if (requestedOpen) close()
    Connections {
        target: ScreenLifecycle
        function onOutputAvailableChanged() { if (!ScreenLifecycle.outputAvailable) panel.close() }
    }
    Connections {
        target: WindowService
        function onActiveWindowIdChanged() { if (panel.requestedOpen) panel.close() }
    }

    function raiseActivePlayerWindow() {
        const res = WidgetHostService.invokeAction("media.raise-player", {})
        if (res && res.ok)
            panel.close()
    }

    function sourceLabel(src) {
        if (src === "splayer") return "SPlayer"
        if (src === "yesplaymusic") return "YesPlayMusic"
        if (src === "amll-ttml") return "AMLL TTML"
        if (src === "netease") return "NetEase"
        if (src === "lrclib") return "LRCLIB"
        if (src === "lxmusic") return "LX Music"
        if (src === "local") return I18n.tr("Local LRC")
        if (src === "mpris-live" || src === "mpris-lrc") return "MPRIS"
        return I18n.tr("No lyrics")
    }

    Item {
        id: panelSurface
        width: panel.width
        height: panel.surfaceHeight
        y: 0
        opacity: panel.revealOpacity
        scale: panel.revealScale
        transformOrigin: Item.Top

        LiquidGlassPanel {
            id: surface
            anchors.fill: parent
            radius: AppearanceTokens.shape.large
            cornerExponent: AppearanceTokens.shape.cornerExponent
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            materialOpacity: panel.revealOpacity
        }

        ColumnLayout {
            id: bodyCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 14
            }
            spacing: 12

            // ── Track header ──
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    id: artBox
                    Layout.preferredWidth: 42
                    Layout.preferredHeight: 42
                    radius: 10
                    color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06)
                    scale: artClickArea.pressed ? 0.94 : (artClickArea.containsMouse ? 1.05 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                    BundledIcon {
                        anchors.centerIn: parent
                        name: "media.fallback"
                        color: ThemeService.foregroundColor
                        opacity: 0.72
                        size: 20
                    }
                    Image {
                        anchors.fill: parent
                        source: MediaService.activePlayer?.trackArtUrl ?? ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: artMask
                        }
                    }
                    Rectangle {
                        id: artMask
                        anchors.fill: parent
                        radius: artBox.radius
                        visible: false
                        layer.enabled: true
                    }
                    MouseArea {
                        id: artClickArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: MediaService.hasPlayer
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: panel.raiseActivePlayerWindow()
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        text: MediaService.activePlayer?.trackTitle || I18n.tr("Not playing")
                        elide: Text.ElideRight
                        color: ThemeService.foregroundColor
                        font { pixelSize: 13; weight: Font.DemiBold; family: AppearanceTokens.typography.textFamily }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            Layout.fillWidth: true
                            text: MediaService.activePlayer?.trackArtist || I18n.tr("No active player")
                            elide: Text.ElideRight
                            color: ThemeService.foregroundColor
                            opacity: 0.68
                            font { pixelSize: 11; family: AppearanceTokens.typography.textFamily }
                        }
                        Rectangle {
                            radius: 5
                            color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.07)
                            Layout.preferredWidth: srcLabel.implicitWidth + 10
                            Layout.preferredHeight: 18
                            Text {
                                id: srcLabel
                                anchors.centerIn: parent
                                text: panel.sourceLabel(MediaService.resolvedLyricsSource)
                                color: ThemeService.foregroundColor
                                opacity: 0.80
                                font { pixelSize: 10; weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
                            }
                        }
                    }
                }
            }

            // ── Transport controls ──
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 14

                MediaControlButton {
                    glassInk: ThemeService.foregroundColor
                    width: 30; height: 30
                    iconName: "media.previous"
                    text: I18n.tr("Previous")
                    enabled: MediaService.activePlayer?.canGoPrevious ?? false
                    onClicked: MediaService.previous()
                }
                MediaControlButton {
                    glassInk: ThemeService.foregroundColor
                    width: 36; height: 36
                    primary: true
                    iconName: MediaService.activePlayer?.isPlaying ? "media.pause" : "media.play"
                    text: MediaService.activePlayer?.isPlaying ? I18n.tr("Pause") : I18n.tr("Play")
                    enabled: MediaService.activePlayer?.canTogglePlaying ?? false
                    onClicked: MediaService.togglePlayPause()
                }
                MediaControlButton {
                    glassInk: ThemeService.foregroundColor
                    width: 30; height: 30
                    iconName: "media.next"
                    text: I18n.tr("Next")
                    enabled: MediaService.activePlayer?.canGoNext ?? false
                    onClicked: MediaService.next()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: ThemeService.foregroundColor
                opacity: 0.12
            }

            // ── Player switcher (lyrics-on-panel style) ──
            Text {
                text: I18n.tr("Audio source")
                color: ThemeService.foregroundColor
                opacity: 0.62
                font { pixelSize: 11; weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3

                // Auto selection entry
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    radius: 8
                    color: autoMouse.containsMouse
                        ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06))
                        : "transparent"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8; anchors.rightMargin: 8
                        spacing: 8
                        Rectangle {
                            width: 7; height: 7; radius: 4
                            color: MediaService.preferredPlayerBusName === ""
                                ? "#34c759" : Qt.rgba(0.5, 0.5, 0.5, 0.45)
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.tr("Automatic (active player)")
                            color: ThemeService.foregroundColor
                            font { pixelSize: 12; family: AppearanceTokens.typography.textFamily }
                        }
                    }
                    MouseArea {
                        id: autoMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MediaService.selectPlayer("")
                    }
                }

                Repeater {
                    model: MediaService.availablePlayers
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool isSelected:
                            MediaService.preferredPlayerBusName === modelData.dbusName
                            || (MediaService.preferredPlayerBusName === ""
                                && MediaService.activePlayer?.dbusName === modelData.dbusName)

                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        radius: 8
                        color: playerMouse.containsMouse
                            ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06))
                            : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8; anchors.rightMargin: 8
                            spacing: 8

                            Rectangle {
                                width: 7; height: 7; radius: 4
                                color: isSelected ? "#34c759"
                                    : (modelData.isPlaying ? "#ff9f0a" : Qt.rgba(0.5, 0.5, 0.5, 0.45))
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.identity + (modelData.trackTitle ? (" · " + modelData.trackTitle) : "")
                                elide: Text.ElideRight
                                color: ThemeService.foregroundColor
                                font {
                                    pixelSize: 12
                                    weight: isSelected ? Font.DemiBold : Font.Normal
                                    family: AppearanceTokens.typography.textFamily
                                }
                            }
                        }

                        MouseArea {
                            id: playerMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: MediaService.selectPlayer(modelData.dbusName)
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: ThemeService.foregroundColor
                opacity: 0.12
            }

            // ── Lyric offset & controls mode quick actions ──
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: I18n.tr("Lyric offset")
                    color: ThemeService.foregroundColor
                    opacity: 0.68
                    font { pixelSize: 11; family: AppearanceTokens.typography.textFamily }
                }
                Item { Layout.fillWidth: true }
                OffsetChip {
                    label: "-0.2s"
                    onClicked: MediaService.adjustLyricOffset(-200)
                }
                OffsetChip {
                    label: (MediaService.lyricOffsetMs >= 0 ? "+" : "")
                        + (MediaService.lyricOffsetMs / 1000).toFixed(1) + "s"
                    onClicked: MediaService.resetLyricOffset()
                }
                OffsetChip {
                    label: "+0.2s"
                    onClicked: MediaService.adjustLyricOffset(200)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Text {
                    text: I18n.tr("Bar controls")
                    color: ThemeService.foregroundColor
                    opacity: 0.68
                    font { pixelSize: 11; family: AppearanceTokens.typography.textFamily }
                }
                Item { Layout.fillWidth: true }
                OffsetChip {
                    label: AppearanceConfigService.barLyricsControlsMode === "always"
                        ? I18n.tr("Always visible") : I18n.tr("Reveal on hover")
                    onClicked: AppearanceConfigService.updateBarLyricsControlsMode(
                        AppearanceConfigService.barLyricsControlsMode === "always" ? "hover" : "always"
                    )
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Text {
                    text: I18n.tr("Desktop lyrics")
                    color: ThemeService.foregroundColor
                    opacity: 0.68
                    font { pixelSize: 11; family: AppearanceTokens.typography.textFamily }
                }
                Item { Layout.fillWidth: true }
                OffsetChip {
                    label: DeskCenterConfigService.desktopLyricsEnabled
                        ? I18n.tr("On") : I18n.tr("Off")
                    onClicked: DeskCenterConfigService.updateDesktopLyricsEnabled(
                        !DeskCenterConfigService.desktopLyricsEnabled
                    )
                }
            }
        }
    }

    component OffsetChip: Rectangle {
        property string label: ""
        signal clicked()
        Layout.preferredHeight: 24
        Layout.preferredWidth: chipText.implicitWidth + 14
        radius: 6
        color: chipMouse.containsMouse
            ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(0, 0, 0, 0.12))
            : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(0, 0, 0, 0.05))
        Text {
            id: chipText
            anchors.centerIn: parent
            text: parent.label
            color: ThemeService.foregroundColor
            font { pixelSize: 11; weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
        }
        MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }
}
