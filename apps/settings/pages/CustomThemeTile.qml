import QtQuick
import QtQuick.Effects

// One installed KDE theme in the custom-theme grid. Shows the package preview
// when the theme ships one; otherwise a placeholder-dot marks "no preview".
// A theme that is currently applied carries the accent border and a checkmark.
Rectangle {
    id: tile

    property string previewPath: ""
    property string title: ""
    // Kind label ("Global theme" / "Icon theme"); never the raw kind id.
    property string detail: ""
    property color accent: "#70b4ff"
    property color textColor: "white"
    property color secondaryColor: "#aaaaaa"
    property color surroundingColor: "#202020"
    property bool selected: false

    signal activated()

    // The tile background is a card color that may be light or dark. A fixed
    // translucent border (e.g. white) disappears on a light tile, so derive
    // the outline from the background's luminance: a light tile gets a dark
    // border and a dark tile a light one, keeping the hover state visible in
    // every color scheme.
    readonly property color baseBorder: {
        const bg = surroundingColor;
        const luminance = 0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b;
        return luminance > 0.5
            ? Qt.rgba(0.0, 0.0, 0.0, 0.16)
            : Qt.rgba(1.0, 1.0, 1.0, 0.22);
    }
    readonly property color hoverBorder: {
        const bg = surroundingColor;
        const luminance = 0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b;
        return luminance > 0.5
            ? Qt.rgba(0.0, 0.0, 0.0, 0.40)
            : Qt.rgba(1.0, 1.0, 1.0, 0.55);
    }

    radius: 12
    color: surroundingColor
    border.width: selected ? 2 : 1
    border.color: selected ? accent
        : (tileMouse.containsMouse ? hoverBorder : baseBorder)

    // Preview layer is rendered offscreen and fed to the rounded mask below,
    // so the PNG is clipped to the tile radius without a second surface.
    Loader {
        id: previewScene
        x: 5; y: 5
        width: parent.width - 10
        height: parent.height - 46
        sourceComponent: tile.previewPath.length > 0 ? packPreview : placeholder
        visible: false
    }
    Component {
        id: packPreview
        Image {
            source: tile.previewPath
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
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
                color: Qt.rgba(tile.secondaryColor.r, tile.secondaryColor.g,
                               tile.secondaryColor.b, 0.28)
                Rectangle {
                    anchors.centerIn: parent
                    width: 18; height: 18
                    radius: width / 2
                    color: Qt.rgba(tile.secondaryColor.r, tile.secondaryColor.g,
                                   tile.secondaryColor.b, 0.45)
                }
            }
        }
    }
    Rectangle {
        id: previewMask
        x: 5; y: 5
        width: tile.width - 10
        height: tile.height - 46
        radius: 9
        layer.enabled: true
        visible: false
    }
    MultiEffect {
        x: 5; y: 5
        width: tile.width - 10
        height: tile.height - 46
        source: previewScene
        maskEnabled: true
        maskSource: previewMask
    }

    Text {
        x: 10
        y: parent.height - 38
        width: parent.width - 24
        elide: Text.ElideRight
        text: tile.title
        color: tile.textColor
        font.pixelSize: 11
        font.weight: Font.DemiBold
    }
    Text {
        x: 10
        y: parent.height - 22
        width: parent.width - 24
        elide: Text.ElideRight
        text: tile.detail
        color: tile.secondaryColor
        font.pixelSize: 9
    }

    // Applied badge.
    Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 7
        visible: tile.selected
        width: 20; height: 20
        radius: width / 2
        color: tile.accent
        Text {
            anchors.centerIn: parent
            text: "\u2713"
            color: "#ffffff"
            font.pixelSize: 12
            font.weight: Font.Bold
        }
    }

    MouseArea {
        id: tileMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tile.activated()
    }
}
