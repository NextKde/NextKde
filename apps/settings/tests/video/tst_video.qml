import QtQuick
import QtTest
import "../.." as Settings
TestCase {
    name: "VideoWallpaperSettings"
    when: windowShown
    QtObject {
        id: videoBridge
        property string wallpaperOutput: "DP-1"
        property var lastUpdate: []
        signal wallpaperVideoSnapshotChanged(var state)
        signal wallpaperVideoError(string output, string message)
        function chooseWallpaperVideo(path) {}
        function wallpaperVideoSnapshot() {}
        function updateWallpaperVideo(paused, muted, fill) { lastUpdate = [wallpaperOutput, paused, muted, fill] }
        function stopWallpaperVideo() {}
    }
    Component {
        id: component
        Settings.WallpaperSettingsPage {
            width: 780
            bridge: videoBridge
            colors: ({card:"#222222", primaryText:"#ffffff", secondaryText:"#aaaaaa", tertiaryText:"#888888", accent:"#4488ff", divider:"#555555", separator:"#444444", dark:true})
        }
    }
    function init() { videoBridge.wallpaperOutput = "DP-1"; videoBridge.lastUpdate = [] }
    function test_typeMenuSelectsVideo() {
        const page = createTemporaryObject(component, this)
        const menu = findChild(page, "wallpaperTypeMenu")
        compare(menu.model[4], "视频")
        page.chooseCategory(4)
        compare(page.galleryCategory, "videos")
        compare(menu.currentIndex, 4)
        compare(page.galleryItems.length, 0)
    }
    function test_pauseTargetsSelectedOutput() {
        const page = createTemporaryObject(component, this)
        verify(page)
        videoBridge.wallpaperVideoSnapshotChanged({outputName:"DP-1", active:true, video:"file:///tmp/video.mp4", paused:false, muted:true, fillMode:2})
        findChild(page, "videoPlaybackButton").clicked()
        compare(videoBridge.lastUpdate.join(","), "DP-1,true,true,2")
        verify(page.videoBusy)
    }
    function test_lateReplyCannotOverwriteOtherScreen() {
        const page = createTemporaryObject(component, this)
        videoBridge.wallpaperOutput = "HDMI-A-1"
        videoBridge.wallpaperVideoSnapshotChanged({outputName:"DP-1", active:true, video:"old.mp4", paused:false, muted:true, fillMode:2})
        compare(page.videoState.active, false)
        videoBridge.wallpaperVideoSnapshotChanged({outputName:"HDMI-A-1", active:true, video:"new.mp4", paused:true, muted:true, fillMode:1})
        compare(page.videoState.video, "new.mp4")
        findChild(page, "videoPlaybackButton").clicked()
        compare(videoBridge.lastUpdate.join(","), "HDMI-A-1,false,true,1")
    }
    function test_errorClearsBusyAndIsOutputScoped() {
        const page = createTemporaryObject(component, this)
        page.videoBusy = true
        videoBridge.wallpaperVideoError("HDMI-A-1", "stale")
        verify(page.videoBusy)
        videoBridge.wallpaperVideoError("DP-1", "文件不可读取")
        compare(page.videoBusy, false)
        compare(page.videoError, "文件不可读取")
    }
}
