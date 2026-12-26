import QtQuick
import Quickshell

PopupWindow {
    id: popup

    property bool requestedOpen: false
    property bool animationEnabled: true
    property int openDuration: AppearanceTokens.motion.popupOpenDuration
    property int closeDuration: AppearanceTokens.motion.popupCloseDuration
    property int motionOrigin: Item.Top
    readonly property real revealProgress: animationEnabled ? motion.progress : 1
    readonly property bool interactive: effectiveOpen
        && (!animationEnabled || motion.interactive)
    readonly property bool effectiveOpen: requestedOpen && ScreenLifecycle.outputAvailable

    // Do not tie `grabFocus` to `interactive`: Quickshell reads it once, while it
    // creates the window, and a value that turns true later never takes the
    // keyboard.
    visible: motion.mapped
    contentItem.opacity: revealProgress
    contentItem.scale: AppearanceTokens.motion.popupStartScale
        + (1 - AppearanceTokens.motion.popupStartScale) * (animationEnabled ? motion.geometryProgress : 1)
    contentItem.transformOrigin: motionOrigin
    contentItem.enabled: interactive
    mask: interactive ? null : emptyInputRegion

    function show() { requestedOpen = true }
    function hide() { requestedOpen = false }
    function setDockPopupVisible(shouldOpen) { requestedOpen = shouldOpen }
    function dismissDockPopupImmediately() {
        requestedOpen = false
        motion.reset()
    }

    onEffectiveOpenChanged: {
        if (effectiveOpen)
            motion.open()
        else if (!ScreenLifecycle.outputAvailable)
            motion.reset()
        else
            motion.close()
    }

    // The compositor took the window away, as it does for a press elsewhere.
    // There is nothing left to fade, and the next show() must map it again.
    onClosed: motion.reset()

    PopupMotion {
        id: motion
        openDuration: popup.animationEnabled ? popup.openDuration : 0
        closeDuration: popup.animationEnabled ? popup.closeDuration : 0
    }
    Region { id: emptyInputRegion }
}
