import QtQuick
import QtQuick.Controls
import qs.desktop.modules.common

// Horizontal sampled strip behind the Bar's content.
//
// Canvas instead of a QML Gradient: `Gradient.stops` is a value-type list, so a
// 320-colour bar would rebuild that many objects on every palette change. The
// canvas repaints only when the palette changes (the platform daemon already
// deduplicates unchanged snapshots), and its stop count is capped so a photo
// edge cannot turn one repaint into a long list walk.
Item {
    id: root

    property var colors: []
    property real radius: 0
    // Buckets above this are averaged together for the strip only; the
    // decoration keeps the full-resolution palette.
    property int maxStops: 96

    readonly property bool active: colors !== null && colors.length > 0

    function _stops() {
        const list = root.colors
        if (!list || list.length === 0)
            return []
        if (list.length <= root.maxStops)
            return list.map(function(color) { return color })
        // Average neighbouring samples so a busy edge stays readable as a
        // gradient instead of collapsing into single-pixel noise.
        const bucket = Math.ceil(list.length / root.maxStops)
        const out = []
        for (let i = 0; i < list.length; i += bucket) {
            const end = Math.min(list.length, i + bucket)
            let r = 0, g = 0, b = 0
            for (let j = i; j < end; ++j) {
                const value = String(list[j])
                r += parseInt(value.substr(1, 2), 16)
                g += parseInt(value.substr(3, 2), 16)
                b += parseInt(value.substr(5, 2), 16)
            }
            const count = end - i
            const hex = function(part) {
                return ("0" + Math.round(part / count).toString(16)).slice(-2)
            }
            out.push("#" + hex(r) + hex(g) + hex(b))
        }
        return out
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        visible: root.active
        renderTarget: Canvas.FramebufferObject

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (!root.active || width <= 0 || height <= 0)
                return
            const colors = root._stops()
            const gradient = ctx.createLinearGradient(0, 0, width, 0)
            for (let i = 0; i < colors.length; ++i)
                gradient.addColorStop(colors.length === 1 ? 0 : i / (colors.length - 1), colors[i])
            ctx.fillStyle = gradient
            const r = Math.max(0, Math.min(height / 2, root.radius))
            ctx.beginPath()
            ctx.moveTo(r, 0)
            ctx.lineTo(width - r, 0)
            ctx.quadraticCurveTo(width, 0, width, r)
            ctx.lineTo(width, height - r)
            ctx.quadraticCurveTo(width, height, width - r, height)
            ctx.lineTo(r, height)
            ctx.quadraticCurveTo(0, height, 0, height - r)
            ctx.lineTo(0, r)
            ctx.quadraticCurveTo(0, 0, r, 0)
            ctx.closePath()
            ctx.fill()
        }
    }

    Connections {
        target: root
        function onColorsChanged() { canvas.requestPaint() }
        function onRadiusChanged() { canvas.requestPaint() }
    }
    onWidthChanged: canvas.requestPaint()
    onHeightChanged: canvas.requestPaint()
}
