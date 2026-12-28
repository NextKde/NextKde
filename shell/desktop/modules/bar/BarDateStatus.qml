import Quickshell
import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Reusable date/time cluster shared by the standalone top Bar and the
// bottom unified Dock host. It owns no layer-shell geometry.
Item {
    id: root

    implicitWidth: content.implicitWidth
    implicitHeight: content.implicitHeight

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Row {
        id: content
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        GlassText {
            id: timeText
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDateTime(clock.date, "h:mm")
            // With the mac-style ground on, the clock takes the strip's own
            // ink and the readability edge goes away with it.
            color: ThemeService.barInk
            outlineEnabled: !AppearanceTokens.bar.macStyle
            renderType: Text.NativeRendering
            font {
                family: AppearanceTokens.typography.displayFamily
                pixelSize: AppearanceTokens.typography.px(14)
                weight: Font.Medium
            }
        }

        GlassText {
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.fmt(clock.date, I18n.tr("dddd, MMMM d"))
            color: ThemeService.barInk
            outlineEnabled: !AppearanceTokens.bar.macStyle
            renderType: Text.NativeRendering
            font {
                family: AppearanceTokens.typography.displayFamily
                pixelSize: AppearanceTokens.typography.px(14)
                weight: Font.Medium
            }
        }
    }
}
