import QtQuick

// Source pixels from the full-width taskbar strips, with no baked-in clock.
Rectangle {
    id: plate
    required property string finish
    required property bool vertical
    required property bool stretched
    readonly property bool xp: finish === "xp"
    readonly property bool aqua: finish === "aqua"
    radius: stretched || !aqua ? 0 : 12
    color: xp ? "#2157d6" : aqua ? "#fafafa" : "#c0c0c0"

    Image {
        anchors.centerIn: parent
        width: plate.vertical ? plate.height : plate.width
        height: plate.vertical ? plate.width : plate.height
        rotation: plate.vertical ? 90 : 0
        visible: plate.xp || plate.finish === "classic"
        source: visible ? (plate.xp ? "xp.png" : "classic.png") : ""
        sourceClipRect: plate.xp ? Qt.rect(230, 0, 80, 30) : Qt.rect(200, 0, 80, 28)
        smooth: false
    }

    // Rounded corners are drawn in the canvas, not clipped to a square.
    Canvas {
        anchors.fill: parent
        visible: plate.aqua
        onVisibleChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        property real corner: plate.radius
        onCornerChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.beginPath()
            ctx.roundedRect(0, 0, width, height, corner, corner)
            ctx.clip()
            ctx.fillStyle = "#dce2ea"
            for (let i = 0; i < height; i += 4)
                ctx.fillRect(0, i, width, 1)
            const shine = ctx.createLinearGradient(0, 0, 0, height)
            shine.addColorStop(0, "#ffffff")
            shine.addColorStop(0.46, "rgba(255,255,255,0.25)")
            shine.addColorStop(0.5, "rgba(156,172,192,0.14)")
            shine.addColorStop(0.94, "rgba(255,255,255,0.08)")
            shine.addColorStop(1, "#acb5c0")
            ctx.fillStyle = shine
            ctx.fillRect(0, 0, width, height)
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: plate.aqua
        color: "transparent"
        radius: plate.radius
        border.color: "#96a0ae"
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, plate.radius - 1)
        visible: plate.aqua
        color: "transparent"
        border.color: "#b0ffffff"
    }
}
