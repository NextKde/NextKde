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

    property bool available: MetricsService.currentMilliC >= 0
        && MetricsService.maximum5MinuteMilliC >= 0
    readonly property int currentC: Math.round(MetricsService.currentMilliC / 1000)
    readonly property int maximum5MinuteC: Math.round(
        MetricsService.maximum5MinuteMilliC / 1000)

    implicitWidth: available ? content.implicitWidth : 0
    implicitHeight: 20 + 2 * AppearanceTokens.typography.extra(9)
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
            width: 19
            height: 19
            kind: "temperature"
            glyphColor: ThemeService.barInk
            // The icon keeps its edge on dark glass. Use a one-sided shadow
            // for the adjacent 9px labels so CJK strokes stay separate.
            outlined: ThemeService.isDark && !AppearanceTokens.bar.macStyle
            outlineColor: Qt.rgba(0, 0, 0, 0.40)
            anchors.verticalCenter: parent.verticalCenter
        }

        Column {
            spacing: 0
            anchors.verticalCenter: parent.verticalCenter

            Text {
                renderType: Text.NativeRendering
                text: I18n.tr("CPU temperature %1°").arg(root.currentC)
                color: ThemeService.barInk
                style: ThemeService.isDark && !AppearanceTokens.bar.macStyle
                    ? Text.Raised : Text.Normal
                styleColor: Qt.rgba(0, 0, 0, 0.40)
                font {
                    family: AppearanceTokens.typography.textChain
                    pixelSize: AppearanceTokens.typography.px(9)
                    weight: Font.Normal
                }
            }

            Text {
                renderType: Text.NativeRendering
                text: I18n.tr("Max temperature %1°").arg(root.maximum5MinuteC)
                color: ThemeService.barInk
                style: ThemeService.isDark && !AppearanceTokens.bar.macStyle
                    ? Text.Raised : Text.Normal
                styleColor: Qt.rgba(0, 0, 0, 0.40)
                font {
                    family: AppearanceTokens.typography.textChain
                    pixelSize: AppearanceTokens.typography.px(9)
                    weight: Font.Normal
                }
            }
        }
    }

    TemperatureSensorPopups {
        anchors.fill: parent
        dockHosted: root.dockHosted
    }
}
