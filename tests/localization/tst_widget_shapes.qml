import QtQuick
import QtTest
import "../../shell/desktop/modules/common/MaterialShapeGeometry.mjs" as Shapes

// Small Material widgets are cut to a shape. Their text has to stay inside it
// and may not run into the line above, in every language and text size.
Item {
    id: harness
    width: 400
    height: 400

    TestCase {
        name: "WidgetShapes"
        when: windowShown

        readonly property int side: 149
        readonly property var data: ({
            activity: { todayUptimeSeconds: 40200, days: [], todayApps: [] },
            calendar: { today: "2026-11-26", ready: true,
                todayEvents: [{ title: "Quarterly planning with the whole team" }] },
            system: { cpuUsage: 1, memoryUsedBytes: 16e9, memoryTotalBytes: 16e9, diskUsedBytes: 5e11,
                diskTotalBytes: 5e11, cpuFrequencyMhz: 4200, temperatureMilliC: 61000 },
            weather: { status: "ready", available: true, locationName: "São José dos Campos",
                temperatureText: "-22°", conditionSymbol: "☀", conditionText: "Thunderstorm" }
        })

        function texts(item, found) {
            for (const child of item.children) {
                if (!child.visible || child.opacity === 0)
                    continue
                if (child.contentWidth !== undefined && String(child.text ?? "").trim().length > 0)
                    found.push(child)
                texts(child, found)
            }
            return found
        }
        // From the capitals' top to the baseline of the first and last line.
        function ink(item, text) {
            const width = Math.min(text.contentWidth, text.width)
            const left = text.horizontalAlignment === Text.AlignHCenter ? (text.width - width) / 2
                : text.horizontalAlignment === Text.AlignRight ? text.width - width : 0
            const base = text.baselineOffset
            const top = item.mapFromItem(text, left, base - text.fontInfo.pixelSize * 0.72)
            const bottom = item.mapFromItem(text, left + width,
                base + text.contentHeight * (1 - 1 / Math.max(1, text.lineCount)))
            return { left: top.x, top: top.y, right: bottom.x, bottom: bottom.y }
        }
        function inside(points, x, y) {
            let odd = false
            for (let i = 0; i + 1 < points.length; ++i) {
                const a = points[i], b = points[i + 1]
                if ((a.y <= y) !== (b.y <= y) && x < a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x))
                    odd = !odd
            }
            return odd
        }
        function outline(shape) {
            if (Shapes.isPolygonShape(shape))
                return Shapes.outlinePoints(shape, 0, 0, side, side)
            const points = []
            for (let i = 0; shape === "circle" && i <= 240; ++i)
                points.push({ x: side / 2 + (side / 2 - 1) * Math.cos(i / 120 * Math.PI),
                    y: side / 2 + (side / 2 - 1) * Math.sin(i / 120 * Math.PI) })
            return points
        }

        function test_text_data() {
            const rows = []
            for (const name of ["activity/Widget", "activity/ArchWidget", "activity/CookieWidget",
                    "calendar/Widget", "calendar/ArchWidget", "calendar/CircleWidget",
                    "system/Widget", "system/CircleWidget", "system/CookieWidget",
                    "weather/Widget", "weather/FlowerWidget", "weather/SlantedWidget"])
                for (const textScale of [0.9, 1, 1.1, 1.25, 1.5])
                    rows.push({ tag: name + " " + textScale, name, textScale })
            return rows
        }
        function test_text(row) {
            const [kind, file] = row.name.split("/")
            const url = Qt.resolvedUrl("../../widgets/org.nextkde.widget." + kind + "/material/" + file + ".qml")
            const component = Qt.createComponent(url)
            compare(component.status, Component.Ready, component.errorString())
            const faults = []
            for (const locale of ["en", "pt-BR", "zh-CN"]) {
                const item = createTemporaryObject(component, harness, { widgetSize: [1, 1], width: side, height: side,
                    snapshot: data[kind], appearance: { locale, textScale: row.textScale } })
                verify(item !== null)
                verify(waitForItemPolished(item)) // columns place their items then
                wait(20)
                const shape = outline(item.surfaceShape)
                const boxes = texts(item, []).map(text => Object.assign(ink(item, text), { text: text.text }))
                verify(boxes.length >= 2, "texts found: " + boxes.length)
                for (const box of boxes) {
                    if (shape.length > 0 && [[box.left, box.top], [box.right, box.top], [box.left, box.bottom],
                            [box.right, box.bottom]].some(corner => !inside(shape, corner[0], corner[1])))
                        faults.push(locale + ": '" + box.text + "' leaves the " + item.surfaceShape)
                    for (const other of boxes) {
                        if (other !== box && other.top <= box.top && other.bottom > box.top
                                && other.left < box.right && other.right > box.left
                                && (other.top < box.top || other.text < box.text))
                            faults.push(locale + ": '" + box.text + "' runs into '" + other.text + "'")
                    }
                }
                item.destroy()
            }
            compare(faults.join("\n"), "")
        }
    }
}
