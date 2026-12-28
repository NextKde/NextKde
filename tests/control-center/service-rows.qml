import QtQuick
import Quickshell
import "shared/qml/i18n"
import qs.desktop.modules.common
import "desktop/modules/bar/networktraffic" as Rows

// The rows of the battery and network panels at the width they have there: a
// value stays on one line when it fits beside its title, and a status word
// stays inside its pill in every language and text size.
ShellRoot {
    id: test
    readonly property var values: ["20.00 V", "12.29 W / 65 W", "615 mA", "4500 mAh", "1.18 MB/s"]
    property int checks: 0
    function check(condition, message) {
        if (!condition)
            throw new Error(message)
        checks++
    }
    function text(row, value) { return row.children.find(item => item.visible && item.text === value) }

    Column {
        width: 264
        Repeater {
            id: fields
            model: test.values
            delegate: Rows.TrafficFieldRow {
                required property string modelData
                width: parent.width
                title: I18n.tr("Voltage:")
                value: modelData
            }
        }
        Rows.TrafficFieldRow {
            id: narrow
            width: 90
            title: "Interface"
            value: "Wired connection 1"
        }
        Rows.TrafficStatusRow {
            id: status
            width: parent.width
            title: I18n.tr("Status:")
            upText: I18n.tr("UP")
            downText: I18n.tr("DOWN")
        }
    }

    Timer {
        interval: 50
        running: true
        onTriggered: {
            try {
                for (const scale of [1, 1.1, 1.25, 1.5]) {
                    AppearanceConfigService.textScale = scale
                    for (let i = 0; i < test.values.length; ++i) {
                        const value = test.text(fields.itemAt(i), test.values[i])
                        test.check(value.lineCount === 1 && !value.truncated,
                            test.values[i] + " takes " + value.lineCount + " lines at " + scale)
                    }
                    for (const language of ["en", "zh-CN", "pt-BR"]) {
                        I18n.language = language
                        for (const state of ["up", "down", "unknown"]) {
                            status.state = state
                            const pill = status.children.find(item => item.radius === 4)
                            const label = pill.children[0]
                            test.check(label.implicitWidth < pill.width && label.implicitHeight <= pill.height + 4,
                                label.text + " leaves its pill at " + scale)
                        }
                    }
                }
                const wrapped = test.text(narrow, narrow.value)
                test.check(wrapped.lineCount === 2 && narrow.implicitHeight > wrapped.contentHeight,
                    "a value that does not fit wraps and its row grows")

                // The interface is up or down; this is not about upload and download.
                I18n.language = "pt-BR"
                for (const word of ["UP", "DOWN"])
                    for (const direction of ["Upload", "Download", "Up", "Down"])
                        test.check(I18n.tr(word).toLowerCase() !== I18n.tr(direction).toLowerCase(),
                            word + " reads " + I18n.tr(word))
                console.log("CONTROL_CENTER_SERVICE_PASS panel rows: " + test.checks + " checks")
            } catch (error) {
                console.error("FAIL " + error)
            }
            Qt.quit()
        }
    }
}
