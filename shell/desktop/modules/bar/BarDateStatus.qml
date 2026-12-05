import Quickshell
import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Reusable date/time cluster shared by the standalone top Bar and the
// bottom unified Dock host. It owns no layer-shell geometry.
Item {
    id: root

    property bool leftSide: false

    readonly property string timePattern: AppearanceConfigService.barShowSeconds ? "HH:mm:ss" : "HH:mm"
    readonly property string timeTemplate: AppearanceConfigService.barShowSeconds ? "88:88:88" : "88:88"
    readonly property string clockFormatMode: AppearanceConfigService.barClockFormat || "time"

    function formatDatePrefix(date) {
        if (clockFormatMode === "weekday_time")
            return Qt.formatDateTime(date, "ddd") + " "
        if (clockFormatMode === "date_time")
            return (date.getMonth() + 1) + "月" + date.getDate() + "日 "
        if (clockFormatMode === "full")
            return (date.getMonth() + 1) + "月" + date.getDate() + "日 " + Qt.formatDateTime(date, "ddd") + " "
        if (clockFormatMode === "iso")
            return Qt.formatDateTime(date, "MM/dd") + " "
        return ""
    }

    // Fixed drawing box measured from the current date prefix + widest time
    // template ("88:88:88" / "88:88") so ticking seconds never jitter layout.
    TextMetrics {
        id: clockMetrics
        font: root.clockFont
        text: root.formatDatePrefix(clock.date) + root.timeTemplate
    }

    readonly property real fixedClockWidth: Math.ceil(Math.max(clockMetrics.advanceWidth, clockMetrics.width)) + 2
    implicitWidth: fixedClockWidth
    implicitHeight: content.implicitHeight

    SystemClock {
        id: clock
        precision: AppearanceConfigService.barShowSeconds
            ? SystemClock.Seconds : SystemClock.Minutes
    }

    readonly property font clockFont: {
        const spec = Qt.font({
            family: "Noto Sans CJK SC",
            pixelSize: 14,
            weight: Font.Bold,
            letterSpacing: 0.3,
            hintingPreference: Font.PreferFullHinting
        })
        try {
            spec.features = ({ "tnum": 1 })
        } catch (error) {
        }
        return spec
    }

    Item {
        id: content
        anchors.verticalCenter: parent.verticalCenter
        width: root.fixedClockWidth
        implicitHeight: timeText.implicitHeight
        height: implicitHeight

        GlassText {
            id: timeText
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: root.formatDatePrefix(clock.date) + Qt.formatDateTime(clock.date, root.timePattern)
            // With the mac-style ground on, the clock takes the strip's own
            // ink and the readability edge goes away with it.
            color: root.leftSide ? ThemeService.barLeftInk : ThemeService.barInk
            outlineEnabled: (root.leftSide ? ThemeService.barLeftIsLightInk : ThemeService.barRightIsLightInk)
                && !AppearanceTokens.bar.macStyle
            renderType: Text.NativeRendering
            font: root.clockFont
        }
    }
}
