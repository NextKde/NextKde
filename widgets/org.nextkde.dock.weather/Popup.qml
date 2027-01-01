import QtQuick

// Hover detail: weather rows. Host owns the popup shell (300px wide).
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance

    readonly property real textScale: appearance?.textScale ?? 1
    property var host: null

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var weatherData: liveMode ? (host.weather ?? snapshot) : snapshot
    readonly property bool material: appearance?.style === "material"
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property bool isRu: String(appearance?.locale ?? "").toLowerCase().startsWith("ru")
    readonly property var pal: material ? (appearance?.palette ?? ({})) : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? appearance?.foreground ?? "#1e293b")
        : (appearance?.foreground ?? (appearance?.isDark ? "#fbfcff" : "#0e1015"))

    readonly property var rows: [
        { label: isZh ? "天气" : isRu ? "Погода" : isPt ? "Clima" : "Weather",
            value: String((!liveMode && isRu && snapshot?.conditionTextRu) || (!liveMode && isPt && snapshot?.conditionTextPt) || weatherData?.conditionText || "--") },
        { label: isZh ? "温度" : isRu ? "Температура" : isPt ? "Temperatura" : "Temperature", value: String(weatherData?.temperatureText || "--°") },
        { label: isZh ? "体感" : isRu ? "Ощущается" : isPt ? "Sensação térmica" : "Feels like", value: String(weatherData?.apparentTemperature || "--°") },
        { label: isZh ? "湿度" : isRu ? "Влажность" : isPt ? "Umidade" : "Humidity", value: String(weatherData?.humidity || "--") },
        { label: isZh ? "风速" : isRu ? "Скорость ветра" : isPt ? "Velocidade do vento" : "Wind speed", value: String(weatherData?.windSpeed || "--") }
    ]

    implicitHeight: col.implicitHeight + 28

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 6

        Row {
            width: parent.width
            spacing: 8
            Text {
                id: heading
                text: root.isZh ? "天气" : root.isRu ? "Погода" : root.isPt ? "Clima" : "Weather"
                color: root.ink
                font { pixelSize: Math.round(14 * root.textScale); weight: Font.DemiBold }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(1, parent.width - heading.width - parent.spacing)
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                text: String(root.weatherData?.locationName || "")
                textFormat: Text.PlainText
                color: root.ink
                opacity: 0.62
                font { pixelSize: Math.round(11 * root.textScale); weight: Font.Medium }
            }
        }
        Rectangle { width: parent.width; height: 1; color: root.ink; opacity: 0.12 }

        Repeater {
            model: root.rows
            delegate: Item {
                required property var modelData
                width: col.width
                readonly property bool stacked: label.implicitWidth + value.implicitWidth + 8 > width
                height: stacked ? label.implicitHeight + value.implicitHeight + 2
                    : Math.max(20, label.implicitHeight, value.implicitHeight)
                Text {
                    id: label
                    y: parent.stacked ? 0 : (parent.height - height) / 2
                    text: modelData.label
                    color: root.ink
                    opacity: 0.72
                    font { pixelSize: Math.round(12 * root.textScale); weight: Font.Medium }
                }
                Text {
                    id: value
                    anchors.right: parent.right
                    y: parent.stacked ? label.height + 2 : (parent.height - height) / 2
                    width: Math.min(implicitWidth, parent.width)
                    elide: Text.ElideRight
                    text: modelData.value
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.DemiBold }
                }
            }
        }
    }
}
