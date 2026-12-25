import QtQuick
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter

// Top-most screen-center eye-care break overlay card (LookAway / Stretchly style).
// Hosted on KosFloatPanel (WlrLayer.Overlay) as a non-modal surface (modal: false)
// so it stays above fullscreen apps without stealing keyboard focus or blocking
// pointer input outside the card.
KosFloatPanel {
    id: root

    property string cardId: ""
    property string phase: "breakDue" // "breakDue" | "shortBreak" | "longBreak" | "done" | "preview"
    property bool isLong: false
    property real endMs: 0
    property real totalMs: 20000
    property int fallbackRemainingSec: 20
    property string badgeText: ""
    property string titleText: ""
    property string messageText: ""
    property string tone: "positive" // "neutral" | "accent" | "positive" | "warning"
    property int roundCompleted: 0
    property int roundTotal: 0
    property bool showNextTipButton: true
    property var actions: []

    property real nowMs: Date.now()
    property real pulsePhase: 0
    property bool _pendingOpenOnOutput: false
    property bool _activeSession: false
    readonly property bool pendingOpen: _pendingOpenOnOutput

    readonly property bool isZh: String(WidgetHostService.locale || "").toLowerCase().startsWith("zh")
    readonly property bool isCountingDown: phase === "shortBreak" || phase === "longBreak"
    readonly property color toneColor: {
        if (tone === "warning") return "#f59e0b"
        if (tone === "positive") return "#10b981"
        if (tone === "neutral") return root.contentSecondaryColor
        return AppearanceTokens.isMaterial
            ? (WidgetHostService.widgetAppearance?.palette?.primary ?? "#2563eb")
            : "#0a84ff"
    }

    readonly property int displayRemainingSec: {
        if (isCountingDown && endMs > 0)
            return Math.max(0, Math.ceil((endMs - nowMs) / 1000))
        return Math.max(0, fallbackRemainingSec)
    }

    // Strictly counts DOWN from 1.0 to 0.0 (tail shrinks counter-clockwise to 12 o'clock)
    readonly property real remainingRatio: {
        if (phase === "done") return 1.0
        if (!isCountingDown || endMs <= 0) return 1.0
        const denom = Math.max(1000, totalMs)
        return Math.max(0, Math.min(1, (endMs - nowMs) / denom))
    }

    function formatClock(sec) {
        const s = Math.max(0, Math.floor(sec))
        const mm = Math.floor(s / 60)
        const ss = s % 60
        return (mm < 10 ? "0" : "") + mm + ":" + (ss < 10 ? "0" : "") + ss
    }

    function dismissPayload() {
        _activeSession = false
        _pendingOpenOnOutput = false
        close()
    }

    function _flushPendingOpen() {
        if (!root._pendingOpenOnOutput) return
        if (!ScreenLifecycle.outputAvailable || !(root.targetScreen || ScreenLifecycle.activeScreen)) return
        root._pendingOpenOnOutput = false
        if (root.isCountingDown && root.endMs > 0 && Date.now() >= root.endMs) {
            root._activeSession = false
            return
        }
        if (!root.requestedOpen || !root.visible)
            root.open()
        ringCanvas.requestPaint()
    }

    function showPayload(payload) {
        if (!payload || typeof payload !== "object") return
        cardId = String(payload.cardId ?? "")
        phase = String(payload.phase ?? "breakDue")
        isLong = Boolean(payload.isLong)
        endMs = Number(payload.endMs ?? 0)
        totalMs = Math.max(1000, Number(payload.totalMs ?? 20000))
        fallbackRemainingSec = Math.max(0, Math.round(Number(payload.remainingSec ?? 0)))
        badgeText = String(payload.badgeText ?? "")
        titleText = String(payload.title ?? "")
        messageText = String(payload.message ?? "")
        tone = String(payload.tone ?? "positive")
        roundCompleted = Math.max(0, Math.round(Number(payload.roundCompleted ?? 0)))
        roundTotal = Math.max(0, Math.round(Number(payload.roundTotal ?? 0)))
        showNextTipButton = payload.showNextTipButton !== false
        actions = Array.isArray(payload.actions) ? payload.actions : []
        nowMs = Date.now()

        const autoCloseMs = Number(payload.autoCloseMs ?? 0)
        if (autoCloseMs > 0) {
            autoCloseTimer.interval = Math.max(400, Math.min(15000, Math.round(autoCloseMs)))
            autoCloseTimer.restart()
        } else {
            autoCloseTimer.stop()
        }

        root._activeSession = true
        const hasReadyOutput = ScreenLifecycle.outputAvailable
            && (root.targetScreen !== null || ScreenLifecycle.activeScreen !== null)
        if (!hasReadyOutput) {
            root._pendingOpenOnOutput = true
            return
        }

        root._pendingOpenOnOutput = false
        if (!requestedOpen || !visible)
            open()
        ringCanvas.requestPaint()
    }

    modal: false
    backdropMode: "none"
    dismissOnBackdrop: false
    contentPadding: 0
    radius: 32
    materialTone: "auto"

    onVisibleChanged: {
        if (!visible)
            autoCloseTimer.stop()
        else
            ringCanvas.requestPaint()
    }
    onRemainingRatioChanged: ringCanvas.requestPaint()
    onPulsePhaseChanged: if (phase === "breakDue" || phase === "preview") ringCanvas.requestPaint()
    onPhaseChanged: ringCanvas.requestPaint()
    onToneColorChanged: ringCanvas.requestPaint()

    Timer {
        interval: 120
        repeat: true
        running: root.visible && root.isCountingDown
        onTriggered: root.nowMs = Date.now()
    }

    Timer {
        interval: 55
        repeat: true
        running: root.visible && (root.phase === "breakDue" || root.phase === "preview")
        onTriggered: root.pulsePhase += 0.14
    }

    Connections {
        target: ScreenLifecycle
        function onOutputAvailableChanged() {
            if (!ScreenLifecycle.outputAvailable) {
                if (root._activeSession && (root.phase === "shortBreak" || root.phase === "longBreak" || root.phase === "breakDue"))
                    root._pendingOpenOnOutput = true
                if (root.visible || root.requestedOpen)
                    root.close()
                return
            }
            root._flushPendingOpen()
        }
        function onActiveScreenChanged() { root._flushPendingOpen() }
    }

    Timer {
        id: autoCloseTimer
        repeat: false
        onTriggered: root.dismissPayload()
    }

    Item {
        id: cardBody
        width: Math.min(500, Math.max(360, root.width - 64))
        height: contentCol.implicitHeight + 48

        Column {
            id: contentCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 24
            }
            spacing: 16

            // ── Top Bar: Phase Badge + Round Dots + Hide Button ───────────
            Item {
                width: parent.width
                height: 28

                Rectangle {
                    visible: root.badgeText.length > 0
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    width: badgeLbl.implicitWidth + 18
                    height: 24
                    radius: 12
                    color: Qt.alpha(root.toneColor, 0.20)
                    border.width: 1
                    border.color: Qt.alpha(root.toneColor, 0.40)

                    Text {
                        id: badgeLbl
                        anchors.centerIn: parent
                        text: root.badgeText
                        color: root.toneColor
                        font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.Bold }
                    }
                }

                Row {
                    visible: root.roundTotal > 0 && root.roundTotal <= 8
                    anchors { right: hideBtn.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 5
                    Repeater {
                        model: root.roundTotal
                        delegate: Rectangle {
                            required property int index
                            readonly property bool filled: index < root.roundCompleted
                            readonly property bool current: index === root.roundCompleted
                            width: 7
                            height: 7
                            radius: 3.5
                            color: filled ? root.toneColor
                                : (current ? Qt.alpha(root.toneColor, 0.55) : root.contentControlBorder)
                        }
                    }
                }

                Text {
                    visible: root.roundTotal > 8
                    anchors { right: hideBtn.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    text: (Math.min(root.roundTotal, root.roundCompleted + 1)) + "/" + root.roundTotal
                    color: root.contentSecondaryColor
                    font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold }
                }

                Rectangle {
                    id: hideBtn
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    width: 28
                    height: 28
                    radius: 14
                    color: hideMouse.containsMouse
                        ? Qt.rgba(root.contentForegroundColor.r, root.contentForegroundColor.g, root.contentForegroundColor.b, 0.18)
                        : root.contentControlFill

                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        color: root.contentSecondaryColor
                        font { pixelSize: 16; weight: Font.Bold }
                    }

                    MouseArea {
                        id: hideMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.cardId.length > 0)
                                WidgetHostService.triggerCalloutAction(root.cardId, "hide-overlay")
                            root.dismissPayload()
                        }
                    }
                }
            }

            // ── Large Counter-Clockwise Countdown Ring ────────────────────
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 144
                height: 144

                Canvas {
                    id: ringCanvas
                    anchors.fill: parent
                    onWidthChanged: requestPaint()
                    Component.onCompleted: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const cx = width / 2
                        const cy = height / 2
                        const r = Math.min(cx, cy) - 9
                        ctx.lineWidth = 8.5
                        ctx.lineCap = "round"

                        ctx.strokeStyle = Qt.rgba(
                            root.contentForegroundColor.r,
                            root.contentForegroundColor.g,
                            root.contentForegroundColor.b, 0.12).toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, 0, Math.PI * 2)
                        ctx.stroke()

                        if (root.phase === "breakDue" || root.phase === "preview") {
                            const pulse = 0.68 + 0.32 * Math.sin(root.pulsePhase)
                            ctx.strokeStyle = Qt.alpha(root.toneColor, pulse).toString()
                            ctx.beginPath()
                            ctx.arc(cx, cy, r, 0, Math.PI * 2)
                            ctx.stroke()
                        } else if (root.phase === "done") {
                            ctx.strokeStyle = "#10b981"
                            ctx.beginPath()
                            ctx.arc(cx, cy, r, 0, Math.PI * 2)
                            ctx.stroke()
                        } else if (root.remainingRatio > 0.002) {
                            ctx.strokeStyle = root.toneColor.toString()
                            ctx.beginPath()
                            ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * root.remainingRatio)
                            ctx.stroke()
                        }
                    }
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 2

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.phase === "done" ? "✓" : root.formatClock(root.displayRemainingSec)
                        color: root.phase === "done" ? "#10b981" : root.contentForegroundColor
                        font { pixelSize: root.phase === "done" ? 36 : 30; weight: Font.Bold }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: {
                            if (root.phase === "done") return root.isZh ? "休息完成" : "Done"
                            if (root.phase === "preview") return root.isZh ? "中央预览" : "Preview"
                            if (root.phase === "longBreak") return root.isZh ? "起身大休" : "Long Break"
                            if (root.phase === "shortBreak") return root.isZh ? "远眺放松" : "Look Away"
                            return root.isLong
                                ? (root.isZh ? "准备大休" : "Long Break Due")
                                : (root.isZh ? "准备远眺" : "Break Due")
                        }
                        color: root.toneColor
                        font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                    }
                }
            }

            // ── Title & Health / Exercise Tip ─────────────────────────────
            Column {
                width: parent.width
                spacing: 8

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.titleText
                    color: root.contentForegroundColor
                    wrapMode: Text.WordWrap
                    font { pixelSize: AppearanceTokens.typography.px(19); weight: Font.Bold }
                }

                Text {
                    visible: root.messageText.length > 0
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.messageText
                    color: root.contentSecondaryColor
                    wrapMode: Text.WordWrap
                    lineHeight: 1.42
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    font.pixelSize: AppearanceTokens.typography.px(14)
                }
            }

            // ── Optional "Another Tip" Pill ───────────────────────────────
            Rectangle {
                visible: root.showNextTipButton && root.phase !== "done"
                anchors.horizontalCenter: parent.horizontalCenter
                width: nextTipLbl.implicitWidth + 20
                height: 26
                radius: 13
                color: nextTipMouse.containsMouse
                    ? Qt.rgba(root.contentForegroundColor.r, root.contentForegroundColor.g, root.contentForegroundColor.b, 0.16)
                    : root.contentControlFill

                Text {
                    id: nextTipLbl
                    anchors.centerIn: parent
                    text: root.isZh ? "↻ 换一条护眼/活动提示" : "↻ Another tip"
                    color: root.contentSecondaryColor
                    font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.Medium }
                }

                MouseArea {
                    id: nextTipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.cardId.length > 0)
                            WidgetHostService.triggerCalloutAction(root.cardId, "next-tip")
                    }
                }
            }

            // ── Action Pill Buttons ───────────────────────────────────────
            Flow {
                visible: root.actions && root.actions.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 10

                Repeater {
                    model: root.actions
                    delegate: Rectangle {
                        required property var modelData
                        readonly property string aTone: String(modelData.tone ?? "neutral")
                        readonly property bool isColored: aTone === "accent" || aTone === "positive" || aTone === "warning"
                        readonly property color fillCol: {
                            if (aTone === "positive") return "#10b981"
                            if (aTone === "warning") return "#f59e0b"
                            if (aTone === "accent") return root.toneColor
                            return actionArea.containsMouse
                                ? Qt.rgba(root.contentForegroundColor.r, root.contentForegroundColor.g, root.contentForegroundColor.b, 0.18)
                                : root.contentControlFill
                        }
                        width: Math.max(96, actLbl.implicitWidth + 28)
                        height: 36
                        radius: 18
                        color: fillCol

                        Text {
                            id: actLbl
                            anchors.centerIn: parent
                            text: String(modelData.label ?? "")
                            color: isColored ? "#ffffff" : root.contentForegroundColor
                            font { pixelSize: AppearanceTokens.typography.px(13); weight: Font.DemiBold }
                        }

                        MouseArea {
                            id: actionArea
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const id = String(modelData.id ?? "")
                                const keep = Boolean(modelData.keepOpen)
                                WidgetHostService.triggerCalloutAction(root.cardId, id)
                                if (!keep)
                                    root.dismissPayload()
                            }
                        }
                    }
                }
            }
        }
    }
}
