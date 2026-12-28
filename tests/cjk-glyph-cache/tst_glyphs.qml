import QtQuick
import QtTest

Rectangle {
    id: scene
    width: 360
    height: 112
    color: "white"

    Item {
        id: panel
        anchors.fill: parent

        ShellText {
            id: label
            x: 16
            y: 20
            font.family: "Noto Sans CJK SC"
            font.pixelSize: 13
            color: "black"
            style: Text.Raised
            styleColor: "#55000000"
        }

        TextInput {
            id: editor
            x: 16
            y: 60
            font: label.font
            color: "black"
            renderType: panel.scale === 1 ? TextInput.NativeRendering : TextInput.QtRendering
        }
    }

    TestCase {
        name: "CjkGlyphCache"
        when: windowShown

        function test_changingCandidatesDuringMotion() {
            verify(Qt.fontFamilies().indexOf(label.font.family) >= 0, "Install Noto Sans CJK SC")
            const blank = grabImage(scene)
            label.text = "中英输入法　日本語　한글"
            editor.text = "中文输入"
            verify(waitForRendering(label))
            const settled = grabImage(scene)
            verify(!settled.equals(blank), "Text must be visible")

            // Cycle 320 distinct ideographs, including scale changes used
            // by panel reveals, instead of repeatedly drawing one cached word.
            for (let frame = 0; frame < 16; ++frame) {
                let candidates = ""
                for (let i = 0; i < 20; ++i)
                    candidates += String.fromCharCode(0x4e00 + frame * 20 + i)
                panel.scale = frame % 2 ? 0.96 : 1
                panel.rotation = frame % 4 === 3 ? 2 : 0
                label.text = candidates
                editor.text = candidates
                compare(label.renderType, frame % 2 ? Text.QtRendering : Text.NativeRendering)
                verify(waitForRendering(label))
                verify(!grabImage(scene).equals(blank), "Missing candidate frame " + frame)
            }

            panel.scale = 1
            panel.rotation = 0
            label.text = "中英输入法　日本語　한글"
            editor.text = "中文输入"
            compare(label.renderType, Text.NativeRendering)
            verify(waitForRendering(label))
            verify(grabImage(scene).equals(settled), "Text must settle back to the original pixels")
            console.log("CJK_FRAME_SEQUENCE_COMPLETE")
        }
    }
}
