import QtQuick

// Hover detail: time, date, sunrise and sunset. Host owns the popup shell
// (fixed 300px width); this file only declares content and height.
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance

    readonly property real textScale: appearance?.textScale ?? 1
    property var host: null

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var clockData: liveMode ? (host.clock ?? snapshot) : snapshot
    readonly property var weatherData: liveMode ? host.weather : snapshot
    readonly property bool format24h: host?.settings?.format24h !== false
    readonly property bool material: appearance?.style === "material"
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property var pal: material ? (appearance?.palette ?? ({})) : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? appearance?.foreground ?? "#1e293b")
        : (appearance?.foreground ?? (appearance?.isDark ? "#fbfcff" : "#0e1015"))

    function pad(n) { return (n < 10 ? "0" : "") + n }
    function sunValue(live, sample) {
        const v = liveMode ? live : sample
        return v && String(v).length > 0 ? String(v) : "--:--"
    }

    readonly property string weekdayText: {
        const zh = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        const pt = ["Dom", "Seg", "Ter", "Qua", "Qui", "Sex", "Sáb"]
        const en = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return (isZh ? zh : isPt ? pt : en)[(((Number(clockData?.weekday ?? 0)) % 7) + 7) % 7]
    }
    readonly property string dateText: {
        const date = String(clockData?.isoDate ?? "")
        return isPt ? date.replace(/^(\d{4})-(\d{2})-(\d{2})$/, "$3/$2/$1") : date
    }
    readonly property var rows: [
        { label: isZh ? "时间" : isPt ? "Hora" : "Time",
            value: String((format24h ? clockData?.time24h : clockData?.time12h) ?? "--:--")
                + (format24h ? ":" + pad(Number(clockData?.seconds ?? 0)) : "") },
        { label: isZh ? "日期" : isPt ? "Data" : "Date",
            value: dateText + " " + weekdayText },
        { label: isZh ? "日出" : isPt ? "Nascer do sol" : "Sunrise", value: sunValue(weatherData?.sunriseTime, snapshot?.sunriseTime) },
        { label: isZh ? "日落" : isPt ? "Pôr do sol" : "Sunset", value: sunValue(weatherData?.sunsetTime, snapshot?.sunsetTime) }
    ]

    implicitHeight: col.implicitHeight + 28

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 6

        Text {
            text: root.isZh ? "时钟" : root.isPt ? "Relógio" : "Clock"
            color: root.ink
            font { pixelSize: Math.round(14 * root.textScale); weight: Font.DemiBold }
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
