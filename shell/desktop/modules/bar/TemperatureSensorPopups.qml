import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../../shared/qml/i18n"
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Shared hover tooltip and click-open sensor dashboard for every compact
// thermal entry point (standalone Bar summary and the Dock carousel page).
// The host fills this overlay; sampling still lives in kos-data-service via
// MetricsService, and network rates come from NetworkService's snapshot.
Item {
    id: root

    // Bottom Dock hosts grow their popups upward; the standalone Bar grows
    // them downward. Only the bottom dock hosts this component today.
    property bool dockHosted: false

    // Dock hosts follow the other info cards (DockWidgetPopup contract):
    // hovering the card opens the dashboard after the shared short dwell, and
    // leaving closes it 260 ms later unless the pointer moved into the
    // popup itself. The Bar keeps the hover tooltip + click toggle instead.
    property bool popupPointerInside: false
    onPopupPointerInsideChanged: {
        if (!root.dockHosted)
            return
        if (popupPointerInside)
            dashboardCloseDelay.stop()
        else if (!hoverArea.containsMouse)
            dashboardCloseDelay.restart()
    }

    readonly property bool available: MetricsService.currentMilliC >= 0
        && MetricsService.maximum5MinuteMilliC >= 0
    readonly property int currentC: Math.round(MetricsService.currentMilliC / 1000)
    readonly property int maximum5MinuteC: Math.round(
        MetricsService.maximum5MinuteMilliC / 1000)
    readonly property real memoryUsage: MetricsService.memoryTotalBytes > 0
        ? MetricsService.memoryUsedBytes / MetricsService.memoryTotalBytes : 0
    readonly property real diskUsage: MetricsService.diskTotalBytes > 0
        ? MetricsService.diskUsedBytes / MetricsService.diskTotalBytes : 0

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        // On the Dock the hover itself drives the dashboard; the Bar's click
        // toggle must not fight the hover timers by re-toggling.
        onClicked: if (!root.dockHosted)
            detailsPopup.requestedOpen = !detailsPopup.requestedOpen
        onContainsMouseChanged: {
            if (!root.dockHosted)
                return
            if (containsMouse) {
                dashboardCloseDelay.stop()
                if (WindowService.xdgPopupBreaksShowingDesktop)
                    return
                if (detailsPopup.visible)
                    DockModelService.openDockPopup(detailsPopup)
                else if (!dashboardOpenDelay.running)
                    dashboardOpenDelay.start()
            } else if (!root.popupPointerInside) {
                dashboardOpenDelay.stop()
                dashboardCloseDelay.restart()
            }
        }
    }

    Timer {
        id: dashboardOpenDelay
        interval: DockAnimation.infoPopupOpenDelay
        repeat: false
        onTriggered: {
            if (root.dockHosted && hoverArea.containsMouse && root.available
                    && !WindowService.xdgPopupBreaksShowingDesktop)
                DockModelService.openDockPopup(detailsPopup)
        }
    }

    Timer {
        id: dashboardCloseDelay
        interval: 260
        repeat: false
        onTriggered: {
            if (root.dockHosted && !hoverArea.containsMouse
                    && !root.popupPointerInside) {
                detailsPopup.hide()
                DockModelService.releaseDockPopup(detailsPopup)
            }
        }
    }

    AnimatedPopupWindow {
        id: temperatureTooltip
        // motion-exception: retain near-instant tooltip fades (both directions).
        openDuration: 70
        closeDuration: 70
        mask: Region { item: null }
        motionOrigin: root.dockHosted ? Item.Bottom : Item.Top
        // Dock hosts go straight to the dashboard on hover, so the compact
        // tooltip only serves the standalone Bar.
        requestedOpen: !root.dockHosted && hoverArea.containsMouse
            && root.available && !detailsPopup.requestedOpen
            && !WindowService.xdgPopupBreaksShowingDesktop
        implicitWidth: tooltipText.implicitWidth + 16
        implicitHeight: tooltipText.implicitHeight + 10
        color: "transparent"

        anchor {
            item: hoverArea
            edges: root.dockHosted ? Edges.Top : Edges.Bottom
            gravity: root.dockHosted ? Edges.Top : Edges.Bottom
            margins.top: root.dockHosted ? -6 : 0
            margins.bottom: root.dockHosted ? 0 : -6
        }

        BackgroundEffect.blurRegion: temperatureTooltip.visible && AppearanceTokens.surface.usesBackdrop
            ? temperatureTooltipSurface.blurRegion : null

        // One hover tooltip per Bar surface family: the tray, battery, network,
        // notification and Control Center tooltips all use ControlCenterGlass,
        // so the temperature readout must not draw its own flat tint here.
        ControlCenterGlass {
            id: temperatureTooltipSurface
            anchors.fill: parent
            radius: 6

            Text {
                id: tooltipText
                anchors.centerIn: parent
                text: I18n.tr("CPU %1°C · 5 min max %2°C")
                    .arg(root.currentC).arg(root.maximum5MinuteC)
                color: temperatureTooltipSurface.foregroundColor
                font {
                    family: AppearanceTokens.typography.textFamily
                    pixelSize: AppearanceTokens.typography.px(12)
                    weight: Font.DemiBold
                }
            }
        }
    }

    component ReadingTile: Rectangle {
        id: tile
        required property string label
        required property string value
        width: Math.max(0, (parent.width - parent.columnSpacing) / 2)
        height: Math.max(55, Math.ceil(reading.implicitHeight) + 8)
        radius: 8
        color: Qt.rgba(1, 1, 1, 0.08)

        Column {
            id: reading
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 8)
            spacing: 2
            GlassText {
                width: parent.width
                text: tile.label
                color: Qt.rgba(ThemeService.foregroundColor.r, ThemeService.foregroundColor.g, ThemeService.foregroundColor.b, 0.65)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                font.pixelSize: AppearanceTokens.typography.px(11)
            }
            GlassText {
                width: parent.width
                text: tile.value
                color: ThemeService.foregroundColor
                horizontalAlignment: Text.AlignHCenter
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: AppearanceTokens.typography.px(13)
                elide: Text.ElideRight
                font { pixelSize: AppearanceTokens.typography.px(19); weight: Font.DemiBold }
            }
        }
    }

    // A click opens the persistent, iStat-style sensor dashboard. Hover still
    // keeps the compact one-line tooltip for a quick glance.
    AnimatedPopupWindow {
        id: detailsPopup
        objectName: "temperature-dashboard"
        readonly property var targetScreen: hoverArea.QsWindow.window?.screen ?? null
        grabFocus: !root.dockHosted
        onClosed: if (!root.dockHosted && requestedOpen) hide()
        openDuration: root.dockHosted ? DockAnimation.infoPopupEntranceDuration
            : AppearanceTokens.motion.popupOpenDuration
        motionOrigin: root.dockHosted ? Item.Bottom : Item.Top
        implicitWidth: Math.min(360 + 20 * AppearanceTokens.typography.extra(12),
            targetScreen?.width ?? 480)
        implicitHeight: 670
        color: "transparent"
        onVisibleChanged: if (!visible && root.dockHosted)
            DockModelService.releaseDockPopup(detailsPopup)

        // The popup grab handles other clients. Presses on the Bar or desktop
        // can stay within Quickshell, so handle those like the battery panel.
        PanelWindow {
            screen: detailsPopup.targetScreen
            visible: !root.dockHosted && detailsPopup.effectiveOpen && detailsPopup.targetScreen !== null
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "dock"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onPressed: detailsPopup.hide()
            }
        }

        anchor {
            item: hoverArea
            edges: root.dockHosted ? Edges.Top : Edges.Bottom
            gravity: root.dockHosted ? Edges.Top : Edges.Bottom
            margins.top: root.dockHosted ? -6 : 0
            margins.bottom: root.dockHosted ? 0 : -6
        }

        LiquidGlassPanel {
            id: detailsSurface
            anchors.fill: parent
            radius: 16
            cornerExponent: AppearanceTokens.shape.cornerExponent
            // The blur region below supplies the real backdrop blur; this
            // richer translucent material adds the specular glass finish.
            baseColor: ThemeService.isDark
                ? Qt.rgba(0.04, 0.05, 0.07, 0.72)
                : Qt.rgba(0.94, 0.95, 0.98, 0.68)
            surfaceOpacity: 0.96
            materialDepth: 1.8
            material: "thick"
            // The bar popups all carry the control-center card's scrim
            // posture. Without it these three were the only bar surfaces whose
            // glass never darkened over a bright backdrop, so their white labels
            // sat on raw glass while every neighbouring panel was scrimmed --
            // the two tones were visibly different side by side.
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: AppearanceTokens.bar.popupScrimLevel

            HoverHandler {
                // Keeps the hover-opened dashboard alive while the pointer is
                // over the popup itself, same as the music popup's contract.
                onHoveredChanged: root.popupPointerInside = hovered
            }

            Column {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                Row {
                    width: parent.width

                    Column {
                        width: parent.width - closeButton.width
                        spacing: 2

                        GlassText {
                            text: I18n.tr("Temperature Sensors")
                            color: ThemeService.foregroundColor
                            font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(16); weight: Font.DemiBold }
                        }

                        GlassText {
                            text: I18n.tr("Updates every 10 s · %1 readings")
                                .arg(MetricsService.sensors.length)
                            color: Qt.rgba(ThemeService.foregroundColor.r, ThemeService.foregroundColor.g, ThemeService.foregroundColor.b, 0.62)
                            font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(11) }
                        }
                    }

                    Rectangle {
                        id: closeButton
                        width: 24
                        height: 24
                        radius: width / 2
                        color: closeMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.15) : "transparent"

                        BundledIcon {
                            anchors.centerIn: parent
                            name: "temperature.close"
                            color: ThemeService.foregroundColor
                            size: 20
                        }
                        MouseArea {
                            id: closeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: detailsPopup.hide()
                        }
                    }
                }

                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }

                Grid {
                    width: parent.width
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 12

                    ReadingTile { label: I18n.tr("CPU now"); value: root.currentC + "°C" }
                    ReadingTile { label: I18n.tr("5 min max"); value: root.maximum5MinuteC + "°C" }
                    ReadingTile {
                        label: I18n.tr("Down")
                        value: NetworkService.formatRate(NetworkService.downloadBytesPerSecond)
                    }
                    ReadingTile {
                        label: I18n.tr("Up")
                        value: NetworkService.formatRate(NetworkService.uploadBytesPerSecond)
                    }
                }

                Row {
                    width: parent.width
                    spacing: 8

                    UsageRing {
                        width: (parent.width - 8) / 2
                        label: I18n.tr("Memory")
                        detail: root.formatBytes(MetricsService.memoryUsedBytes) + " / " + root.formatBytes(MetricsService.memoryTotalBytes)
                        value: root.memoryUsage
                        accentColor: "#5e5ce6"
                    }
                    UsageRing {
                        width: (parent.width - 8) / 2
                        label: I18n.tr("Disk /")
                        detail: root.formatBytes(MetricsService.diskUsedBytes) + " / " + root.formatBytes(MetricsService.diskTotalBytes)
                        value: root.diskUsage
                        accentColor: "#30d158"
                    }
                }

                Row {
                    width: parent.width
                    spacing: 12

                    Column {
                        width: (parent.width - 12) / 2
                        spacing: 3
                        GlassText {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            text: I18n.tr("Memory trend · last %1 s")
                                .arg(MetricsService.memoryHistory.length * 10)
                            color: Qt.rgba(ThemeService.foregroundColor.r, ThemeService.foregroundColor.g, ThemeService.foregroundColor.b, 0.62)
                            font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(10) }
                        }
                        UsageSparkline { width: parent.width; values: MetricsService.memoryHistoryValues; lineColor: "#5e5ce6"; adaptiveRange: true }
                    }
                    Column {
                        width: (parent.width - 12) / 2
                        spacing: 3
                        GlassText {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            text: I18n.tr("CPU trend · %1% · last %2 s")
                                .arg(Math.round(MetricsService.cpuUsage * 100))
                                .arg(MetricsService.cpuHistory.length * 10)
                            color: Qt.rgba(ThemeService.foregroundColor.r, ThemeService.foregroundColor.g, ThemeService.foregroundColor.b, 0.62)
                            font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(10) }
                        }
                        UsageSparkline { width: parent.width; values: MetricsService.cpuHistoryValues; lineColor: "#ff9f0a" }
                    }
                }

                Column {
                    width: parent.width
                    spacing: 3
                    GlassText {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: I18n.tr("Avg CPU frequency · %1 MHz · last %2 s")
                            .arg(Math.round(MetricsService.cpuFrequencyMhz))
                            .arg(MetricsService.frequencyHistory.length * 10)
                        color: Qt.rgba(ThemeService.foregroundColor.r, ThemeService.foregroundColor.g, ThemeService.foregroundColor.b, 0.62)
                        font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(10) }
                    }
                    UsageSparkline {
                        width: parent.width
                        values: MetricsService.frequencyHistoryValues
                        lineColor: "#64d2ff"
                        adaptiveRange: true
                    }
                }

                GlassText {
                    text: I18n.tr("Live readings")
                    color: ThemeService.foregroundColor
                    font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                }

                ListView {
                    width: parent.width
                    height: parent.height - y
                    clip: true
                    model: MetricsService.sensors
                    spacing: 2
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        height: 38
                        radius: 6
                        color: index % 2 ? "transparent" : Qt.rgba(1, 1, 1, 0.045)
                        GlassText {
                            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                            width: parent.width - valueText.width - 28
                            elide: Text.ElideRight
                            text: modelData.device + " · " + modelData.label
                            color: ThemeService.foregroundColor
                            font { family: AppearanceTokens.typography.textFamily; pixelSize: AppearanceTokens.typography.px(12) }
                        }
                        GlassText {
                            id: valueText
                            anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                            text: (modelData.milliC / 1000).toFixed(1) + "°C"
                            color: modelData.milliC >= 85000 ? "#ff453a" : modelData.milliC >= 70000 ? "#ff9f0a" : ThemeService.foregroundColor
                            font { family: AppearanceTokens.typography.displayFamily; pixelSize: AppearanceTokens.typography.px(13); weight: Font.DemiBold }
                        }
                    }
                }
            }
        }

        BackgroundEffect.blurRegion: detailsPopup.visible
            ? detailsSurface.blurRegion : null
    }

    function formatBytes(value) {
        // No-break space: a wrapped "used / total" breaks at the slash, never
        // between a number and its unit.
        if (value >= 1073741824)
            return (value / 1073741824).toFixed(1) + "\u00a0GiB"
        if (value >= 1048576)
            return (value / 1048576).toFixed(0) + "\u00a0MiB"
        return Math.round(value / 1024) + "\u00a0KiB"
    }
}
