import QtQuick
import Quickshell
import "shared/qml/i18n"
import qs.desktop.modules.bar
import qs.desktop.modules.common
import "desktop/modules/bar/controlcenter" as Cards

// The labels of the small control center cards and the tiles of the temperature
// panel fit their place in every language and text size.
ShellRoot {
    id: test
    property int checks: 0
    readonly property var idle: ({ doNotDisturbEnabled: false, keepAwakeEnabled: false, keepAwakeAvailable: true,
        keepAwakeChangeInProgress: false, keepAwakeError: "", enabled: false, loading: false })

    // Icons are texts as well, with one character from a private Unicode area.
    function texts(item) {
        return (item.lineCount !== undefined && item.visible && !/^[\ud800-\udfff\ue000-\uf8ff]*$/.test(item.text) ? [item] : [])
            .concat(...Array.from(item.children).map(texts))
    }
    function check(condition, message) {
        if (!condition)
            throw new Error(message + " in " + I18n.language + " at " + AppearanceConfigService.textScale)
        checks++
    }

    Column {
        id: cards
        // The widths they have in the control center.
        readonly property real half: 144 + 8 * AppearanceTokens.typography.extra(12)
        Cards.DoNotDisturbCard { service: test.idle; cardWidth: cards.half }
        Cards.KeepAwakeCard { service: test.idle; cardWidth: cards.half }
        Cards.StageModeCard { stageMode: test.idle; cardWidth: cards.half }
        Cards.MediaCard { id: media; media: test.idle; cardWidth: cards.half + 7; cardHeight: 127 }
    }
    TemperatureSensorPopups { id: temperature; width: 100; height: 20 }

    Timer {
        interval: 50
        running: true
        onTriggered: {
            try {
                MetricsService.currentMilliC = 104000
                MetricsService.maximum5MinuteMilliC = 105000
                const panel = Array.from(temperature.data).find(item => item.implicitHeight === 670).contentItem
                for (const language of ["en", "zh-CN", "pt-BR"]) {
                    I18n.language = language
                    for (const scale of [1, 1.25, 1.5]) {
                        AppearanceConfigService.textScale = scale
                        for (const card of cards.children) {
                            const labels = test.texts(card)
                            test.check(labels.length === 2, card.objectName + " shows " + labels.map(label => label.text))
                            for (const label of labels) {
                                label.forceLayout()
                                test.check(!label.truncated && label.contentWidth <= label.width, label.text + " is cut off")
                            }
                        }
                        const readings = test.texts(panel).filter(item => item.text.endsWith("°C") || item.text.endsWith("B/s"))
                        test.check(readings.length === 4, "temperature panel has " + readings.length + " tiles")
                        for (const reading of readings) {
                            const lines = Array.from(reading.parent.children)
                            const tile = reading.parent.parent
                            test.check(lines.reduce((sum, line) => sum + line.implicitHeight, 2) <= tile.height
                                && reading.implicitWidth <= tile.width - 8, reading.text + " leaves its tile")
                        }
                    }
                }

                // A real title keeps its size and is shortened.
                media.player = { trackTitle: "A song with a rather long name", trackArtist: "An artist with a long name" }
                for (const label of test.texts(media)) {
                    label.forceLayout()
                    test.check(label.truncated && label.fontSizeMode === Text.FixedSize, label.text)
                }
                console.log("CONTROL_CENTER_SERVICE_PASS labels: " + test.checks + " checks")
            } catch (error) {
                console.error("FAIL " + error)
            }
            Qt.quit()
        }
    }
}
