import QtQuick
import QtQuick.Effects
import Kos.Icons as Symbols
import "../../../shared/qml/i18n"

// One installed KDE theme tile, laid out the way macOS shows pickers: a
// neutral preview plate carries the content, and the name sits *below* the
// plate in primary text instead of being overlaid on it. The plate is a fixed
// dark neutral in both color schemes -- the preview content is the only
// source of colour. Selection is an accent ring plus a badge, never a
// different background.
Item {
    id: tile

    property string previewPath: ""
    // Icon and cursor themes ship no preview.png; the daemon returns a few
    // icons/pointer glyphs instead, drawn as a 2x2 grid on the plate.
    property var iconPreviews: []
    property string title: ""
    // Optional kind label; the sections already name the theme kind, so the
    // tiles normally leave this empty.
    property string detail: ""
    property color accent: "#70b4ff"
    property color textColor: "white"
    property color secondaryColor: "#aaaaaa"
    property color surroundingColor: "#202020"
    property bool selected: false
    // True only for a user-installed theme that is not currently applied;
    // system packages and the active theme are never offered for removal.
    property bool removable: false

    signal activated()
    signal removeRequested()

    readonly property bool hasPreview: tile.previewPath.length > 0
    readonly property bool hasDetail: tile.detail.length > 0
    readonly property bool hovered: tileMouse.containsMouse
    readonly property real cornerRadius: 16
    readonly property real plateHeight: 96
    // 2x2 grid: two glyphs per row, 10 px gutter, 18 px plate side insets.
    // The height limit matters as much as the width one: a 2x2 block sized
    // only from the width overflows a 96 px plate and sits flush against the
    // top and bottom edges, so the glyphs keep 12 px of air above and below.
    readonly property real iconSize: {
        const byWidth = Math.floor((tile.width - 36) / 2);
        const byHeight = Math.floor((tile.plateHeight - 2 * 12 - 10) / 2);
        return Math.max(20, Math.min(byWidth, byHeight));
    }
    // The plate follows the color scheme: dark neutral in dark mode, light
    // neutral in light mode. Pointer glyphs carry a light inner and a dark
    // outer outline (baked into the PNG), so they stay readable on either.
    readonly property bool darkScheme: {
        const bg = tile.surroundingColor;
        return 0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b <= 0.5;
    }
    readonly property color plateColor: tile.darkScheme ? "#1c1c1e" : "#f1f1f4"
    readonly property color hairline: tile.darkScheme
        ? Qt.rgba(1.0, 1.0, 1.0, 0.10) : Qt.rgba(0.0, 0.0, 0.0, 0.08)
    readonly property color hairlineHover: tile.darkScheme
        ? Qt.rgba(1.0, 1.0, 1.0, 0.26) : Qt.rgba(0.0, 0.0, 0.0, 0.18)

    implicitHeight: tile.plateHeight + 6 + titleText.implicitHeight
        + (tile.hasDetail ? 2 + detailText.implicitHeight : 0)

    Rectangle {
        id: plate
        width: parent.width
        height: tile.plateHeight
        radius: tile.cornerRadius
        color: tile.plateColor
        // A hairline plus a 1.2% lift on hover: macOS keeps idle tiles flat and
        // lets the pointer supply the feedback.
        scale: tile.hovered && !tile.selected ? 1.012 : 1.0
        Behavior on scale {
            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }

        // Preview layer is rendered offscreen and fed to the rounded mask, so
        // the content is clipped to the plate radius without a second surface.
        // The Loader resizes its root item to the plate, so every scene is a
        // full-size Item with its content centred inside.
        Loader {
            id: previewScene
            anchors.fill: parent
            sourceComponent: tile.hasPreview
                ? packPreview
                : (tile.iconPreviews.length > 0 ? previewIcons : placeholder)
            visible: false
        }
        Component {
            id: packPreview
            // The screenshot is inset inside the plate (8 px breathing room on
            // every side) and rounded like a macOS thumbnail. It needs its own
            // mask because the plate's rounded clip does not reach the inner
            // corners.
            Item {
                Image {
                    id: shot
                    anchors.fill: parent
                    anchors.margins: 10
                    source: tile.previewPath
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    smooth: true
                    visible: false
                }
                Rectangle {
                    id: shotMask
                    anchors.fill: shot
                    radius: 12
                    layer.enabled: true
                    visible: false
                }
                MultiEffect {
                    anchors.fill: shot
                    source: shot
                    maskEnabled: true
                    maskSource: shotMask
                }
            }
        }
        Component {
            id: placeholder
            // placeholder-dot: themes without a preview render a muted dot.
            Item {
                Rectangle {
                    anchors.centerIn: parent
                    width: 34; height: 34
                    radius: width / 2
                    color: tile.darkScheme
                        ? Qt.rgba(1.0, 1.0, 1.0, 0.22) : Qt.rgba(0.0, 0.0, 0.0, 0.10)
                    Rectangle {
                        anchors.centerIn: parent
                        width: 18; height: 18
                        radius: width / 2
                        color: tile.darkScheme
                            ? Qt.rgba(1.0, 1.0, 1.0, 0.38) : Qt.rgba(0.0, 0.0, 0.0, 0.18)
                    }
                }
            }
        }
        Component {
            id: previewIcons
            // 2x2 grid of the theme's own glyphs, large enough to read at a
            // glance (macOS shows an icon pack on a plain plate, not a row of
            // tiny samples).
            Item {
                Grid {
                    anchors.centerIn: parent
                    columns: 2
                    spacing: 10
                    Repeater {
                        model: tile.iconPreviews
                        delegate: Image {
                            width: tile.iconSize
                            height: tile.iconSize
                            source: String(modelData)
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            smooth: true
                        }
                    }
                }
            }
        }
        Rectangle {
            id: previewMask
            anchors.fill: parent
            radius: tile.cornerRadius
            layer.enabled: true
            visible: false
        }
        MultiEffect {
            anchors.fill: parent
            source: previewScene
            maskEnabled: true
            maskSource: previewMask
        }

        // Outline drawn above the plate content: the plate's own border would
        // sit under a full-bleed preview image.
        Rectangle {
            anchors.fill: parent
            radius: tile.cornerRadius
            color: "transparent"
            border.width: tile.selected ? 2 : 1
            border.color: tile.selected
                ? tile.accent
                : (tile.hovered ? tile.hairlineHover : tile.hairline)
            Behavior on border.color {
                ColorAnimation { duration: 150 }
            }
        }

        // Applied badge: a small filled circle at the plate's top-right. The
        // ring already says "selected"; the badge makes it unmistakable.
        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 7
            visible: tile.selected
            width: 18; height: 18
            radius: width / 2
            color: tile.accent
            Text {
                anchors.centerIn: parent
                text: "✓"
                color: "#ffffff"
                font.pixelSize: 11
                font.weight: Font.Bold
            }
        }

        // Remove action. Always visible for a removable tile rather than
        // hover-only: the settings app also runs on touch screens, where a
        // hidden-on-idle button is unreachable.
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: 7
            width: 20; height: 20
            radius: width / 2
            visible: tile.removable
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Remove theme")
            color: removeMouse.containsMouse
                ? Qt.rgba(1.0, 0.27, 0.23, 0.92)
                : Qt.rgba(0.0, 0.0, 0.0, 0.45)
            // A trash glyph rather than a cross: the badge floats over the
            // theme preview, where a "×" reads as a failed image load instead
            // of a delete action.
            Symbols.Icon {
                anchors.centerIn: parent
                name: "trash"
                size: 12
                color: "#ffffff"
            }
            MouseArea {
                id: removeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                // A click on the button must not fall through to activation.
                onClicked: tile.removeRequested()
            }
        }
    }

    Text {
        id: titleText
        anchors.top: plate.bottom
        anchors.topMargin: 6
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        text: tile.title
        color: tile.textColor
        font.pixelSize: 11
        font.weight: Font.Medium
    }
    Text {
        id: detailText
        anchors.top: titleText.bottom
        anchors.topMargin: 2
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        visible: tile.hasDetail
        elide: Text.ElideRight
        text: tile.detail
        color: tile.secondaryColor
        font.pixelSize: 9
    }

    MouseArea {
        id: tileMouse
        // Below the plate's own hit areas (the remove button): the whole tile
        // is clickable, but the × must win where they overlap.
        z: -1
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tile.activated()
    }
}
