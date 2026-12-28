import QtQuick
import QtTest

Item {
    id: scene
    readonly property string title: "<b>Lake</b> &amp; Hill"

    ShellText { id: shell; text: scene.title }
    GlassText { id: glass; text: scene.title }

    TestCase {
        name: "OutsideText"

        function test_literalTitle() {
            for (const label of [shell, glass]) {
                compare(label.textFormat, Text.PlainText)
                compare(label.text, scene.title)
            }
        }
    }
}
