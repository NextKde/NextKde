import QtQuick

// Brief, non-interactive feedback shared by Shell actions. Hosts include
// blurRegion in their window's blur union, just like other glass panels.
LiquidGlassPanel {
    id: root

    property string message: ""
    property string iconName: "feedback.success"
    property int timeout: 2600
    property bool shown: false
    // Epoch ms at which the hold would end if the pointer never entered.
    // Hovering stops the timer; leaving restarts it with what is left, so the
    // toast never restarts its full timeout after a pause.
    property real dismissAt: 0

    function show(text, icon) {
        message = text
        iconName = icon || "feedback.success"
        shown = true
        dismissAt = Date.now() + timeout
        hold.interval = timeout
        // Re-showing while hovered stays paused; the new deadline is what the
        // later leave resumes from.
        if (!hover.hovered)
            hold.restart()
    }
    function dismiss() {
        hold.stop()
        shown = false
    }

    implicitWidth: content.implicitWidth + 28
    implicitHeight: 36
    width: implicitWidth
    height: implicitHeight
    radius: height / 2
    material: "regular"
    scrimEnabled: AppearanceTokens.surface.usesBackdrop
    scrimLevel: "readable"
    useKwinEffect: AppearanceTokens.surface.usesKwinBlur
    fallbackEnabled: AppearanceTokens.surface.paintInQml
    blurAnchor: root
    // Hover must reach the surface for the pause, but the toast still takes no
    // clicks and no focus: a HoverHandler observes the pointer passively.
    enabled: shown
    visible: opacity > 0
    opacity: shown ? 1 : 0
    scale: shown ? 1 : 0.96
    Accessible.name: message
    Behavior on opacity { NumberAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }
    Behavior on scale { NumberAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 7
        BundledIcon {
            anchors.verticalCenter: parent.verticalCenter
            name: root.iconName
            size: 15
            color: root.foregroundColor
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.message
            color: root.foregroundColor
            font.pixelSize: AppearanceTokens.typography.px(12)
            font.weight: Font.Medium
            textFormat: Text.PlainText
        }
    }
    HoverHandler {
        id: hover
        onHoveredChanged: {
            if (hovered) {
                hold.stop()
            } else if (root.shown) {
                const left = Math.max(1, root.dismissAt - Date.now())
                root.dismissAt = Date.now() + left
                hold.interval = left
                hold.restart()
            }
        }
    }
    Timer {
        id: hold
        interval: root.timeout
        onTriggered: root.shown = false
    }
}
