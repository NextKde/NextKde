import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import "../../../Kos/Ui"

// Lightweight, non-focus-stealing callout bubble anchored above/beside a Dock
// widget card. Supports two styles:
//   - "alert": structured card for system/weather/calendar/eye-care notifications
//   - "speech": cute comic pet speech bubble with tail pointing at the companion
// Uses a fixed reserved Wayland surface height with an input Region matching
// the visible card so dynamic message heights never stall compositor frames.
AnimatedPopupWindow {
    id: callout

    property Item anchorItem: null
    property string dockEdge: "bottom" // "bottom" | "left" | "right"
    property string cardId: ""
    property string calloutStyle: "alert" // "alert" | "speech"
    property real tailRatio: 0.24
    property string titleText: ""
    property string messageText: ""
    property string category: ""
    property string badgeText: ""
    property string tone: "accent" // "neutral" | "accent" | "positive" | "warning" | "easter"
    property int durationMs: 6000
    property bool sticky: false
    property var actions: []

    onToneChanged: if (isSpeech) speechTailCanvas.requestPaint()

    readonly property bool isSpeech: calloutStyle === "speech"
    readonly property bool pointerInside: isSpeech ? speechHover.hovered : calloutHover.hovered
    readonly property int fixedWidth: 316
    readonly property int maxCardHeight: 204
    readonly property int reservedHeight: 216
    readonly property int clampedHeight: Math.round(
        Math.max(66, Math.min(maxCardHeight, contentCol.implicitHeight + 24)))
    readonly property color fgCol: ThemeService.foregroundColor
    readonly property color subFgCol: Qt.rgba(fgCol.r, fgCol.g, fgCol.b, 0.76)
    readonly property color toneCol: {
        if (tone === "positive") return "#10b981"
        if (tone === "warning") return "#f59e0b"
        if (tone === "easter") return "#fbbf24"
        if (tone === "neutral") return Qt.rgba(fgCol.r, fgCol.g, fgCol.b, 0.45)
        return AppearanceTokens.isMaterial
            ? (WidgetHostService.widgetAppearance?.palette?.primary ?? "#2563eb")
            : "#0a84ff"
    }

    property real _dismissAtMs: 0

    function showPayload(payload) {
        if (!payload || typeof payload !== "object") return
        cardId = String(payload.cardId ?? "")
        calloutStyle = payload.style === "speech" ? "speech" : "alert"
        const rawTail = Number(payload.tailRatio)
        tailRatio = Number.isFinite(rawTail) ? Math.max(0.12, Math.min(0.88, rawTail)) : 0.24
        titleText = String(payload.title ?? "")
        messageText = String(payload.message ?? "")
        category = String(payload.category ?? "")
        badgeText = String(payload.badgeText ?? "")
        tone = String(payload.tone ?? "accent")
        sticky = Boolean(payload.sticky)
        durationMs = Math.max(1500, Math.min(60000, Number(payload.durationMs ?? 6000)))
        actions = Array.isArray(payload.actions) ? payload.actions : []

        const holdMs = sticky ? Math.max(durationMs, 45000) : durationMs
        _dismissAtMs = Date.now() + holdMs
        autoDismissTimer.interval = holdMs
        show()
        if (isSpeech)
            speechTailCanvas.requestPaint()
        if (!pointerInside)
            autoDismissTimer.restart()
        else
            autoDismissTimer.stop()
    }

    function requestClose() {
        autoDismissTimer.stop()
        hide()
    }

    motionOrigin: dockEdge === "bottom"
        ? Item.Bottom : (dockEdge === "left" ? Item.Left : Item.Right)
    openDuration: DockAnimation.infoPopupEntranceDuration
    implicitWidth: fixedWidth
    implicitHeight: reservedHeight
    color: "transparent"
    grabFocus: false
    mask: callout.interactive ? panelInputRegion : panelEmptyRegion
    Region { id: panelInputRegion; item: callout.isSpeech ? speechWrap : panel }
    Region { id: panelEmptyRegion }
    BackgroundEffect.blurRegion: callout.visible && callout.revealProgress > 0
        && AppearanceTokens.surface.usesKwinBlur
        ? (callout.isSpeech ? speechSurface.blurRegion : surface.blurRegion)
        : null

    PopupAnchorBinding { popupAnchor: callout.anchor; sourceItem: callout.anchorItem }

    anchor {
        edges: callout.dockEdge === "bottom" ? Edges.Top
            : (callout.dockEdge === "left" ? Edges.Right : Edges.Left)
        gravity: callout.dockEdge === "bottom" ? Edges.Top
            : (callout.dockEdge === "left" ? Edges.Right : Edges.Left)
        margins.top: callout.dockEdge === "bottom" ? (callout.isSpeech ? -4 : -10) : 0
        margins.right: callout.dockEdge === "left" ? (callout.isSpeech ? -4 : -10) : 0
        margins.left: callout.dockEdge === "right" ? (callout.isSpeech ? -4 : -10) : 0
    }

    onPointerInsideChanged: {
        if (!requestedOpen) return
        if (pointerInside) {
            autoDismissTimer.stop()
        } else {
            const left = Math.max(1200, Math.round(_dismissAtMs - Date.now()))
            autoDismissTimer.interval = left
            autoDismissTimer.restart()
        }
    }

    Timer {
        id: autoDismissTimer
        repeat: false
        onTriggered: {
            if (!callout.pointerInside)
                callout.hide()
        }
    }

    // ── Style 1: Structured Alert Callout ──────────────────────────────────
    Item {
        id: panel
        visible: !callout.isSpeech
        anchors {
            left: parent.left
            right: parent.right
            bottom: callout.dockEdge === "bottom" ? parent.bottom : undefined
            verticalCenter: callout.dockEdge === "bottom" ? undefined : parent.verticalCenter
        }
        height: callout.clampedHeight
        transformOrigin: callout.motionOrigin

        LiquidGlassPanel {
            id: surface
            anchors.fill: parent
            radius: 18
            cornerExponent: AppearanceTokens.shape.cornerExponent
            baseColor: ThemeService.backgroundColor
            surfaceOpacity: 1.0
            tonalOpacity: AppearanceTokens.isMaterial ? 0.94 : -1
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: "readable"

            Rectangle {
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: 10 }
                width: 3.5
                radius: 2
                color: callout.toneCol
            }

            Column {
                id: contentCol
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    leftMargin: 20
                    rightMargin: 12
                    topMargin: 11
                }
                spacing: 6

                Row {
                    width: parent.width
                    spacing: 6

                    Rectangle {
                        visible: callout.badgeText.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: badgeLbl.implicitWidth + 10
                        height: 17
                        radius: 8.5
                        color: Qt.alpha(callout.toneCol, 0.22)
                        Text {
                            id: badgeLbl
                            anchors.centerIn: parent
                            text: callout.badgeText
                            color: callout.toneCol
                            font { pixelSize: AppearanceTokens.typography.px(10); weight: Font.Bold }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                            - (callout.badgeText.length > 0 ? (badgeLbl.implicitWidth + 16) : 0)
                            - closeBtn.width - 6
                        text: callout.titleText
                        color: callout.fgCol
                        elide: Text.ElideRight
                        font { pixelSize: AppearanceTokens.typography.px(13); weight: Font.Bold }
                    }

                    Rectangle {
                        id: closeBtn
                        anchors.verticalCenter: parent.verticalCenter
                        width: 20
                        height: 20
                        radius: 10
                        color: closeMouse.containsMouse
                            ? Qt.rgba(callout.fgCol.r, callout.fgCol.g, callout.fgCol.b, 0.16)
                            : Qt.rgba(callout.fgCol.r, callout.fgCol.g, callout.fgCol.b, 0.07)
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: callout.subFgCol
                            font { pixelSize: 13; weight: Font.Bold }
                        }
                        MouseArea {
                            id: closeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: callout.requestClose()
                        }
                    }
                }

                Text {
                    visible: callout.messageText.length > 0
                    width: parent.width
                    text: callout.messageText
                    color: callout.subFgCol
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    lineHeight: 1.25
                    font.pixelSize: AppearanceTokens.typography.px(12)
                }

                Flow {
                    visible: callout.actions && callout.actions.length > 0
                    width: parent.width
                    spacing: 6

                    Repeater {
                        model: callout.actions
                        delegate: Rectangle {
                            required property var modelData
                            readonly property string aTone: String(modelData.tone ?? "neutral")
                            readonly property bool isColored: aTone === "accent" || aTone === "positive" || aTone === "warning"
                            readonly property color bgColor: {
                                if (aTone === "positive") return "#10b981"
                                if (aTone === "warning") return "#f59e0b"
                                if (aTone === "accent") return callout.toneCol
                                return Qt.rgba(callout.fgCol.r, callout.fgCol.g, callout.fgCol.b,
                                    actionMouse.containsMouse ? 0.20 : 0.12)
                            }
                            width: Math.min(parent.width, actionLabel.implicitWidth + 18)
                            height: 24
                            radius: 12
                            color: bgColor

                            Text {
                                id: actionLabel
                                anchors.centerIn: parent
                                text: String(modelData.label ?? "")
                                color: isColored ? "#ffffff" : callout.fgCol
                                font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold }
                            }

                            MouseArea {
                                id: actionMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const id = String(modelData.id ?? "")
                                    const keep = Boolean(modelData.keepOpen)
                                    WidgetHostService.triggerCalloutAction(callout.cardId, id)
                                    if (!keep)
                                        callout.requestClose()
                                }
                            }
                        }
                    }
                }
            }

            HoverHandler {
                id: calloutHover
            }
        }
    }

    // ── Style 2: Cute Comic Pet Speech Bubble ──────────────────────────────
    Item {
        id: speechWrap
        visible: callout.isSpeech

        readonly property bool bottomDock: callout.dockEdge === "bottom"
        readonly property bool hasHeader: callout.badgeText.length > 0 || callout.titleText.length > 0
        readonly property var speechActions: {
            const raw = callout.actions
            if (!Array.isArray(raw) || raw.length === 0) return []
            const out = []
            for (let i = 0; i < raw.length; ++i) {
                const act = raw[i]
                if (act && String(act.id ?? "") !== "dismiss")
                    out.push(act)
            }
            return out
        }
        readonly property color speechBorderCol: {
            if (callout.tone === "easter") return Qt.rgba(0.98, 0.75, 0.24, 0.62)
            if (callout.tone === "warning") return Qt.rgba(0.96, 0.62, 0.04, 0.56)
            if (callout.tone === "positive") return Qt.rgba(0.06, 0.73, 0.51, 0.48)
            if (callout.tone === "accent") return Qt.alpha(callout.toneCol, 0.46)
            return Qt.rgba(callout.fgCol.r, callout.fgCol.g, callout.fgCol.b, 0.14)
        }

        TextMetrics {
            id: speechTextMetrics
            font: speechText.font
            text: callout.messageText
        }
        TextMetrics {
            id: speechBadgeMetrics
            font { pixelSize: AppearanceTokens.typography.px(10); weight: Font.Bold }
            text: callout.badgeText
        }
        TextMetrics {
            id: speechTitleMetrics
            font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold }
            text: callout.titleText
        }

        readonly property int bubbleWidth: (hasHeader || speechActions.length > 0)
            ? Math.round(Math.max(188, Math.min(298, Math.max(
                speechTextMetrics.advanceWidth,
                speechBadgeMetrics.advanceWidth + speechTitleMetrics.advanceWidth + 24,
                speechActions.length > 0 ? 196 : 0
            ) + 36)))
            : Math.round(Math.max(118, Math.min(288, speechTextMetrics.advanceWidth + 36)))
        readonly property int bubbleHeight: Math.round(Math.max(42, Math.min(188, speechCol.implicitHeight + 22)))

        anchors {
            bottom: bottomDock ? parent.bottom : undefined
            horizontalCenter: bottomDock ? parent.horizontalCenter : undefined
            verticalCenter: bottomDock ? undefined : parent.verticalCenter
            left: callout.dockEdge === "left" ? parent.left : undefined
            right: callout.dockEdge === "right" ? parent.right : undefined
        }
        width: bottomDock ? bubbleWidth : (bubbleWidth + 9)
        height: bottomDock ? (bubbleHeight + 9) : bubbleHeight
        transformOrigin: callout.motionOrigin

        Item {
            id: speechBubble
            width: speechWrap.bubbleWidth
            height: speechWrap.bubbleHeight
            x: callout.dockEdge === "left" ? 9 : 0
            y: 0

            LiquidGlassPanel {
                id: speechSurface
                anchors.fill: parent
                radius: 18
                cornerExponent: AppearanceTokens.shape.cornerExponent
                baseColor: ThemeService.backgroundColor
                surfaceOpacity: 1.0
                tonalOpacity: AppearanceTokens.isMaterial ? 0.94 : -1
                scrimEnabled: AppearanceTokens.surface.usesBackdrop
                scrimLevel: "readable"

                Rectangle {
                    anchors.fill: parent
                    radius: 18
                    color: "transparent"
                    border.width: callout.tone === "neutral" ? 1 : 1.3
                    border.color: speechWrap.speechBorderCol
                }

                MouseArea {
                    z: 1
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: callout.requestClose()
                }

                Column {
                    id: speechCol
                    z: 2
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        leftMargin: 16
                        rightMargin: 16
                    }
                    spacing: 7

                    Row {
                        visible: speechWrap.hasHeader
                        width: parent.width
                        spacing: 6

                        Rectangle {
                            id: speechBadgeBox
                            visible: callout.badgeText.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: speechBadgeLbl.implicitWidth + 10
                            height: 17
                            radius: 8.5
                            color: Qt.alpha(callout.toneCol, 0.20)
                            Text {
                                id: speechBadgeLbl
                                anchors.centerIn: parent
                                text: callout.badgeText
                                color: callout.toneCol
                                font { pixelSize: AppearanceTokens.typography.px(10); weight: Font.Bold }
                            }
                        }

                        Text {
                            visible: callout.titleText.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - (callout.badgeText.length > 0 ? (speechBadgeBox.width + 6) : 0)
                            text: callout.titleText
                            color: callout.subFgCol
                            elide: Text.ElideRight
                            font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold }
                        }
                    }

                    Text {
                        id: speechText
                        width: parent.width
                        text: callout.messageText
                        color: callout.fgCol
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        maximumLineCount: 4
                        elide: Text.ElideRight
                        lineHeight: 1.36
                        font { pixelSize: AppearanceTokens.typography.px(14); weight: Font.Medium }
                    }

                    Flow {
                        visible: speechWrap.speechActions.length > 0
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: speechWrap.speechActions
                            delegate: Rectangle {
                                required property var modelData
                                readonly property string aTone: String(modelData.tone ?? "neutral")
                                readonly property bool isColored: aTone === "accent" || aTone === "positive" || aTone === "warning"
                                readonly property color bgColor: {
                                    if (aTone === "positive") return "#10b981"
                                    if (aTone === "warning") return "#f59e0b"
                                    if (aTone === "accent") return callout.toneCol
                                    return Qt.rgba(callout.fgCol.r, callout.fgCol.g, callout.fgCol.b,
                                        speechActMouse.containsMouse ? 0.20 : 0.12)
                                }
                                width: Math.min(parent.width, speechActLbl.implicitWidth + 16)
                                height: 22
                                radius: 11
                                color: bgColor

                                Text {
                                    id: speechActLbl
                                    anchors.centerIn: parent
                                    text: String(modelData.label ?? "")
                                    color: isColored ? "#ffffff" : callout.fgCol
                                    font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold }
                                }

                                MouseArea {
                                    id: speechActMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const id = String(modelData.id ?? "")
                                        const keep = Boolean(modelData.keepOpen)
                                        WidgetHostService.triggerCalloutAction(callout.cardId, id)
                                        if (!keep)
                                            callout.requestClose()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Canvas {
            id: speechTailCanvas
            width: speechWrap.bottomDock ? 18 : 9
            height: speechWrap.bottomDock ? 9 : 16
            x: speechWrap.bottomDock
                ? Math.max(18, Math.min(speechBubble.width - 36, Math.round(speechBubble.width * callout.tailRatio) - 9))
                : (callout.dockEdge === "left" ? 0 : speechBubble.width - 1)
            y: speechWrap.bottomDock
                ? (speechBubble.height - 1)
                : Math.round((speechBubble.height - height) * 0.5)

            onVisibleChanged: if (visible) requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            Component.onCompleted: requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const bg = ThemeService.backgroundColor
                const fillStr = AppearanceTokens.isDarkTheme
                    ? Qt.rgba(bg.r, bg.g, bg.b, 0.86).toString()
                    : Qt.rgba(bg.r, bg.g, bg.b, 0.90).toString()
                const strokeStr = speechWrap.speechBorderCol.toString()

                ctx.fillStyle = fillStr
                ctx.strokeStyle = strokeStr
                ctx.lineWidth = 1.1
                ctx.lineJoin = "round"
                ctx.beginPath()
                if (speechWrap.bottomDock) {
                    ctx.moveTo(1, 0)
                    ctx.lineTo(width * 0.5, height - 1)
                    ctx.lineTo(width - 1, 0)
                    ctx.closePath()
                    ctx.fill()
                    ctx.beginPath()
                    ctx.moveTo(1, 0)
                    ctx.lineTo(width * 0.5, height - 1)
                    ctx.lineTo(width - 1, 0)
                    ctx.stroke()
                } else if (callout.dockEdge === "left") {
                    ctx.moveTo(width, 1)
                    ctx.lineTo(1, height * 0.5)
                    ctx.lineTo(width, height - 1)
                    ctx.closePath()
                    ctx.fill()
                    ctx.beginPath()
                    ctx.moveTo(width, 1)
                    ctx.lineTo(1, height * 0.5)
                    ctx.lineTo(width, height - 1)
                    ctx.stroke()
                } else {
                    ctx.moveTo(0, 1)
                    ctx.lineTo(width - 1, height * 0.5)
                    ctx.lineTo(0, height - 1)
                    ctx.closePath()
                    ctx.fill()
                    ctx.beginPath()
                    ctx.moveTo(0, 1)
                    ctx.lineTo(width - 1, height * 0.5)
                    ctx.lineTo(0, height - 1)
                    ctx.stroke()
                }
            }
        }

        HoverHandler {
            id: speechHover
        }
    }
}
