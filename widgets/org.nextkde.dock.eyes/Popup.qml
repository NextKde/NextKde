import QtQuick
import "BuddyTimerEngine.mjs" as TimerEngine
import "BuddyEvents.mjs" as Events

// Hover quick-control panel for Dock Buddy (300px wide):
// - Header with CPU/temp badge, Mute toggle, and Settings gear (opens modal Settings.qml)
// - Live mood/tip banner + "Another Tip" trigger
// - Eye-care rhythm card (focus / short break / long break / snooze / skip / pause)
// - 4 character skins & 4 linked widget source quick toggles
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance
    property var host: null
    property var lastActionResult: null

    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property bool material: appearance ? appearance.style === "material" : false
    readonly property bool isZh: String(appearance && appearance.locale ? appearance.locale : "").toLowerCase().startsWith("zh")
    readonly property bool isDark: Boolean(appearance && appearance.isDark)
    readonly property var pal: material && appearance && appearance.palette ? appearance.palette : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? (appearance ? appearance.foreground : "#1e293b"))
        : (appearance && appearance.foreground ? appearance.foreground : (isDark ? "#fbfcff" : "#0e1015"))
    readonly property color subInk: material
        ? (pal.onSurfaceVariant ?? "#64748b")
        : Qt.rgba(ink.r, ink.g, ink.b, 0.68)
    readonly property color accent: material
        ? (pal.primary ?? "#2563eb")
        : "#0a84ff"
    readonly property color accentInk: "#ffffff"
    readonly property color cardBg: material
        ? (pal.surfaceContainerHigh ?? Qt.rgba(ink.r, ink.g, ink.b, 0.08))
        : Qt.rgba(ink.r, ink.g, ink.b, isDark ? 0.12 : 0.07)

    readonly property var hostSettings: (host && host.settings) ? host.settings : ({})
    readonly property string skin: String(
        hostSettings.skin !== undefined && hostSettings.skin !== null
            ? hostSettings.skin
            : (snapshot && snapshot.skin ? snapshot.skin : "cat")
    )
    readonly property bool muted: hostSettings.muted === true
    readonly property string lastTipText: String(hostSettings.lastTipText ?? "")
    readonly property int tipTriggerSeq: Number(hostSettings.tipTriggerSeq ?? 0)
    readonly property var timerConfig: TimerEngine.normalizeTimerConfig(hostSettings.timerConfig)
    readonly property var timerState: {
        const raw = hostSettings.timerState
        if (raw && typeof raw === "object")
            return TimerEngine.normalizeTimerState(raw, timerConfig)
        if (hostSettings.eyeCarePhase && hostSettings.eyeCarePhase !== "idle") {
            return TimerEngine.normalizeTimerState({
                legacyPhase: String(hostSettings.eyeCarePhase),
                endMs: Number(hostSettings.eyeCareEndMs ?? 0)
            }, timerConfig)
        }
        return TimerEngine.createIdleState(timerConfig, 0)
    }
    readonly property string timerPhase: timerState.phase
    readonly property var linkConfig: Events.normalizeLinkConfig(hostSettings.linkConfig)

    readonly property var sys: (liveMode && host) ? host.system : null
    readonly property var med: (liveMode && host) ? host.media : null
    readonly property var wea: (liveMode && host) ? host.weather : null
    readonly property var act: (liveMode && host) ? host.activity : null
    readonly property var clk: (liveMode && host) ? host.clock : null
    readonly property var livePointer: (liveMode && host) ? host.pointer : null

    readonly property real tempC: sys && Number(sys.temperatureMilliC ?? -1) >= 0
        ? Math.round(Number(sys.temperatureMilliC) / 1000) : Number(snapshot ? (snapshot.tempC ?? -1) : -1)
    readonly property int cpuPct: sys
        ? Math.round(Math.max(0, Math.min(1, Number(sys.cpuUsage ?? 0))) * 100)
        : Number(snapshot ? (snapshot.cpuPercent ?? 24) : 24)
    readonly property bool hotState: (tempC >= linkConfig.system.tempThresholdC) || (cpuPct >= linkConfig.system.cpuThresholdPct)
    readonly property bool playingMusic: Boolean(med && med.hasPlayer && med.playing)
    readonly property int weatherCode: wea ? Number(wea.weatherCode ?? -1) : Number(snapshot ? (snapshot.weatherCode ?? -1) : -1)
    readonly property bool rainyState: weatherCode >= 51 && weatherCode <= 99
    readonly property int uptimeSec: act ? Number(act.todayUptimeSeconds ?? 0) : Number(snapshot ? (snapshot.uptimeSeconds ?? 0) : 0)
    readonly property int currentHour: clk ? Number(clk.hours ?? 12) : 12
    readonly property bool sleepyState: uptimeSec >= 7200 || currentHour >= linkConfig.clock.lateNightHour || currentHour < 5

    property real nowMs: Date.now()
    readonly property bool breakDue: timerPhase === "breakDue"
    readonly property bool breakActive: timerPhase === "shortBreak" || timerPhase === "longBreak"
    readonly property bool isLongBreak: timerPhase === "longBreak" || (breakDue && timerState.nextBreakIsLong)
    readonly property int remainingSeconds: TimerEngine.remainingSeconds(timerConfig, timerState, nowMs)
    readonly property var roundInfo: TimerEngine.roundProgress(timerConfig, timerState)
    readonly property color phaseColor: isLongBreak ? "#f59e0b" : ((breakDue || breakActive) ? "#10b981" : accent)

    function formatClock(totalSec) {
        const s = Math.max(0, Math.floor(totalSec))
        const mm = Math.floor(s / 60)
        const ss = s % 60
        return (mm < 10 ? "0" : "") + mm + ":" + (ss < 10 ? "0" : "") + ss
    }

    function formatUptime(sec) {
        const s = Math.max(0, Math.floor(sec))
        const h = Math.floor(s / 3600)
        const m = Math.floor((s % 3600) / 60)
        if (isZh) return h > 0 ? (h + "h " + m + "m") : (m + " 分钟")
        return h > 0 ? (h + "h " + m + "m") : (m + "m")
    }

    readonly property string statusLine: {
        if (lastTipText.length > 0) return lastTipText
        if (breakDue || breakActive)
            return isLongBreak
                ? (isZh ? ("大休息时间 · 起身活动 " + timerConfig.longBreakMinutes + " 分钟") : ("Long break · stretch for " + timerConfig.longBreakMinutes + "m"))
                : (isZh ? ("该远眺 " + timerConfig.shortBreakSeconds + " 秒放松眼睛啦") : ("Look 20 ft away for " + timerConfig.shortBreakSeconds + "s"))
        if (hotState)
            return isZh
                ? ("有点烫 · CPU " + cpuPct + "%" + (tempC >= 0 ? (" · " + tempC + "°C") : ""))
                : ("Running hot · CPU " + cpuPct + "%" + (tempC >= 0 ? (" · " + tempC + "°C") : ""))
        if (playingMusic)
            return (isZh ? "听歌摇摆 · " : "Vibing to · ") + String(med && med.title ? med.title : "Music")
        if (rainyState)
            return isZh ? "窗外有雨 · 注意添衣带伞" : "Rainy outside · grab an umbrella"
        if (sleepyState)
            return isZh
                ? ("在线 " + formatUptime(uptimeSec) + " · 注意休息")
                : ("Up " + formatUptime(uptimeSec) + " · feeling sleepy")
        if (livePointer && livePointer.available)
            return isZh ? "追踪鼠标中 · 试试轻抚头顶、双击或戳我" : "Tracking cursor · pet, double-click, or poke me"
        return isZh ? "扒在 Dock 边陪你 · 支持 4 组件联动播报" : "Peeking on your Dock · reactive & linked"
    }

    function patchTimer(nextState) {
        if (!liveMode || !host || typeof host.patchSettings !== "function") return
        host.patchSettings({ timerState: nextState })
    }

    function selectSkin(id) {
        if (!liveMode || !host || typeof host.patchSettings !== "function") return
        host.patchSettings({ skin: id })
    }

    function toggleSource(key) {
        if (!liveMode || !host || typeof host.patchSettings !== "function") return
        const nextLink = Events.normalizeLinkConfig(root.linkConfig)
        nextLink[key].enabled = !nextLink[key].enabled
        host.patchSettings({ linkConfig: nextLink })
    }

    Timer {
        interval: 400
        repeat: true
        running: root.visible && root.timerPhase !== "idle"
        onTriggered: root.nowMs = Date.now()
    }

    implicitHeight: bodyCol.implicitHeight + 28

    Column {
        id: bodyCol
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 10

        // ── Header: Title + Sys Badge + Mute + Settings Gear ──────────────
        Item {
            width: parent.width
            height: 24

            Row {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.isZh ? "灵动小伴" : "Dock Buddy"
                    color: root.ink
                    font { pixelSize: 15; weight: Font.Bold }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: sysBadgeText.implicitWidth + 10
                    height: 18
                    radius: 9
                    color: root.hotState ? Qt.rgba(0.94, 0.27, 0.27, 0.20) : root.cardBg
                    Text {
                        id: sysBadgeText
                        anchors.centerIn: parent
                        text: root.tempC >= 0
                            ? ("CPU " + root.cpuPct + "% · " + root.tempC + "°C")
                            : ("CPU " + root.cpuPct + "%")
                        color: root.hotState ? "#ef4444" : root.subInk
                        font { pixelSize: 10; weight: Font.DemiBold }
                    }
                }
            }

            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 5

                // Mute / DND quick toggle
                Rectangle {
                    width: muteTxt.implicitWidth + 12
                    height: 22
                    radius: 11
                    color: root.muted ? Qt.rgba(0.96, 0.62, 0.04, 0.24) : root.cardBg
                    Text {
                        id: muteTxt
                        anchors.centerIn: parent
                        text: root.muted ? (root.isZh ? "静音中" : "Muted") : (root.isZh ? "播报" : "Alert")
                        color: root.muted ? "#f59e0b" : root.subInk
                        font { pixelSize: 10; weight: Font.DemiBold }
                    }
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.liveMode && root.host && typeof root.host.patchSettings === "function")
                                root.host.patchSettings({ muted: !root.muted })
                        }
                    }
                }

                // Settings Gear (opens focusable modal Settings.qml)
                Rectangle {
                    width: 22
                    height: 22
                    radius: 11
                    color: gearMouse.containsMouse ? Qt.alpha(root.accent, 0.22) : root.cardBg
                    Text {
                        anchors.centerIn: parent
                        text: "⚙"
                        color: root.ink
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: gearMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.liveMode && root.host && typeof root.host.openSettings === "function")
                                root.host.openSettings()
                        }
                    }
                }
            }
        }

        // ── Live Status / Tip Row ─────────────────────────────────────────
        Rectangle {
            width: parent.width
            height: tipRow.implicitHeight + 14
            radius: 12
            color: root.cardBg

            Row {
                id: tipRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 8 }
                spacing: 8

                Text {
                    width: parent.width - tipBtn.width - 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.statusLine
                    color: root.subInk
                    font.pixelSize: 11
                    lineHeight: 1.25
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }

                Rectangle {
                    id: tipBtn
                    anchors.verticalCenter: parent.verticalCenter
                    width: tipBtnTxt.implicitWidth + 12
                    height: 22
                    radius: 11
                    color: Qt.alpha(root.accent, 0.16)
                    Text {
                        id: tipBtnTxt
                        anchors.centerIn: parent
                        text: root.isZh ? "换一句" : "Tip"
                        color: root.accent
                        font { pixelSize: 10; weight: Font.DemiBold }
                    }
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.liveMode && root.host && typeof root.host.patchSettings === "function")
                                root.host.patchSettings({ tipTriggerSeq: root.tipTriggerSeq + 1 })
                        }
                    }
                }
            }
        }

        // ── Eye-Care & Long-Break Rhythm Card ─────────────────────────────
        Rectangle {
            width: parent.width
            height: eyeCareCol.implicitHeight + 18
            radius: 14
            color: (root.breakDue || root.breakActive)
                ? Qt.alpha(root.phaseColor, 0.16)
                : root.cardBg

            Column {
                id: eyeCareCol
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
                spacing: 8

                Row {
                    width: parent.width
                    spacing: 8

                    Column {
                        width: parent.width - clockBadge.width - 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Row {
                            spacing: 6
                            Text {
                                text: root.isZh ? "护眼节律" : "Eye-Care Rhythm"
                                color: root.ink
                                font { pixelSize: 12; weight: Font.DemiBold }
                            }
                            Text {
                                visible: root.roundInfo.total > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.isZh
                                    ? ("第 " + root.roundInfo.currentRound + "/" + root.roundInfo.total + " 轮"
                                        + (root.roundInfo.nextIsLong ? " · 大休" : ""))
                                    : ("Round " + root.roundInfo.currentRound + "/" + root.roundInfo.total
                                        + (root.roundInfo.nextIsLong ? " · Long" : ""))
                                color: root.isLongBreak ? "#f59e0b" : root.subInk
                                font { pixelSize: 10; weight: Font.Medium }
                            }
                        }

                        Text {
                            text: {
                                if (root.timerPhase === "longBreak")
                                    return root.isZh ? "大休息进行中 · 起身活动" : "Long break · stretch away"
                                if (root.timerPhase === "shortBreak")
                                    return root.isZh ? "远眺倒计时 · 放松睫状肌" : "Short break · look away"
                                if (root.breakDue)
                                    return root.isLongBreak
                                        ? (root.isZh ? ("该大休息 " + root.timerConfig.longBreakMinutes + " 分钟啦") : ("Time for " + root.timerConfig.longBreakMinutes + "m long break"))
                                        : (root.isZh ? ("请远眺 " + root.timerConfig.shortBreakSeconds + " 秒") : ("Look away for " + root.timerConfig.shortBreakSeconds + "s"))
                                if (root.timerPhase === "snoozed")
                                    return root.isZh ? "已延后提醒" : "Snoozed"
                                if (root.timerPhase === "paused")
                                    return root.isZh ? "已暂停" : "Paused"
                                if (root.timerPhase === "focus")
                                    return root.isZh ? "专注用眼中" : "Focus active"
                                return root.isZh
                                    ? ("每 " + root.timerConfig.focusMinutes + "m 休 " + root.timerConfig.shortBreakSeconds + "s")
                                    : (root.timerConfig.focusMinutes + "m focus · " + root.timerConfig.shortBreakSeconds + "s rest")
                            }
                            color: (root.breakDue || root.breakActive) ? root.phaseColor : root.subInk
                            font { pixelSize: 11; weight: Font.Medium }
                        }
                    }

                    Text {
                        id: clockBadge
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.formatClock(root.remainingSeconds)
                        color: (root.breakDue || root.breakActive) ? root.phaseColor : root.ink
                        font { pixelSize: 16; weight: Font.Bold }
                    }
                }

                // State-aware action buttons
                Row {
                    width: parent.width
                    spacing: 6

                    // Primary button: Start / Start Break / Pause / Resume / Skip Break
                    Rectangle {
                        height: 26
                        radius: 13
                        width: (root.breakDue || root.timerPhase === "focus" || root.timerPhase === "snoozed" || root.timerPhase === "paused" || root.breakActive)
                            ? primaryTxt.implicitWidth + 18 : parent.width
                        color: (root.breakDue || root.breakActive) ? root.phaseColor : root.accent
                        Text {
                            id: primaryTxt
                            anchors.centerIn: parent
                            text: {
                                if (root.breakDue)
                                    return root.isLongBreak ? (root.isZh ? "开始大休" : "Long Break") : (root.isZh ? "开始远眺" : "Rest Now")
                                if (root.breakActive)
                                    return root.isZh ? "跳过本轮" : "Skip"
                                if (root.timerPhase === "paused")
                                    return root.isZh ? "继续" : "Resume"
                                if (root.timerPhase === "idle")
                                    return root.isZh ? "开始专注计时" : "Start Focus"
                                return root.isZh ? "暂停" : "Pause"
                            }
                            color: root.accentInk
                            font { pixelSize: 11; weight: Font.DemiBold }
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const t = Date.now()
                                root.nowMs = t
                                if (root.breakDue)
                                    root.patchTimer(TimerEngine.startBreak(root.timerConfig, root.timerState, t))
                                else if (root.breakActive)
                                    root.patchTimer(TimerEngine.skipBreak(root.timerConfig, root.timerState, t))
                                else if (root.timerPhase === "paused")
                                    root.patchTimer(TimerEngine.resume(root.timerConfig, root.timerState, t))
                                else if (root.timerPhase === "idle")
                                    root.patchTimer(TimerEngine.startFocus(root.timerConfig, root.timerState, t))
                                else
                                    root.patchTimer(TimerEngine.pause(root.timerConfig, root.timerState, t))
                            }
                        }
                    }

                    // Snooze button (when breakDue)
                    Rectangle {
                        visible: root.breakDue
                        height: 26
                        radius: 13
                        width: snoozeTxt.implicitWidth + 16
                        color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.12)
                        Text {
                            id: snoozeTxt
                            anchors.centerIn: parent
                            text: root.isZh ? ("延后 " + root.timerConfig.snoozeMinutes + "m") : ("+" + root.timerConfig.snoozeMinutes + "m")
                            color: root.ink
                            font { pixelSize: 11; weight: Font.Medium }
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const t = Date.now()
                                root.nowMs = t
                                root.patchTimer(TimerEngine.snooze(root.timerConfig, root.timerState, t))
                            }
                        }
                    }

                    // Skip button (when breakDue)
                    Rectangle {
                        visible: root.breakDue
                        height: 26
                        radius: 13
                        width: skipTxt.implicitWidth + 14
                        color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.12)
                        Text {
                            id: skipTxt
                            anchors.centerIn: parent
                            text: root.isZh ? "跳过" : "Skip"
                            color: root.ink
                            font { pixelSize: 11; weight: Font.Medium }
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const t = Date.now()
                                root.nowMs = t
                                root.patchTimer(TimerEngine.skipBreak(root.timerConfig, root.timerState, t))
                            }
                        }
                    }

                    // Stop / Reset button (whenever not idle)
                    Rectangle {
                        visible: root.timerPhase !== "idle"
                        height: 26
                        radius: 13
                        width: stopTxt.implicitWidth + 16
                        color: Qt.rgba(0.94, 0.27, 0.27, 0.18)
                        Text {
                            id: stopTxt
                            anchors.centerIn: parent
                            text: root.isZh ? "结束" : "Stop"
                            color: "#ef4444"
                            font { pixelSize: 11; weight: Font.DemiBold }
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.patchTimer(TimerEngine.reset(root.timerConfig))
                        }
                    }
                }
            }
        }

        // ── Character Skins ───────────────────────────────────────────────
        Column {
            width: parent.width
            spacing: 5

            Text {
                text: root.isZh ? "角色造型" : "Companion"
                color: root.subInk
                font { pixelSize: 11; weight: Font.DemiBold }
            }

            Row {
                width: parent.width
                spacing: 6

                Repeater {
                    model: [
                        { id: "cat", zh: "小黑猫", en: "Kitty" },
                        { id: "robot", zh: "机器人", en: "Bot" },
                        { id: "glasses", zh: "眼镜仔", en: "Specs" },
                        { id: "ghost", zh: "小幽灵", en: "Ghost" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool selected: root.skin === modelData.id
                        width: (parent.width - 18) / 4
                        height: 26
                        radius: 13
                        color: selected ? root.accent : root.cardBg
                        border.width: selected ? 1.5 : 1
                        border.color: selected
                            ? Qt.rgba(1, 1, 1, 0.45)
                            : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.10)

                        Text {
                            anchors.centerIn: parent
                            text: root.isZh ? modelData.zh : modelData.en
                            color: selected ? root.accentInk : root.ink
                            font { pixelSize: 11; weight: selected ? Font.Bold : Font.Medium }
                        }

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectSkin(modelData.id)
                        }
                    }
                }
            }
        }

        // ── Linked Dock Widget Sources ────────────────────────────────────
        Column {
            width: parent.width
            spacing: 5

            Text {
                text: root.isZh ? "联动组件播报" : "Linked Dock Sources"
                color: root.subInk
                font { pixelSize: 11; weight: Font.DemiBold }
            }

            Row {
                width: parent.width
                spacing: 6

                Repeater {
                    model: [
                        { key: "clock", zh: "时钟", en: "Clock" },
                        { key: "music", zh: "音乐", en: "Music" },
                        { key: "weather", zh: "天气", en: "Weather" },
                        { key: "system", zh: "系统", en: "System" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool on: Boolean(root.linkConfig[modelData.key]?.enabled)
                        width: (parent.width - 18) / 4
                        height: 24
                        radius: 12
                        color: on ? Qt.alpha(root.accent, 0.18) : root.cardBg
                        border.width: 1
                        border.color: on ? Qt.alpha(root.accent, 0.45) : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.08)

                        Text {
                            anchors.centerIn: parent
                            text: (on ? "● " : "○ ") + (root.isZh ? modelData.zh : modelData.en)
                            color: on ? root.ink : root.subInk
                            font { pixelSize: 10; weight: on ? Font.DemiBold : Font.Normal }
                        }

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleSource(modelData.key)
                        }
                    }
                }
            }
        }
    }
}
