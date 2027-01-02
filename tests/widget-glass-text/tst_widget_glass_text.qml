import QtQuick
import QtTest

TestCase {
    name: "WidgetGlassText"
    when: windowShown

    function appearance(dark, transparent = true) {
        return { style: "macos", transparent, isDark: dark,
            foreground: dark ? Qt.rgba(1, 1, 1, 0.78) : Qt.rgba(0.1, 0.1, 0.1, 1) }
    }

    function loadCard(path) {
        const component = Qt.createComponent("../../" + path + ".qml")
        compare(component.status, Component.Ready, component.errorString())
        const card = createTemporaryObject(component, this, {
            width: 316, height: 152, widgetSize: [2, 1], appearance: appearance(true)
        })
        verify(card !== null)
        return card
    }

    function outlinedLabels(item) {
        const labels = []
        for (const child of item.children) {
            if (child instanceof Text && child.style === Text.Outline)
                labels.push(child)
            labels.push(...outlinedLabels(child))
        }
        return labels
    }

    function test_transparentText_data() {
        const cards = ["activity/macos/Widget", "calendar/macos/Widget",
            "clock/macos/AnalogWidget", "clock/macos/DigitalWidget",
            "music/macos/Widget", "music/macos/CdWidget", "system/macos/Widget",
            "todo/macos/Widget", "weather/macos/Widget"]
        return cards.map(tag => ({ tag, path: "widgets/org.nextkde.widget." + tag })).concat([
            { tag: "example-clock", path: "examples/widgets/org.nextkde.example.clock/Widget" },
            { tag: "example-music", path: "examples/widgets/org.nextkde.example.music/Widget" }
        ])
    }

    function test_transparentText(data) {
        const card = loadCard(data.path)
        const labels = outlinedLabels(card)
        verify(labels.length > 0)
        const weights = labels.map(label => label.font.weight)
        card.appearance = appearance(false)
        compare(outlinedLabels(card).length, 0)
        compare(labels.map(label => label.font.weight), weights)
        card.appearance = appearance(true, false)
        compare(outlinedLabels(card).length, 0)
    }

    function test_dockText_data() {
        return ["clock", "music", "system", "weather"].map(tag => ({ tag }))
    }

    function test_dockText(data) {
        const card = loadCard("widgets/org.nextkde.dock." + data.tag + "/Widget")
        compare(card.ink, card.appearance.foreground)
        if (data.tag === "clock")
            verify(outlinedLabels(card).length > 0)
        card.appearance = appearance(false)
        compare(card.ink, card.appearance.foreground)
        compare(outlinedLabels(card).length, 0)
        card.appearance = appearance(false, false)
        compare(card.ink, Qt.rgba(1, 1, 1, 1))
        card.appearance = { style: "material", palette: { onSurface: "#222222" } }
        compare(card.ink, "#222222")
        compare(outlinedLabels(card).length, 0)
    }
}
