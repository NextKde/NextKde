import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock

AnimatedPopupWindow {
    id: popup

    property Item anchorItem: null
    property bool pointerInside: popupMouse.containsMouse
    motionOrigin: Item.Bottom

    // Reserve space before showing the Wayland popup. The weather can change while it is open.
    readonly property int textExtra: AppearanceTokens.typography.extra(12)
    TextMetrics {
        id: readingLabels
        font.pixelSize: AppearanceTokens.typography.px(11)
        text: I18n.tr("Humidity") + I18n.tr("Wind speed") + I18n.tr("Wind direction")
    }
    TextMetrics {
        id: updateLabel
        font.pixelSize: AppearanceTokens.typography.px(10)
        text: I18n.tr("Just updated")
    }
    implicitWidth: Math.max(336 + 26 * textExtra,
                            Math.ceil(2 * 16 + 3 * 20 + readingLabels.advanceWidth + updateLabel.advanceWidth))
    implicitHeight: 196 + 12 * textExtra
    color: "transparent"
    grabFocus: false

    PopupAnchorBinding { popupAnchor: popup.anchor; sourceItem: popup.anchorItem }

    anchor {
        edges: Edges.Top
        gravity: Edges.Top
        margins.top: -10
    }

    LiquidGlassPanel {
        anchors.fill: parent
        radius: 18
        cornerExponent: AppearanceTokens.shape.cornerExponent
        baseColor: ThemeService.backgroundColor
        ambientPrimary: WeatherTheme.theme(WeatherService.weatherCode, WeatherService.isDay).primary
        ambientSecondary: WeatherTheme.theme(WeatherService.weatherCode, WeatherService.isDay).secondary
        ambientStrength: 0.45

        MouseArea {
            id: popupMouse
            anchors.fill: parent
            hoverEnabled: true
        }

        Row {
            anchors { top: parent.top; left: parent.left; right: parent.right; margins: 16 }
            spacing: 14
            Text {
                id: symbol
                text: WeatherService.conditionSymbol(WeatherService.weatherCode, WeatherService.isDay)
                color: ThemeService.foregroundColor
                font.pixelSize: 54
                width: 60
                horizontalAlignment: Text.AlignHCenter
            }
            Column {
                width: parent.width - symbol.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Text { width: parent.width; elide: Text.ElideRight; text: WeatherService.cityName; textFormat: Text.PlainText; color: ThemeService.foregroundColor; font.pixelSize: AppearanceTokens.typography.px(14) }
                Text { text: WeatherService.temperature; color: ThemeService.foregroundColor; font.pixelSize: AppearanceTokens.typography.px(32); font.weight: Font.Bold }
                Text { width: parent.width; elide: Text.ElideMiddle; text: WeatherService.conditionText(WeatherService.weatherCode) + " · " + I18n.tr("Feels like %1").arg(WeatherService.apparentTemperature); color: ThemeService.foregroundColor; opacity: 0.72; font.pixelSize: AppearanceTokens.typography.px(12) }
            }
        }

        Rectangle {
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                topMargin: 112 + 7 * popup.textExtra
                margins: 16
            }
            height: 1
            color: ThemeService.dividerColor
        }
        Row {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
            spacing: 20
            // 底行复用既有列补 Gusts（用户裁定 3：不新增列；Apple Wind 卡 "Gusts" 副行惯例；popup 336px 加列会溢出）
            Repeater {
                model: [
                    { label: I18n.tr("Humidity"), value: WeatherService.humidity, sub: "" },
                    { label: I18n.tr("Wind speed"), value: WeatherService.windSpeed, sub: WeatherService.windGust },
                    { label: I18n.tr("Wind direction"), value: WeatherService.windDirection, sub: "" }
                ]
                delegate: Column {
                    required property var modelData
                    spacing: 3
                    Text { text: modelData.label; color: ThemeService.foregroundColor; opacity: 0.55; font.pixelSize: AppearanceTokens.typography.px(11) }
                    Text { text: modelData.value; color: ThemeService.foregroundColor; font.pixelSize: AppearanceTokens.typography.px(13) }
                    Text { visible: modelData.sub !== ""; text: modelData.sub; color: ThemeService.foregroundColor; opacity: 0.5; font.pixelSize: AppearanceTokens.typography.px(10) }
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Math.max(1, parent.width - x))
                elide: Text.ElideRight
                text: WeatherService.errorMessage || (WeatherService.stale ? I18n.tr("Cached data") : I18n.tr("Just updated"))
                textFormat: Text.PlainText
                color: ThemeService.foregroundColor
                opacity: 0.5
                font.pixelSize: AppearanceTokens.typography.px(10)
            }
        }
    }
}
