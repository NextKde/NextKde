import QtQuick

// Hover detail: temperatures and resource usage. Host owns the popup shell.
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance

    readonly property real textScale: appearance?.textScale ?? 1
    property var host: null

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var sys: liveMode ? (host.system ?? snapshot) : snapshot
    readonly property bool material: appearance?.style === "material"
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property var pal: material ? (appearance?.palette ?? ({})) : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? appearance?.foreground ?? "#1e293b")
        : (appearance?.foreground ?? (appearance?.isDark ? "#fbfcff" : "#0e1015"))

    function pct(v) { return Math.round(Math.max(0, Math.min(1, Number(v))) * 100) + "%" }
    function deg(milliC) {
        return Number(milliC) >= 0 ? Math.round(Number(milliC) / 1000) + "°" : "--°"
    }

    readonly property var rows: [
        { label: isZh ? "当前温度" : isPt ? "Temperatura atual" : "Current temperature", value: deg(sys?.temperatureMilliC ?? -1) },
        { label: isZh ? "最高温度" : isPt ? "Temperatura máxima" : "Max temperature", value: deg(sys?.temperatureMaxMilliC ?? -1) },
        { label: "CPU", value: pct(sys?.cpuUsage ?? 0) },
        { label: isZh ? "内存" : isPt ? "Memória" : "Memory",
            value: Number(sys?.memoryTotalBytes ?? 0) > 0
                ? pct(Number(sys.memoryUsedBytes) / Number(sys.memoryTotalBytes)) : "--" },
        { label: isZh ? "存储" : isPt ? "Armazenamento" : "Storage",
            value: Number(sys?.diskTotalBytes ?? 0) > 0
                ? pct(Number(sys.diskUsedBytes) / Number(sys.diskTotalBytes)) : "--" }
    ]

    implicitHeight: col.implicitHeight + 28

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 6

        Text {
            text: root.isZh ? "资源占用" : root.isPt ? "Uso de recursos" : "Resource Usage"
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
