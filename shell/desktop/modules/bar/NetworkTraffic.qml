import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Presentational transfer-rate readout for the network tray cell. Sampling
// lives in NetworkService (1 Hz while a device is connected) so the Wi-Fi
// tooltip can show the same rates; this component only formats the shared
// snapshot and never performs network-management actions.
Item {
    id: root

    signal panelToggleRequested()

    // The readouts already take the glass tint through ThemeService; the
    // arrow glyph has to move with them or the two halves of one indicator
    // disagree. The ink follows the glass, so while 液态玻璃跟随外观模式 is off
    // the arrow still strokes exactly the white it stroked before. With the
    // mac-style ground on, both halves take the strip's own ink instead.
    readonly property color glyphInk: ThemeService.barInk
    // The arrow's readability edge. It keeps the exact condition it had before
    // and is dropped while the ground paints a plate under the mark. The two
    // labels take the same condition (see the Texts below), where the edge was
    // unconditional.
    readonly property bool arrowOutlined: false

    // ── Fixed rate slot ──────────────────────────────────────────────────
    // The readout used to size itself from its own text, so every 1 Hz sample
    // moved the whole status cluster (the tray grid, this cluster's centred
    // Row, and the Global Menu's width budget) by a digit or a unit. Reserve
    // the widest label the formatter can produce once, and lay the live text
    // out inside that slot instead.
    //
    // The one font the readout measures and draws with: with no fallback list, a
    // machine without SF Pro Display resolves measuring and drawing through the
    // same platform font, so the reserved columns cannot disagree with what is
    // painted. `font.features` (tabular figures, which keep every digit on one
    // advance width) is Qt 6.7+ while this shell still supports 6.5, where
    // naming the member in a component body is a property error -- building the
    // value through Qt.font() and adding the feature to the font object keeps
    // both halves identical and degrades silently where the engine has no such
    // member.
    readonly property font rateFont: {
        const spec = Qt.font({
            family: AppearanceTokens.typography.textChain,
            pixelSize: 10,
            weight: Font.Medium,
            hintingPreference: Font.PreferFullHinting
        })
        try {
            spec.features = ({ "tnum": 1 })
        } catch (error) {
            // Qt < 6.7: proportional digits; the fixed columns still hold.
        }
        return spec
    }

    FontMetrics {
        id: rateMetrics
        font: root.rateFont
    }

    // The readout is three fixed columns -- direction label, number, unit -- so
    // a sample changes digits without moving anything else, and the two rows
    // line up as a table. Every column is reserved from the widest piece the
    // formatter can produce, read through formatRate itself so a change to its
    // precision or units cannot silently under-reserve the slot.
    readonly property var rateBranches: [
        NetworkService.formatRate(1023.99),
        NetworkService.formatRate(1023.99 * 1024),
        NetworkService.formatRate(1023.99 * 1024 * 1024),
        NetworkService.formatRate(1023.99 * 1024 * 1024 * 1024)
    ]

    // formatRate emits "<number> <unit>". Splitting its output keeps it the one
    // source of the numeric formatting; the Wi-Fi tooltip and the temperature
    // popup keep consuming the unsplit string.
    function rateNumber(formatted) {
        return String(formatted).split(" ")[0]
    }
    function rateUnit(formatted) {
        const parts = String(formatted).split(" ")
        return parts.length > 1 ? parts.slice(1).join(" ") : ""
    }

    // One pixel per column is Text's own content box, which reports
    // `advanceWidth + 1` for the longer mixed labels. Each binding reads the
    // metrics font first: that is both the value the columns must be measured
    // with and the dependency that re-runs them, because a binding evaluated
    // during construction can otherwise run before `rateMetrics` received its
    // font and then freeze at the application default's (much wider) metrics --
    // `advanceWidth()` is a method and would not re-measure on its own.
    readonly property real labelColumnWidth: {
        const _font = rateMetrics.font
        return Math.ceil(Math.max(rateMetrics.advanceWidth("↓"),
            rateMetrics.advanceWidth("↑"))) + 1
    }
    readonly property real numberColumnWidth: {
        const _font = rateMetrics.font
        let widest = 0
        for (const branch of rateBranches)
            widest = Math.max(widest, rateMetrics.advanceWidth(rateNumber(branch)))
        return Math.ceil(widest) + 1
    }
    readonly property real unitColumnWidth: {
        const _font = rateMetrics.font
        let widest = 0
        for (const branch of rateBranches)
            widest = Math.max(widest, rateMetrics.advanceWidth(rateUnit(branch)))
        return Math.ceil(widest) + 1
    }

    // Gap between the three columns of a row.
    readonly property int columnGap: 3

    implicitWidth: directionGlyph.width + trafficContent.spacing
        + labelColumnWidth + columnGap + numberColumnWidth
        + columnGap + unitColumnWidth
    implicitHeight: 22
    width: implicitWidth
    height: implicitHeight
    visible: NetworkService.available && NetworkService.deviceState === "connected"

    Row {
        id: trafficContent
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0

        Canvas {
            id: directionGlyph
            visible: false
            width: 0
            height: 0
            Connections {
                target: root
                function onGlyphInkChanged() { directionGlyph.requestPaint() }
            }
        }

        Column {
            spacing: -1
            RateRow {
                directionLabel: "↓"
                formattedRate: NetworkService.formatRate(
                    NetworkService.downloadBytesPerSecond)
            }
            RateRow {
                directionLabel: "↑"
                formattedRate: NetworkService.formatRate(
                    NetworkService.uploadBytesPerSecond)
            }
        }
    }

    // Shared cell styling: every column takes the readout's single ink, outline
    // and font policy, so the three cells of a row can never drift apart.
    component RateCell: Text {
        required property real columnWidth
        required property int cellAlignment

        width: columnWidth
        horizontalAlignment: cellAlignment
        color: ThemeService.barInk
        renderType: Text.NativeRendering
        font: root.rateFont
    }

    // One direction row: the label aligned left, the number right-aligned in the
    // middle column (so its unit side stays put), the unit aligned left on the
    // right. The columns are fixed, so the whole readout keeps one width per
    // sample-independent reserve.
    component RateRow: Row {
        id: rateRow

        required property string directionLabel
        required property string formattedRate

        spacing: root.columnGap

        RateCell {
            text: rateRow.directionLabel
            columnWidth: root.labelColumnWidth
            cellAlignment: Text.AlignLeft
        }
        RateCell {
            text: root.rateNumber(rateRow.formattedRate)
            columnWidth: root.numberColumnWidth
            cellAlignment: Text.AlignRight
        }
        RateCell {
            text: root.rateUnit(rateRow.formattedRate)
            columnWidth: root.unitColumnWidth
            cellAlignment: Text.AlignLeft
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: root.panelToggleRequested()
    }
}
