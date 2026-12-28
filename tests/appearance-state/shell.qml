//@ pragma StateDir $BASE/quickshell/kos
import QtQuick
import Quickshell
import qs.desktop.modules.common

ShellRoot {
    id: test
    readonly property string mode: Quickshell.env("APPEARANCE_TEST")
    readonly property var profile: AppearanceConfigService

    readonly property bool blocked: mode === "invalid" || mode === "early"

    Timer {
        interval: 100
        running: test.mode === "early" || test.mode === "cold-start"
        onTriggered: {
            if (test.profile.ready)
                return test.fail("appearance read was not delayed")
            test.checkBlockedEdits()
            if (test.profile.updateWidgetStyle("glass"))
                return test.fail("accepted an edit before loading the profile")
        }
    }

    Timer {
        interval: 25
        running: true
        repeat: true
        onTriggered: {
            if (!test.profile.ready || (!test.blocked && !test.profile.textScaleReady))
                return
            stop()
            if (test.blocked) {
                if (test.profile.textScaleReady || test.profile.updateTextScale(1.25))
                    return test.fail("unreadable appearance profile became writable")
                test.checkBlockedEdits()
                // An unrelated edit must not trigger a write of defaults either.
                test.profile.updateWidgetStyle("color")
            } else if (test.mode === "cold-start") {
                if (test.profile.textScale !== 1)
                    return test.fail("first-run migration did not keep 100%")
            } else if (test.mode === "first") {
                if (!test.profile.updateTextScale(1.25))
                    return test.fail("first selection was rejected")
                // The first update must reach the transport before shutdown.
                test.done()
                return
            } else {
                if (test.profile.textScale !== 1.25)
                    return test.fail("a failed read replaced a confirmed value")
                if (test.mode === "burst" || test.mode === "late") {
                    const steps = [1.1, 0.9, 1.25, 1, 1.5]
                    for (let i = 0; i < 200; ++i)
                        test.profile.updateTextScale(steps[i % steps.length])
                } else if (test.mode === "return" || test.mode === "same") {
                    test.profile.updateTextScale(1.1)
                    // Another client can fetch a snapshot between these edits.
                    if (test.mode === "return") {
                        test.profile.updateTextScale(1.5)
                        test.profile.updateTextScale(1.1)
                    }
                    if (test.profile.updateTextScale(1.1))
                        return test.fail("accepted an unchanged scale")
                } else if (test.mode === "retry" || test.mode === "readonly") {
                    test.profile.updateTextScale(1.5)
                }
            }
            settle.start()
        }
    }

    // Space the choices across frames, well inside the normal
    // appearance save window. Only the first and last choices should be sent.
    Timer {
        id: choices
        readonly property var steps: [1.1, 0.9, 1.25, 1, 1.5]
        property int next: 0
        interval: 150
        repeat: true
        onTriggered: {
            if (!test.profile.updateTextScale(steps[next++]))
                return test.fail("rejected a distinct preset")
            if (next === steps.length) {
                stop()
                settle.start()
            }
        }
    }

    Timer {
        id: settle
        interval: test.mode === "readonly" ? 4800 : 1100
        onTriggered: {
            // Let startup work complete before timing a user-driven sequence.
            if (test.mode === "presets" && choices.next === 0)
                choices.start()
            else
                test.done()
        }
    }

    function checkBlockedEdits() {
        const style = profile.shellStyle
        const motion = profile.reduceMotion
        const blur = profile.globalBlurStrength
        profile.updateStartupMotion(!motion, 900)
        if (profile.updateShellStyle(style === "material" ? "macos" : "material")
                || profile.updateGlobalBlurStrength(blur > 0.5 ? 0 : 1)
                || profile.shellStyle !== style || profile.reduceMotion !== motion
                || profile.globalBlurStrength !== blur)
            fail("an unreadable profile accepted edits")
    }

    function fail(message) {
        console.warn("APPEARANCE_FAIL", message)
        Qt.quit()
    }

    function done() {
        console.warn("APPEARANCE_DONE", profile.textScale)
        Qt.quit()
    }
}
