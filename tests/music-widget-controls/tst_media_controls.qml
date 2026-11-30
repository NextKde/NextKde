import QtQuick
import QtTest
import "../../widgets/org.nextkde.widget.music/macos" as DesktopMusic
import "../../widgets/org.nextkde.widget.music/material" as MaterialMusic
import "../../widgets/org.nextkde.dock.music" as DockMusic
import "../../examples/widgets/org.nextkde.example.music" as ExampleMusic

Rectangle {
    id: harness
    // Qt Test's software capture clips to the item's logical size even when
    // the rendered content uses device pixels. Leave room for both scales.
    width: 500 * Screen.devicePixelRatio
    height: 420 * Screen.devicePixelRatio
    color: "#141824"
    property var media: ({})
    property var actions: []
    property var appearance: ({style:"macos", isDark:true,
        foreground:"#ffffff", locale:"zh-CN"})
    QtObject {
        id: fakeHost
        property bool isPreview: false
        property bool active: false
        property string orientation: "horizontal"
        property var media: harness.media
        function invokeAction(action, payload) {
            harness.actions = harness.actions.concat([action])
            return {ok:true}
        }
    }
    Component { id: desktop; DesktopMusic.Widget { host: fakeHost; appearance: harness.appearance } }
    Component { id: material; MaterialMusic.Widget { host: fakeHost; appearance: harness.appearance } }
    Component { id: dock; DockMusic.Widget { host: fakeHost; appearance: harness.appearance } }
    Component { id: popup; DockMusic.Popup { host: fakeHost; appearance: harness.appearance } }
    Component { id: cd; DesktopMusic.CdWidget { host: fakeHost; appearance: harness.appearance } }
    Component { id: materialCd; MaterialMusic.CdWidget { host: fakeHost; appearance: harness.appearance } }
    Component { id: cookie; MaterialMusic.CookieWidget { host: fakeHost; appearance: harness.appearance } }
    Component { id: clover; MaterialMusic.CloverWidget { host: fakeHost; appearance: harness.appearance } }
    Component { id: example; ExampleMusic.Widget { host: fakeHost; appearance: harness.appearance } }

    TestCase {
        name: "MusicWidgetControls"
        when: windowShown
        function init() {
            harness.appearance = {style:"macos",isDark:true,foreground:"#ffffff",locale:"zh-CN"}
            harness.media = {status:"ready",hasPlayer:true,playing:true,loading:false,
                title:"Test track",artist:"Artist",positionSeconds:42,lengthSeconds:180,
                canPrevious:true,canTogglePlayPause:true,canNext:true}
            harness.actions = []
        }
        function layouts() {
            return [
                {tag:"desktop-square", factory:desktop, size:[1,1], w:152, h:152, prefix:""},
                {tag:"desktop-wide", factory:desktop, size:[2,1], w:316, h:152, prefix:""},
                {tag:"desktop-tall", factory:desktop, size:[1,2], w:152, h:316, prefix:""},
                {tag:"desktop-large", factory:desktop, size:[2,2], w:316, h:316, prefix:""},
                {tag:"material-square", factory:material, size:[1,1], w:152, h:152, prefix:"compact-"},
                {tag:"material-wide", factory:material, size:[2,1], w:316, h:152, prefix:"wide-"},
                {tag:"dock", factory:dock, size:[4,1], w:220, h:44, prefix:""},
                {tag:"popup", factory:popup, size:[4,1], w:300, h:240, prefix:""},
                {tag:"material-cookie", factory:cookie, size:[1,1], w:152, h:152, prefix:"compact-"},
                {tag:"material-clover", factory:clover, size:[1,1], w:152, h:152, prefix:"compact-"},
                {tag:"cd-square", factory:cd, size:[1,1], w:152, h:152, prefix:"", hover:true},
                {tag:"cd-large", factory:cd, size:[2,2], w:316, h:316, prefix:"", hover:true},
                {tag:"material-cd-square", factory:materialCd, size:[1,1], w:152, h:152, prefix:"", hover:true},
                {tag:"material-cd-large", factory:materialCd, size:[2,2], w:316, h:316, prefix:"", hover:true},
                {tag:"example-square", factory:example, size:[1,1], w:152, h:152, prefix:""},
                {tag:"example-wide", factory:example, size:[2,1], w:316, h:152, prefix:""},
                {tag:"example-tall", factory:example, size:[1,2], w:152, h:316, prefix:""},
                {tag:"example-large", factory:example, size:[2,2], w:316, h:316, prefix:""}
            ]
        }
        function widget(data) {
            const item = createTemporaryObject(data.factory, harness,
                {x:20,y:20,width:data.w,height:data.h,widgetSize:data.size})
            verify(item !== null)
            if (data.hover) {
                mouseMove(item, item.width / 2, item.height / 2)
                wait(180)
            }
            return item
        }
        function button(item, data, action) {
            const control = findChild(item, data.prefix + "media." + action)
            verify(control !== null)
            verify(control.visible)
            return control
        }
        function test_playback_actions_data() { return layouts() }
        function test_playback_actions(data) {
            const item = widget(data)
            for (const action of ["previous", "toggle-play-pause", "next"]) {
                const control = button(item, data, action)
                mouseClick(control, control.width/2, control.height/2)
                compare(harness.actions[harness.actions.length-1], "media." + action)
            }
            compare(harness.actions.length, 3)
        }
        function test_unavailable_controls_data() { return layouts() }
        function test_unavailable_controls(data) {
            const item = widget(data)
            harness.media = Object.assign({}, harness.media,
                {canPrevious:false,canTogglePlayPause:false,canNext:false})
            for (const action of ["previous", "toggle-play-pause", "next"]) {
                const control = button(item, data, action)
                tryCompare(control, "enabled", false)
                mouseClick(control, control.width/2, control.height/2)
                verify(harness.actions.indexOf("media." + action) === -1)
            }
        }
        function test_pressed_control_survives_media_update_data() { return layouts() }
        function test_pressed_control_survives_media_update(data) {
            const item = widget(data)
            const control = button(item, data, "toggle-play-pause")
            const icon = findChild(control, "media-control-icon")
            verify(item.parent === harness)
            waitForRendering(item)
            mousePress(control, control.width/2, control.height/2)
            verify(control.down)
            harness.media = Object.assign({}, harness.media, {playing:false,positionSeconds:43})
            compare(button(item, data, "toggle-play-pause"), control)
            verify(control.down)
            compare(control.text, "播放")
            mouseRelease(control, control.width/2, control.height/2)
            compare(harness.actions.length, 1)
            compare(harness.actions[0], "media.toggle-play-pause")
            compare(icon.name, "play")
        }
        function test_keyboard_activation_data() { return layouts() }
        function test_material_primary_ink_data() {
            return layouts().filter(data => data.tag.startsWith("material-"))
        }
        function test_material_primary_ink(data) {
            harness.appearance = {style:"material",isDark:false,locale:"zh-CN",
                palette:{primary:"#2563eb",onPrimary:"#ffffff"}}
            const item = widget(data)
            const control = button(item, data, "toggle-play-pause")
            compare(String(control.ink), "#ffffff")
            harness.appearance = Object.assign({}, harness.appearance,
                {palette:{primary:"#ffcc00",onPrimary:"#123456"}})
            tryCompare(control, "ink", "#123456")
        }
        function test_play_pause_outlines_data() { return layouts() }
        function test_play_pause_outlines(data) {
            const item = widget(data)
            const control = button(item, data, "toggle-play-pause")
            const icon = findChild(control, "media-control-icon")
            mouseMove(control, control.width / 2, control.height / 2)
            wait(180)
            // Capture the root because the software backend can return an
            // empty image for a nested scaled Shape. Keep hover/press feedback
            // identical in both frames so it cannot make this assertion pass.
            const pauseImage = grabImage(harness)
            const origin = icon.mapToItem(harness, 0, 0)
            const pixelRatio = Screen.devicePixelRatio
            harness.media = Object.assign({}, harness.media, {playing:false})
            wait(180)
            const playImage = grabImage(harness)
            let changedPixels = 0
            for (let y = Math.ceil(origin.y * pixelRatio); y < (origin.y + icon.height) * pixelRatio; y++)
                for (let x = Math.ceil(origin.x * pixelRatio); x < (origin.x + icon.width) * pixelRatio; x++)
                    if (String(pauseImage.pixel(x, y)) !== String(playImage.pixel(x, y)))
                        changedPixels++
            verify(changedPixels > 4, "Play and pause must render distinct outlines")
        }
        function test_keyboard_activation(data) {
            const item = widget(data)
            const control = button(item, data, "toggle-play-pause")
            control.forceActiveFocus()
            tryCompare(control, "activeFocus", true)
            keyClick(Qt.Key_Space)
            compare(harness.actions.length, 1)
            compare(harness.actions[0], "media.toggle-play-pause")
        }
        function test_hover_press_and_busy_feedback_data() { return layouts() }
        function test_hover_press_and_busy_feedback(data) {
            const item = widget(data)
            const control = button(item, data, "toggle-play-pause")
            mouseMove(control, control.width/2, control.height/2)
            tryCompare(control, "hovered", true)
            const disc = findChild(control, "media-control-disc")
            mousePress(control, control.width/2, control.height/2)
            tryVerify(() => disc.scale < 1)
            mouseRelease(control, control.width/2, control.height/2)
            tryCompare(disc, "scale", 1)
            harness.media = Object.assign({}, harness.media, {loading:true})
            tryCompare(control, "busy", true)
            compare(findChild(control, "media-control-icon").visible, false)
        }
    }
}
