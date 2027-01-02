import QtQuick
import ".." as Shared

Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance

    readonly property real textScale: appearance?.textScale ?? 1
    // Compact labels share a fixed-size cell with artwork or controls.
    readonly property real compactScale: Math.min(1.2, textScale)
    property var host: null

    readonly property int spanCols: (widgetSize && widgetSize.length >= 2) ? Number(widgetSize[0]) : 2
    readonly property bool compact: spanCols <= 1
    // 1x1 defaults to standard roundedRect; expressive wrappers pass shapeOverride.
    property string shapeOverride: ""
    readonly property string surfaceShape: compact ? (shapeOverride || "roundedRect") : "roundedRect"

    readonly property bool slanted: surfaceShape === "slantedOval"
    readonly property bool shaped: slanted || surfaceShape === "flower"

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property var weatherData: liveMode ? (host.weather ?? snapshot) : snapshot
    readonly property bool isZh: String(appearance?.locale ?? "").toLowerCase().startsWith("zh")
    readonly property bool isPt: String(appearance?.locale ?? "").toLowerCase().startsWith("pt")
    readonly property bool isRu: String(appearance?.locale ?? "").toLowerCase().startsWith("ru")

    readonly property var pal: appearance?.palette ?? ({})
    readonly property color onSurface: pal.onSurface ?? appearance?.foreground ?? "#1e293b"
    readonly property color onSurfaceVariant: pal.onSurfaceVariant ?? "#64748b"
    readonly property color accentCol: pal.primary ?? "#2563eb"

    readonly property string status: String(weatherData?.status ?? "unavailable")
    readonly property bool ready: status === "ready" || Boolean(weatherData?.available)
    readonly property bool loading: status === "loading" || Boolean(weatherData?.loading)

    // ── 1x1 Compact Weather Foreground (host paints surface) ────────
    Item {
        id: compactShape
        visible: root.compact
        anchors.fill: parent

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (!root.host || root.host.isPreview || typeof root.host.invokeAction !== "function")
                    return
                const locId = String(root.weatherData?.locationId ?? "")
                root.host.invokeAction("app.open-weather", locId ? ({ location: locId }) : ({}))
            }
        }

        Column {
            visible: root.ready
            anchors.centerIn: parent
            anchors.verticalCenterOffset: root.shaped ? -parent.height * 0.04 : 0
            width: Math.max(1, parent.width - 36)
            spacing: root.shaped ? 1 : 2

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: String(root.weatherData?.conditionSymbol || "☀")
                color: root.accentCol
                font.pixelSize: root.shaped ? 22 : 28
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: String(root.weatherData?.temperatureText || "--°")
                color: root.onSurface
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 22
                font { pixelSize: root.shaped ? 30 : 36; weight: Font.Bold }
            }
            Text {
                // The lower half of the tilted oval shifts to the left.
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: root.slanted ? -root.width * 0.07 : 0
                width: root.shaped ? parent.width * 0.84 : parent.width
                fontSizeMode: root.shaped ? Text.HorizontalFit : Text.FixedSize
                minimumPixelSize: 10
                horizontalAlignment: Text.AlignHCenter
                text: String(root.weatherData?.locationName || (root.isZh ? "本地" : root.isRu ? "Здесь" : root.isPt ? "Local" : "Local"))
                textFormat: Text.PlainText
                color: root.onSurface
                font { pixelSize: Math.round(13 * root.compactScale); weight: Font.DemiBold }
                elide: Text.ElideRight
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: root.slanted ? -root.width * 0.12 : 0
                width: root.shaped ? parent.width * 0.60 : parent.width
                fontSizeMode: root.shaped ? Text.HorizontalFit : Text.FixedSize
                minimumPixelSize: 9
                horizontalAlignment: Text.AlignHCenter
                text: String((!root.liveMode && root.isRu && root.snapshot?.conditionTextRu) || (!root.liveMode && root.isPt && root.snapshot?.conditionTextPt)
                    || root.weatherData?.conditionText || "")
                color: root.onSurfaceVariant
                font { pixelSize: Math.round(12 * root.compactScale); weight: Font.Medium }
                elide: Text.ElideRight
            }
        }

        Text {
            visible: !root.ready
            anchors.centerIn: parent
            width: Math.max(1, parent.width - 36)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: root.loading ? (root.isZh ? "更新中…" : root.isRu ? "Обновление…" : root.isPt ? "Atualizando…" : "Updating…") : (root.isZh ? "不可用" : root.isRu ? "Нет данных" : root.isPt ? "Indisponível" : "Unavailable")
            color: root.onSurface
            font { pixelSize: Math.round(13 * root.compactScale); weight: Font.DemiBold }
        }
    }

    // ── 2x1 / 3x1 Standard Material Tonal Card ───────────────────────────
    Shared.WeatherContent {
        visible: !root.compact
        anchors.fill: parent
        widgetSize: root.widgetSize
        appearance: root.appearance
        weatherData: root.weatherData
        host: root.host
        showAmbientArtwork: false
        primaryInk: root.onSurface
        subtleInk: root.onSurfaceVariant
        accentInk: root.accentCol
    }
}
