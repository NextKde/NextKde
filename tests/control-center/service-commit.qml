import QtQuick
import Quickshell
import qs.desktop.modules.bar
import "desktop/modules/bar/controlcenter" as Parts

// A slider must end up where it was let go, also when the output was muted or
// the change before it is still being applied, and go back when the change is
// refused.
ShellRoot {
    id: test
    property int step: 0
    property int ticks: 0
    property int settled: 0
    property real volumePreview: ControlCenterService.volumePercent
    property real brightnessPreview: ControlCenterService.brightnessPercent
    readonly property bool idle: !ControlCenterService.volumeChangeInProgress
        && !ControlCenterService.brightnessChangeInProgress
    function check(condition, message) {
        if (!condition)
            throw new Error(message)
    }
    function all(item, matches) {
        let found = matches(item) ? [item] : []
        for (const child of item.children || [])
            found = found.concat(all(child, matches))
        return found
    }
    function slider(item) { return all(item, child => child.commitRequested !== undefined)[0] }
    function move(control, value) {
        control.previewChanged(value)
        control.commitRequested(value)
    }

    // What ControlCenterPanel does with its two previews.
    Connections {
        target: ControlCenterService
        function onVolumePercentChanged() { test.volumePreview = ControlCenterService.volumePercent }
        function onBrightnessPercentChanged() { test.brightnessPreview = ControlCenterService.brightnessPercent }
    }
    FloatingWindow {
        visible: true
        implicitWidth: 940
        implicitHeight: 420
        Parts.SoundPage {
            id: soundPage; service: ControlCenterService; width: 296; height: 420
            volumePreview: test.volumePreview
            onVolumePreviewRequested: value => test.volumePreview = value
        }
        Parts.SoundCard {
            id: soundCard; service: ControlCenterService; x: 310; cardWidth: 296; cardHeight: 57
            volumePreview: test.volumePreview
            onVolumePreviewRequested: value => test.volumePreview = value
        }
        Parts.BrightnessCard {
            id: brightnessCard; service: ControlCenterService; x: 310; y: 70; cardWidth: 296; cardHeight: 57
            brightnessPreview: test.brightnessPreview
            onBrightnessPreviewRequested: value => test.brightnessPreview = value
        }
        Parts.BrightnessPage { id: brightnessPage; service: ControlCenterService; x: 620; width: 296; height: 280 }
    }
    Timer {
        interval: 50
        running: true
        repeat: true
        onTriggered: {
            try {
                if (++test.ticks > 400)
                    throw new Error("timeout at step " + test.step)
                // Leave time for the refresh that follows a change.
                test.settled = test.idle ? test.settled + 1 : 0
                if (test.settled < 6)
                    return
                const service = ControlCenterService
                switch (test.step) {
                case 0:
                    if (!service.audioAvailable || !service.brightnessDisplays.length)
                        return
                    check(service.audioMuted, "the output starts muted")
                    move(slider(soundPage), 0.7)
                    break
                case 1:
                    check(!service.audioMuted, "moving the slider unmutes")
                    check(service.volumePercent === 70 && test.volumePreview === 70,
                          "the volume chosen while muted is applied, got " + service.volumePercent)
                    move(slider(soundPage), 0.2)
                    move(slider(soundPage), 0.4)
                    move(slider(soundPage), 0.6)
                    move(slider(brightnessCard), 0.2)
                    move(slider(brightnessCard), 0.8)
                    break
                case 2:
                    check(service.volumePercent === 60 && test.volumePreview === 60,
                          "the last of several volumes is applied, got " + service.volumePercent)
                    check(service.brightnessPercent === 80 && test.brightnessPreview === 80,
                          "the last of several brightness values is applied, got " + service.brightnessPercent)
                    service.setMuted(true)
                    break
                case 3:
                    check(service.audioMuted, "muted again")
                    move(slider(soundCard), 0.5)
                    break
                case 4:
                    check(!service.audioMuted && service.volumePercent === 50, "the quick slider unmutes too")
                    move(slider(soundPage), 0.99)
                    move(all(brightnessPage, item => item.commitRequested !== undefined)[1], 0.9)
                    break
                case 5:
                    check(service.volumePercent === 50 && test.volumePreview === 50, "a refused volume goes back")
                    check(all(brightnessPage, item => item.preview !== undefined)[1].preview === 50,
                          "a refused brightness goes back")
                    move(slider(brightnessCard), 0.99)
                    break
                case 6:
                    check(service.brightnessPercent === 80 && test.brightnessPreview === 80,
                          "a refused brightness goes back on the quick slider")
                    console.log("CONTROL_CENTER_SERVICE_PASS sliders end where they are let go")
                    Qt.quit()
                    break
                }
                test.settled = 0
                test.step++
            } catch (error) {
                console.error("FAIL step=" + test.step + " " + error)
                Qt.quit()
            }
        }
    }
}
