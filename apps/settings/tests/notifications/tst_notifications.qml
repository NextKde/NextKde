import QtQuick
import QtTest
import "../../pages" as Settings
Item {
    width: 700; height: 950
    QtObject {
        id: testTheme
        property color primaryText: "#111111"
        property color secondaryText: "#777777"
        property color card: "white"
        property color accent: "#0a84ff"
        property color divider: "#cccccc"
        property color separator: "#eeeeee"
    }
    QtObject {
        id: fakeBridge
        property string lastError: ""
        property string request: ""
        property var soundRequests: []
        signal notificationSnapshotChanged(var snapshot)
        function notificationSnapshot() { request = "snapshot" }
        function setNotificationPreference(key, value) { request = key + ":" + value }
        function setNotificationBlocked(key, value) { request = key + ":" + value }
        function importNotificationSound(fileUrl) { soundRequests = soundRequests.concat(["import:" + String(fileUrl)]) }
        function clearNotificationSound() { soundRequests = soundRequests.concat(["clear"]) }
        function setNotificationSoundVolume(volume) { soundRequests = soundRequests.concat(["volume:" + Number(volume).toFixed(2)]) }
        function previewNotificationSound() { soundRequests = soundRequests.concat(["preview"]) }
    }
    Settings.NotificationsSettingsPage { id: page; width: 700; theme: testTheme; bridge: fakeBridge }
    TestCase {
        name: "NotificationsSettings"
        when: windowShown
        function test_page() {
            compare(fakeBridge.request, "snapshot")
            fakeBridge.notificationSnapshotChanged({ready: true, bannersEnabled: true, showNotificationBadges: true,
                sources: [{key: "desktop:mail", appName: "邮件"}], blockedKeys: []})
            verify(page.ready)
            compare(page.applications.length, 1)
            const soundToggle = findChild(page, "notification-soundEnabled-switch")
            verify(soundToggle !== null)
            verify(!soundToggle.checked) // Older snapshots have no sound preference.
            page.setPreference("soundEnabled", true)
            compare(fakeBridge.request, "soundEnabled:true")
            fakeBridge.notificationSnapshotChanged({ready: true, soundEnabled: true, sources: [], blockedKeys: []})
            verify(soundToggle.checked)
            page.setPreference("showNotificationBadges", false)
            compare(fakeBridge.request, "showNotificationBadges:false")
            verify(page.pending)
            fakeBridge.lastError = "断开连接"
            fakeBridge.notificationSnapshotChanged({})
            verify(!page.pending)
            compare(page.errorText, "断开连接")
            fakeBridge.lastError = ""
            fakeBridge.notificationSnapshotChanged({ready:true, sources:[], blockedKeys:[], saveError:"保存失败"})
            compare(page.errorText, "保存失败")
            page.appFilter = "邮件"
            compare(page.applications.length, 0)

            const customItem = findChild(page, "notification-customSound-item")
            const previewBtn = findChild(page, "notification-previewSound-button")
            const uploadBtn = findChild(page, "notification-uploadSound-button")
            const resetBtn = findChild(page, "notification-resetSound-button")
            const volumeSlider = findChild(page, "notification-soundVolume-slider")
            verify(customItem !== null && previewBtn !== null && uploadBtn !== null && resetBtn !== null && volumeSlider !== null)
            verify(!resetBtn.visible)

            page.previewSound()
            page.importSound("file:///tmp/my-tone.wav")
            compare(fakeBridge.soundRequests[0], "preview")
            compare(fakeBridge.soundRequests[1], "import:file:///tmp/my-tone.wav")
            fakeBridge.notificationSnapshotChanged({
                ready: true, soundEnabled: true,
                customSoundPath: "/home/user/.local/share/kos/notification-sounds/custom-abc.wav",
                customSoundName: "my-tone.wav", soundVolume: 0.45,
                sources: [], blockedKeys: []
            })
            verify(page.hasCustomSound)
            verify(resetBtn.visible)
            verify(customItem.description.indexOf("my-tone.wav") >= 0)
            verify(Math.abs(page.effectiveVolume - 0.45) < 0.01)

            page.commitSoundVolume(0.85)
            compare(fakeBridge.soundRequests[2], "volume:0.85")
            fakeBridge.notificationSnapshotChanged({
                ready: true, soundEnabled: true,
                customSoundPath: "/home/user/.local/share/kos/notification-sounds/custom-abc.wav",
                customSoundName: "my-tone.wav", soundVolume: 0.85,
                sources: [], blockedKeys: []
            })
            page.resetSound()
            compare(fakeBridge.soundRequests[3], "clear")
        }
    }
}
