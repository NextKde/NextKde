import QtQuick
import QtTest
import ".." as Fixtures
Item {
    id: harness
    property var windowSettings: backend
    property var settingsBridge: bridgeBackend
    Fixtures.WindowBridgeStub {
        id: bridgeBackend
        property var apps: []
        property int runningAppsRequests: 0
        signal fgSchedRunningAppsChanged(var apps)
        function fgSchedRunningApps() {
            runningAppsRequests += 1
            fgSchedRunningAppsChanged(apps)
        }
    }
    QtObject {
        id: backend
        property var state: ({enabled:true, radius:20, shadowLevel:"medium", customShadow:false, hideAnimation:"scale", closeAnimation:"scale", buttonGlyphMode:"always", buttonExclusions:[], independentButtonBackground:false, windowButtonRules:[]})
        property bool animationBusy: false
        property string error: ""
        property var calls: []
        function refresh() {}
        function change(key, value) {
            calls = calls.concat([{key:key, value:value}])
            state = Object.assign({}, state, {[key]:value})
        }
        function setRadius(value) { change("radius", value); return true }
        function setSquareMaximized(value) { change("squareMaximized", value); return true }
        function setShadowLevel(value) { change("shadowLevel", value); return true }
        function setTakeover(value) { change("enabled", value); return true }
        function requestAnimation(kind, value) { change(kind + "Animation", value); return true }
        function setIndependentButtonBackground(value) { change("independentButtonBackground", value); return true }
        function setButtonGlyphMode(value) { change("buttonGlyphMode", value); return true }
        function setButtonExclusion(value, excluded) {
            const klass = value.trim()
            if (!klass) return false
            let exclusions = (state.buttonExclusions || []).filter(item => item !== klass)
            if (excluded) exclusions.push(klass)
            exclusions.sort()
            change("buttonExclusions", exclusions)
            return true
        }
        function setWindowButtonRuleMode(ruleId, mode) {
            const rules = (state.windowButtonRules || []).map(rule =>
                rule.id === ruleId ? Object.assign({}, rule, {overlayMode: mode}) : rule)
            change("windowButtonRules", rules)
            return true
        }
        function setWindowButtonRuleScopeToApp(ruleId) {
            const rules = (state.windowButtonRules || []).map(rule =>
                rule.id === ruleId ? Object.assign({}, rule, {title: "", role: "", scope: "app", canBroadenToApp: false}) : rule)
            change("windowButtonRules", rules)
            return true
        }
        function removeWindowButtonRule(ruleId) {
            const rules = (state.windowButtonRules || []).filter(rule => rule.id !== ruleId)
            change("windowButtonRules", rules)
            return true
        }
    }
    TestCase {
        name: "WindowSettingsInteractions"
        when: windowShown
        property var app: null
        function init() {
            backend.calls = []
            backend.state = {enabled:true, radius:20, shadowLevel:"medium", customShadow:false, hideAnimation:"scale", closeAnimation:"scale", buttonGlyphMode:"always", buttonExclusions:[], independentButtonBackground:false, windowButtonRules:[]}
            bridgeBackend.apps = [{name:"Firefox", appId:"firefox", windowClasses:["firefox"]}, {name:"Obsidian", appId:"md.obsidian.Obsidian", windowClasses:["obsidian"]}]
            bridgeBackend.runningAppsRequests = 0
            const component = Qt.createComponent("../../main.qml")
            compare(component.status, Component.Ready, component.errorString())
            app = component.createObject(null, {currentPage:11})
            verify(app !== null)
            tryVerify(() => findChild(app.contentItem, "windowAppearancePage") !== null)
            tryVerify(() => bridgeBackend.runningAppsRequests === 1)
            verify(waitForRendering(app.contentItem))
        }
        function cleanup() { app.destroy(); app = null }
        function control(name) {
            const item = findChild(app.contentItem, name)
            verify(item !== null, name)
            const scroll = findChild(app.contentItem, "settings-page-scroll")
            verify(scroll !== null)
            scroll.contentY = Math.max(0, Math.min(scroll.contentHeight - scroll.height,
                item.mapToItem(scroll.contentItem, 0, 0).y - 100))
            verify(waitForRendering(item))
            return item
        }
        function clickControl(item, x, y) {
            const scroll = control("settings-page-scroll")
            scroll.cancelFlick()
            const centerY = item.mapToItem(scroll.contentItem, 0, item.height / 2).y
            scroll.contentY = Math.max(0, Math.min(
                Math.max(0, scroll.contentHeight - scroll.height), centerY - scroll.height / 2))
            verify(waitForRendering(app.contentItem))
            const point = item.mapToItem(scroll, x, y)
            verify(point.x >= 0 && point.x < scroll.width
                && point.y >= 0 && point.y < scroll.height,
                item.objectName + " must be inside the viewport before clicking")
            mouseClick(item, x, y)
        }
        function test_switches() {
            const takeover = control("windowTakeoverSwitch")
            clickControl(takeover, takeover.width/2, takeover.height/2)
            compare(backend.state.enabled, false)
            verify(!control("windowRadiusSlider").enabled)
            compare(backend.state.hideAnimation, "scale", "appearance switch leaves animations independent")
        }
        function test_radius_stops() {
            const slider = control("windowRadiusSlider")
            const stops = [0,8,12,20,28,36]
            for (let i=0; i<stops.length; ++i) {
                clickControl(slider, slider.edgeInset + slider.travel * i/5, slider.height/2)
                compare(backend.state.radius, stops[i])
            }
            const count=backend.calls.length
            slider.previewChanged(0.4)
            compare(backend.calls.length, count, "preview does not save")
            slider.canceled()
            compare(backend.state.radius, 36, "cancel preserves saved radius")
        }
        function test_shadow_level() {
            const picker = control("windowShadowLevel")
            const custom = control("windowShadowCustom")
            const levels = ["off", "subtle", "medium", "strong"]
            compare(picker.currentIndex, 2, "shows the saved level")
            for (let i = 0; i < 4; ++i) {
                clickControl(picker, picker.width / 2, picker.height / 2)
                tryVerify(() => picker.popupOpened)
                keyClick(Qt.Key_Home)
                for (let next = 0; next < i; ++next) keyClick(Qt.Key_Down)
                keyClick(Qt.Key_Return)
                tryVerify(() => !picker.popupOpened)
                compare(backend.state.shadowLevel, levels[i])
                compare(picker.currentIndex, i)
            }
            verify(!custom.visible)
            backend.state = Object.assign({}, backend.state, {customShadow:true})
            verify(custom.visible, "values written by hand are marked")
            backend.setTakeover(false)
            verify(!picker.enabled, "KOS draws no shadow while it is off")
        }
        function test_square_maximized() {
            const toggle = control("windowSquareMaximizedSwitch")
            compare(toggle.checked, false, "older snapshots keep the existing rounded behavior")
            clickControl(toggle, toggle.width/2, toggle.height/2)
            compare(backend.state.squareMaximized, true)
            compare(backend.state.radius, 20, "normal-window radius is preserved")
            clickControl(toggle, toggle.width/2, toggle.height/2)
            compare(backend.state.squareMaximized, false)
            backend.state = Object.assign({}, backend.state, {squareMaximized:true})
            tryCompare(toggle, "checked", true, 1000, "show the confirmed backend preference")
            backend.state = Object.assign({}, backend.state, {enabled:false})
            tryCompare(toggle, "enabled", false)
            const count = backend.calls.length
            clickControl(toggle, toggle.width/2, toggle.height/2)
            compare(backend.calls.length, count, "disabled appearance cannot save")
        }
        function test_animation_choices() {
            for (const kind of ["hide", "close"]) {
                const picker=control(kind === "hide" ? "windowHideAnimation" : "windowCloseAnimation")
                const styles=kind === "hide" ? ["none","scale","genie"] : ["none","fade","scale"]
                for (let i=0;i<3;++i) {
                    clickControl(picker, picker.width / 2, picker.height / 2)
                    tryVerify(() => picker.popupOpened)
                    keyClick(Qt.Key_Home)
                    for (let next = 0; next < i; ++next) keyClick(Qt.Key_Down)
                    keyClick(Qt.Key_Return)
                    tryVerify(() => !picker.popupOpened)
                    compare(backend.state[kind+"Animation"], styles[i])
                }
            }
        }
        function test_running_app_exclusion() {
            const picker = control("windowButtonRunningApps")
            tryVerify(() => picker.model.length === 2)
            compare(picker.model[0].appId, "firefox")
            const add = control("addRunningWindowButtonExclusion")
            clickControl(add, add.width / 2, add.height / 2)
            compare(backend.state.buttonExclusions, ["firefox"])
            tryVerify(() => picker.model.length === 1)
            compare(picker.model[0].appId, "md.obsidian.Obsidian", "excluded apps cannot be added twice")
            verify(findChild(app.contentItem, "windowButtonExclusionRow_firefox") !== null)
        }
        function test_manual_exclusion_and_removal() {
            const input = control("windowButtonExclusionInput")
            const add = control("addManualWindowButtonExclusion")
            verify(!add.enabled)
            input.text = "   "
            verify(!add.enabled)
            input.text = " firefox "
            clickControl(add, add.width / 2, add.height / 2)
            compare(backend.state.buttonExclusions, ["firefox"])
            compare(input.text, "")
            input.text = "firefox"
            clickControl(add, add.width / 2, add.height / 2)
            compare(backend.state.buttonExclusions, ["firefox"], "duplicate manual entry remains one exclusion")
            const row = control("windowButtonExclusionRow_firefox")
            const remove = findChild(row, "removeWindowButtonExclusion")
            verify(remove !== null)
            clickControl(remove, remove.width / 2, remove.height / 2)
            compare(backend.state.buttonExclusions, [])
            tryVerify(() => findChild(app.contentItem, "windowButtonExclusionRow_firefox") === null)
        }
        // A page can be created while its window is not visible yet. In that
        // state a nested row layout that reports its width through
        // implicitWidth collapses to its content, so SettingsItem
        // right-aligns the row and never recovers.
        function test_exclusion_rows_span_full_width() {
            backend.state = {enabled:true, radius:20, shadowLevel:"medium", customShadow:false, hideAnimation:"scale", closeAnimation:"scale", buttonGlyphMode:"always", buttonExclusions:["firefox", "chromium"], independentButtonBackground:false, windowButtonRules:[]}
            const component = Qt.createComponent("../../pages/WindowAnimationSettingsPage.qml")
            compare(component.status, Component.Ready, component.errorString())
            const page = component.createObject(harness, {
                colors: {
                    accent: "#0a84ff", card: "#ffffff", divider: "#d1d1d6",
                    primaryText: "#1c1c1e", secondaryText: "#6d6d72"
                },
                materialForm: false,
                backend: backend,
                bridge: bridgeBackend,
                visible: false
            })
            verify(page !== null)
            page.width = 900
            page.height = 1200
            wait(150)
            page.visible = true
            waitForRendering(page)
            for (const appId of ["firefox", "chromium"]) {
                const row = findChild(page, "windowButtonExclusionRow_" + appId)
                verify(row !== null, "missing exclusion row " + appId)
                compare(row.controlsWidth, row.availableWidth,
                        "exclusion row must span the item instead of hugging its end")
                const icon = findChild(page, "windowButtonExclusionIcon_" + appId)
                verify(icon !== null)
                compare(Math.round(icon.mapToItem(row, 0, 0).x), row.horizontalPadding,
                        "row content starts at the item padding")
            }
            page.destroy()
        }
        function test_running_apps_refresh_keeps_manual_fallback() {
            bridgeBackend.apps = []
            bridgeBackend.fgSchedRunningApps()
            const picker = control("windowButtonRunningApps")
            compare(picker.model.length, 0)
            verify(!picker.enabled)
            verify(!control("addRunningWindowButtonExclusion").enabled)
            const refresh = control("refreshWindowButtonRunningApps")
            const requests = bridgeBackend.runningAppsRequests
            clickControl(refresh, refresh.width / 2, refresh.height / 2)
            compare(bridgeBackend.runningAppsRequests, requests + 1)
            const input = control("windowButtonExclusionInput")
            input.text = "md.obsidian.Obsidian"
            verify(control("addManualWindowButtonExclusion").enabled)
        }
        function test_refresh_nonempty_running_apps_preserves_selection() {
            const picker = control("windowButtonRunningApps")
            picker.activated(1)
            compare(picker.model[picker.currentIndex].appId, "md.obsidian.Obsidian")
            bridgeBackend.apps = [
                {name:"Kate", appId:"org.kde.kate", windowClasses:["kate"]},
                {name:"Firefox", appId:"firefox", windowClasses:["firefox"]},
                {name:"Obsidian", appId:"md.obsidian.Obsidian", windowClasses:["obsidian"]}
            ]
            const requests = bridgeBackend.runningAppsRequests
            const refresh = control("refreshWindowButtonRunningApps")
            clickControl(refresh, refresh.width / 2, refresh.height / 2)
            compare(bridgeBackend.runningAppsRequests, requests + 1)
            compare(picker.model.length, 3)
            compare(picker.model[picker.currentIndex].appId, "md.obsidian.Obsidian")
            const add = control("addRunningWindowButtonExclusion")
            clickControl(add, add.width / 2, add.height / 2)
            compare(backend.state.buttonExclusions, ["obsidian"], "exclusions use the window class, not the desktop entry ID")
            compare(picker.model[picker.currentIndex].appId, "org.kde.kate")
            verify(control("windowButtonExclusionIcon_obsidian").visible)
        }
        function test_independent_cover() {
            const toggle = control("windowIndependentButtonBackground")
            clickControl(toggle, toggle.width/2, toggle.height/2)
            compare(backend.state.independentButtonBackground, true)
            clickControl(toggle, toggle.width/2, toggle.height/2)
            compare(backend.state.independentButtonBackground, false)
            backend.state = Object.assign({}, backend.state, {enabled:false})
            tryCompare(toggle, "enabled", false)
            const count = backend.calls.length
            clickControl(toggle, toggle.width/2, toggle.height/2)
            compare(backend.calls.length, count, "disabled cover switch cannot save")
        }
        function test_button_glyph_mode() {
            const picker = control("windowButtonGlyphMode")
            const modes = ["always", "hover"]
            for (let i = 0; i < 2; ++i) {
                clickControl(picker, picker.width * (i + 0.5) / 2, picker.height / 2)
                compare(backend.state.buttonGlyphMode, modes[i])
            }
        }
        function test_remembered_window_button_rules() {
            backend.state = Object.assign({}, backend.state, {
                windowButtonRules: [
                    {id:"r1", appClass:"wechat", title:"朋友圈", role:"", type:"normal", scope:"window", canBroadenToApp:true, overlayMode:"transparent"},
                    {id:"r2", appClass:"obsidian", title:"", role:"", type:"normal", scope:"app", canBroadenToApp:false, overlayMode:"auto"}
                ]
            })
            const toggle = control("toggleWindowButtonRules")
            verify(toggle.visible)
            clickControl(toggle, toggle.width / 2, toggle.height / 2)

            const modeBox = control("windowButtonRuleMode_0")
            compare(modeBox.currentIndex, 1)
            modeBox.activated(0)
            compare(backend.state.windowButtonRules[0].overlayMode, "cover")
            const updatedModeBox = control("windowButtonRuleMode_0")
            compare(updatedModeBox.currentIndex, 0)
            updatedModeBox.activated(2)
            compare(backend.state.windowButtonRules[0].overlayMode, "hidden")

            const broaden = control("windowButtonRuleBroaden_0")
            verify(broaden.visible)
            clickControl(broaden, broaden.width / 2, broaden.height / 2)
            compare(backend.state.windowButtonRules[0].scope, "app")
            compare(backend.state.windowButtonRules[0].canBroadenToApp, false)

            const remove = control("removeWindowButtonRule_0")
            clickControl(remove, remove.width / 2, remove.height / 2)
            compare(backend.state.windowButtonRules.length, 1)
            compare(backend.state.windowButtonRules[0].id, "r2")
        }
    }
}
