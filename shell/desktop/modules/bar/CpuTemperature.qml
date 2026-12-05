import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.dock
import qs.desktop.modules.common

// Compact CPU thermal indicator. Sampling, sensor enumeration, and the rolling
// history now live in kos-data-service; this indicator only formats the
// shared MetricsService snapshot (updated every ten seconds by the service).
// The hover tooltip and click-open sensor dashboard live in
// TemperatureSensorPopups, shared with the Dock temperature page.
Item {
    id: root

    property bool dockHosted: false
    property bool thermalWarning: false
    readonly property color inkColor: thermalWarning ? "#ff9f0a" : ThemeService.barInk

    property bool available: MetricsService.currentMilliC >= 0
        && MetricsService.maximum5MinuteMilliC >= 0
    readonly property int currentC: Math.round(MetricsService.currentMilliC / 1000)
    readonly property int maximum5MinuteC: Math.round(
        MetricsService.maximum5MinuteMilliC / 1000)

    implicitWidth: available ? content.implicitWidth : 0
    implicitHeight: 20
    width: implicitWidth
    height: implicitHeight
    visible: available

    Row {
        id: content
        anchors.verticalCenter: parent.verticalCenter
        spacing: 3

        // Reuse the Dock temperature page's dedicated glyph so the entry
        // point and its Stack page always identify the feature the same way.
        DockMetricGlyph {
            width: 17
            height: 17
            kind: "temperature"
            glyphColor: root.inkColor
            outlined: false
            anchors.verticalCenter: parent.verticalCenter
        }

        Column {
            spacing: -1
            anchors.verticalCenter: parent.verticalCenter

            Text {
                text: "AVG " + root.currentC + "°"
                color: root.inkColor
                renderType: Text.NativeRendering
                font {
                    family: AppearanceTokens.typography.textChain
                    pixelSize: 10
                    weight: Font.DemiBold
                    hintingPreference: Font.PreferFullHinting
                }
            }

            Text {
                text: "MAX " + root.maximum5MinuteC + "°"
                color: root.inkColor
                renderType: Text.NativeRendering
                font {
                    family: AppearanceTokens.typography.textChain
                    pixelSize: 10
                    weight: Font.DemiBold
                    hintingPreference: Font.PreferFullHinting
                }
            }
        }
    }

    TemperatureSensorPopups {
        anchors.fill: parent
        dockHosted: root.dockHosted
    }
}
