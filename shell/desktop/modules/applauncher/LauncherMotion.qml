import QtQuick
import "../../../shared/qml/foundation" as Foundation

// Two entrance styles share the tile spread effect:
//   "slide"  - the whole panel rises from below while glass and content fade.
//   "spread" - the panel stays put and keeps the original tile/glass spread.
Item {
    id: motion
    property var motionPolicy: Foundation.AppTheme.motion
    property bool reduceMotion: Foundation.AppTheme.reduceMotion
    property string style: "slide"
    readonly property bool slide: style === "slide"
    readonly property bool animate: !reduceMotion
    required property Item target
    parent: target.parent
    property bool requestedOpen: false
    property bool mapped: false
    property bool settledOpen: false
    readonly property bool interactive: requestedOpen && settledOpen
    property real glassOpacity: 0
    property int pendingIcons: 0
    property bool changing: false
    property bool glassFinished: false
    readonly property real geometryProgress: geometry.value

    property Foundation.SpringMotion geometry: Foundation.SpringMotion {
        target: motion.requestedOpen ? 1 : 0
        response: 0.28
        enabled: motion.mapped && motion.animate && motion.slide
        // Retire the panel after the spring's binding evaluation completes;
        // unmapping here synchronously would snap that same spring mid-update.
        onAnimatingChanged: if (!animating) Qt.callLater(motion.finishIfSettled)
    }

    onAnimateChanged: {
        if (!animate && mapped) {
            glassFade.stop();
            glassOpacity = requestedOpen ? 1 : 0;
            glassFinished = true;
            finishIfSettled();
        }
    }

    function prepare() {
        changing = true;
        glassFade.stop();
        glassFinished = false;
        settledOpen = false;
    }

    function open() {
        prepare();
        mapped = true;
        requestedOpen = true;
        startGlassFade(1, motionPolicy.instant.duration, motion.motionPolicy.enterCurve);
        changing = false;
        finishIfSettled();
    }

    function close() {
        prepare();
        requestedOpen = false;
        if (mapped)
            startGlassFade(0, motionPolicy.slow.duration, motion.motionPolicy.enterCurve);
        else
            glassFinished = true;
        changing = false;
        finishIfSettled();
    }

    function startGlassFade(value, duration, curve) {
        if (!animate) {
            glassOpacity = value;
            glassFinished = true;
            return;
        }
        glassFade.from = glassOpacity;
        glassFade.to = value;
        glassFade.duration = Math.max(1, Math.round(duration * Math.abs(value - glassOpacity)));
        glassFade.easing.type = curve;
        glassFade.start();
    }

    function iconStarted() { pendingIcons += 1; }
    function iconFinished() {
        pendingIcons = Math.max(0, pendingIcons - 1);
        finishIfSettled();
    }
    function finishIfSettled() {
        if (changing || !glassFinished || pendingIcons !== 0
                || (animate && slide && geometry.animating))
            return;
        settledOpen = requestedOpen;
        if (!requestedOpen) mapped = false;
    }

    property NumberAnimation glassFade: NumberAnimation {
        target: motion
        property: "glassOpacity"
        onFinished: {
            motion.glassFinished = true;
            motion.finishIfSettled();
        }
    }
}
