import QtQuick
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../shared/qml/i18n"
import "../../../Kos/Ui"

// Ambient-quiet exception indicators for the top Bar ("non-essential stays
// hidden"): audio mute, Do Not Disturb, and Keep Awake surface only when
// active, and high network traffic / high CPU temperature expose hysteretic
// flags so BarStatusArea can reveal them on demand without boundary flicker.
Item {
    id: root

    property bool dockHosted: false
    property string dockEdge: "bottom"

    // ── Hysteretic high-traffic state (>= 2 MB/s for 1.5s -> on; < 512 KB/s for 3s -> off) ──
    readonly property real totalTrafficBytesPerSec:
        (NetworkService.available && NetworkService.deviceState === "connected")
            ? Math.max(0, Number(NetworkService.downloadBytesPerSecond) || 0)
              + Math.max(0, Number(NetworkService.uploadBytesPerSecond) || 0)
            : 0
    readonly property real trafficHighThreshold: 2 * 1024 * 1024
    readonly property real trafficLowThreshold: 512 * 1024
    property bool highTrafficActive: false

    onTotalTrafficBytesPerSecChanged: {
        if (!NetworkService.available || NetworkService.deviceState !== "connected") {
            trafficRiseTimer.stop()
            trafficDropTimer.stop()
            highTrafficActive = false
            return
        }
        if (!highTrafficActive) {
            trafficDropTimer.stop()
            if (totalTrafficBytesPerSec >= trafficHighThreshold) {
                if (!trafficRiseTimer.running) trafficRiseTimer.start()
            } else {
                trafficRiseTimer.stop()
            }
        } else {
            trafficRiseTimer.stop()
            if (totalTrafficBytesPerSec < trafficLowThreshold) {
                if (!trafficDropTimer.running) trafficDropTimer.start()
            } else {
                trafficDropTimer.stop()
            }
        }
    }

    Timer {
        id: trafficRiseTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (root.totalTrafficBytesPerSec >= root.trafficHighThreshold)
                root.highTrafficActive = true
        }
    }

    Timer {
        id: trafficDropTimer
        interval: 3000
        repeat: false
        onTriggered: {
            if (root.totalTrafficBytesPerSec < root.trafficLowThreshold)
                root.highTrafficActive = false
        }
    }

    // ── Hysteretic high-CPU-temperature state (>= 78°C -> on; <= 72°C for 5s -> off) ──
    readonly property real currentTempC: MetricsService.currentMilliC >= 0
        ? (MetricsService.currentMilliC / 1000) : -1
    readonly property real tempHighThreshold: 78
    readonly property real tempLowThreshold: 72
    property bool highTempActive: false

    onCurrentTempCChanged: {
        if (currentTempC < 0) {
            tempDropTimer.stop()
            highTempActive = false
            return
        }
        if (currentTempC >= tempHighThreshold) {
            tempDropTimer.stop()
            highTempActive = true
        } else if (highTempActive && currentTempC <= tempLowThreshold) {
            if (!tempDropTimer.running) tempDropTimer.start()
        } else if (highTempActive) {
            tempDropTimer.stop()
        }
    }

    Timer {
        id: tempDropTimer
        interval: 5000
        repeat: false
        onTriggered: {
            if (root.currentTempC <= root.tempLowThreshold)
                root.highTempActive = false
        }
    }

    // ── Immediate exception states ──
    readonly property bool audioMutedActive: ControlCenterService.audioAvailable
        && (ControlCenterService.audioMuted || ControlCenterService.volumePercent <= 0)
    readonly property bool dndActive: ControlCenterService.doNotDisturbEnabled
    readonly property bool keepAwakeActive: ControlCenterService.keepAwakeEnabled
    readonly property bool hasVisibleBadges: audioMutedActive || dndActive || keepAwakeActive

    implicitWidth: row.implicitWidth
    implicitHeight: 24
    width: implicitWidth
    height: implicitHeight

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        // 1. Audio muted exception badge
        Item {
            id: muteSlot
            readonly property bool shown: root.audioMutedActive
            width: shown ? 24 : 0
            height: 24
            opacity: shown ? 1 : 0
            visible: width > 0.5
            clip: true
            Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            SelectionHighlight {
                anchors.fill: parent
                cornerRadius: 8
                enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                hovered: mutePointer.containsMouse
                pressed: mutePointer.pressed
                dark: AppearanceTokens.isDarkTheme
                fillStrength: 0.85
            }

            ShellVolumeIcon {
                anchors.centerIn: parent
                width: 18
                height: 16
                level: 0
                muted: true
                color: ThemeService.barInk
                scale: mutePointer.pressed ? 0.90 : mutePointer.containsMouse ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
            }

            MouseArea {
                id: mutePointer
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (ControlCenterService.audioMuted)
                        ControlCenterService.setMuted(false)
                    if (ControlCenterService.volumePercent <= 0)
                        ControlCenterService.setVolume(30)
                }
            }

            StatusTooltip {
                anchorItem: muteSlot
                shown: mutePointer.containsMouse
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                primaryText: I18n.tr("Muted · Click to unmute")
                minimumWidth: 112
            }
        }

        // 2. Do Not Disturb active badge
        Item {
            id: dndSlot
            readonly property bool shown: root.dndActive
            width: shown ? 24 : 0
            height: 24
            opacity: shown ? 1 : 0
            visible: width > 0.5
            clip: true
            Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            SelectionHighlight {
                anchors.fill: parent
                cornerRadius: 8
                enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                hovered: dndPointer.containsMouse
                pressed: dndPointer.pressed
                dark: AppearanceTokens.isDarkTheme
                fillStrength: 0.85
            }

            BundledIcon {
                anchors.centerIn: parent
                width: 16
                height: 16
                size: 16
                name: "controlCenter.doNotDisturb"
                color: ThemeService.barInk
                outlined: ThemeService.barRightIsLightInk && !AppearanceTokens.bar.macStyle
                outlineColor: Qt.rgba(0, 0, 0, 0.40)
                scale: dndPointer.pressed ? 0.90 : dndPointer.containsMouse ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
            }

            MouseArea {
                id: dndPointer
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ControlCenterService.toggleDoNotDisturb()
            }

            StatusTooltip {
                anchorItem: dndSlot
                shown: dndPointer.containsMouse
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                primaryText: I18n.tr("Do Not Disturb · Click to turn off")
                minimumWidth: 132
            }
        }

        // 3. Keep Awake active badge
        Item {
            id: awakeSlot
            readonly property bool shown: root.keepAwakeActive
            width: shown ? 24 : 0
            height: 24
            opacity: shown ? 1 : 0
            visible: width > 0.5
            clip: true
            Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            SelectionHighlight {
                anchors.fill: parent
                cornerRadius: 8
                enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                hovered: awakePointer.containsMouse
                pressed: awakePointer.pressed
                dark: AppearanceTokens.isDarkTheme
                fillStrength: 0.85
            }

            BundledIcon {
                anchors.centerIn: parent
                width: 16
                height: 16
                size: 16
                name: "controlCenter.keepAwake"
                color: ThemeService.barInk
                outlined: ThemeService.barRightIsLightInk && !AppearanceTokens.bar.macStyle
                outlineColor: Qt.rgba(0, 0, 0, 0.40)
                scale: awakePointer.pressed ? 0.90 : awakePointer.containsMouse ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve } }
            }

            MouseArea {
                id: awakePointer
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ControlCenterService.toggleKeepAwake()
            }

            StatusTooltip {
                anchorItem: awakeSlot
                shown: awakePointer.containsMouse
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                primaryText: I18n.tr("Keep Awake · Click to turn off")
                minimumWidth: 124
            }
        }
    }
}
