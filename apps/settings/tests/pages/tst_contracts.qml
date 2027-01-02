import QtQuick
import QtTest
import Kos.Demo as Demo
import "../../../../shared/qml/foundation" as Foundation
import "../../../../shared/qml/i18n"

Item {
    id: harness
    width: 1000
    height: 800

    // No application window, context properties or real IPC service: a page
    // must be usable solely through the inputs documented in pages/README.md.
    readonly property var palette: ({
        dark: false, background: "#eff0f1", sidebar: "#eff0f1",
        contentSurface: "#e3e5e7", primaryText: "#1c1c1e",
        secondaryText: "#6d6d72", tertiaryText: "#8e8e93",
        card: "#ffffff", separator: "#e5e5ea", divider: "#d1d1d6",
        searchField: "#e3e3e8", selected: "#d9e9ff", selectedContainer: "#eeeeee",
        sidebarHover: "#eeeeee", chevron: "#c7c7cc", iconForeground: "#ffffff",
        iconMuted: "#6d6d72", selectedForeground: "#00325b", accent: "#0a84ff",
        floatingBorder: "#dddddd", floatingShadow: "#aaaaaa", previewPane: "#eef2f7",
        previewBar: "#ffffff", previewTaskbar: "#eeeeee", previewDock: "#ffffff",
        previewIcon: "#7c8290", role: function(name, fallback) { return fallback }
    })
    readonly property var styles: ({
        options: [{id: "liquid", label: "Liquid"}, {id: "soft", label: "Soft"},
                  {id: "frosted", label: "Frosted"}],
        indexOf: function(value) { return this.options.findIndex(x => x.id === value) },
        labelOf: function(value) { return String(value) }
    })
    SignalSpy { id: styleSpy; signalName: "shellStyleObserved" }
    SignalSpy { id: seedSpy; signalName: "materialSeedObserved" }
    SignalSpy { id: settingSpy; signalName: "settingRequested" }

    // Stub bridge for CustomThemeSection: records calls, exposes the same
    // snapshot/finished signals the real SettingsBridge emits.
    QtObject {
        id: customThemeBridge
        property string lastError: ""
        property string customThemeError: ""
        property var calls: []
        property bool customThemePreserveEffects: true
        signal customThemeSnapshotChanged(var themes)
        signal customThemeInstallFinished(var theme)
        signal customThemeApplied(bool applied)
        // lastErrorChanged is the auto notify for the lastError property.
        function customThemeSnapshot() { calls = calls.concat(["snapshot"]) }
        function applyCustomTheme(kind, id) { calls = calls.concat([{apply: [kind, id]}]) }
        function installCustomThemeUrl(url) { calls = calls.concat([{url: url}]) }
        function installCustomThemeFile(path) { calls = calls.concat([{file: path}]) }
    }

    QtObject {
        id: scaleBridge
        property real textScale: 1
        property bool textScaleAvailable: false
        property var writes: []
        signal appearanceSnapshotChanged(var state)
        signal desktopFontSnapshotReceived(var state)
        function appearanceSnapshot() {}
        function updateTextScale(value) { writes = writes.concat([value]) }
    }

    Component {
        id: shortcutsBridgeComponent
        QtObject {
            property string lastError: ""
            property var saved: []
            signal shortcutsSnapshotChanged(var state)
            function shortcutsSnapshot() {}
            function updateShortcut(id, combo) { saved = saved.concat([combo]) }
        }
    }

    QtObject {
        id: schedulingBridge
        property string lastError: ""
        signal fgSchedSnapshotChanged(var snapshot)
        signal fgSchedRunningAppsChanged(var apps)
        signal fgSchedMemStatusChanged(var status)
        signal stageConfigChanged(var config)
        function fgSchedSnapshot() {}
        function fgSchedRunningApps() {}
        function fgSchedMemStatus() {}
        function stageConfigSnapshot() {}
    }

    QtObject {
        id: candidateBridge
        property string lastError: ""
        property bool kwinRebuildRunning: false
        property string kwinRebuildLog: ""
        property string kwinRebuildSummary: ""
        property var calls: []
        signal integrationSnapshotChanged(var state)
        function integrationSnapshot() {}
        function setInputMethodPresentation(patch) {
            calls = calls.concat([{operation:"presentation", patch:patch}])
        }
        function setInputMethodEnabled(enabled) {
            calls = calls.concat([{operation:"takeover", enabled:enabled}])
        }
    }

    QtObject {
        id: rebuildBridge
        property string lastError: ""
        property bool kwinRebuildRunning: false
        property string kwinRebuildLog: ""
        property string kwinRebuildSummary: ""
        property var calls: []
        signal integrationSnapshotChanged(var state)
        function integrationSnapshot() {}
        function rebuildKwinPlugins() { calls = calls.concat(["rebuild"]) }
        function cancelKwinRebuild() { calls = calls.concat(["cancel"]) }
    }

    TestCase {
        name: "SettingsPageContracts"
        when: windowShown

        function init() {
            failOnWarning(/ReferenceError|TypeError|Unable to assign|Binding loop|Cannot assign/)
        }
        function cleanup() {
            styleSpy.target = null
            seedSpy.target = null
            settingSpy.target = null
            styleSpy.clear()
            seedSpy.clear()
            settingSpy.clear()
        }
        function makePage(name) {
            const component = Qt.createComponent("../../pages/" + name + ".qml")
            compare(component.status, Component.Ready, component.errorString())
            const properties = name === "NotificationsSettingsPage"
                ? {theme: harness.palette, width: 700} : {colors: harness.palette, width: 700}
            if (["ThemeSettingsPage", "DisplaySettingsPage", "GlassDebugPage"].indexOf(name) >= 0)
                properties.glassStyles = harness.styles
            if (name === "AboutSettingsPage")
                properties.loadContributors = false
            const page = createTemporaryObject(component, harness, properties)
            verify(page !== null, component.errorString())
            return page
        }
        function test_isolated_load_data() {
            return ["FgSchedSettingsPage", "IntegrationStatusPage", "DockSettingsPage",
                    "DisplaySettingsPage", "FontSettingsPage", "GlassDebugPage", "WidgetAppearanceSection",
                    "IconAppearanceSection", "CustomThemeSection", "WindowAnimationSettingsPage",
                    "ThemeSettingsPage", "BarSettingsPage", "ShortcutsSettingsPage",
                    "LauncherSettingsPage", "ResourceSchedulingSettings", "AboutSettingsPage"]
                .map(name => ({tag: name, name: name}))
        }

        // A refused save or an unreachable Shell used to leave this page silent.
        function test_scheduling_page_shows_backend_errors() {
            schedulingBridge.lastError = "left over from another page"
            const page = makePage("FgSchedSettingsPage")
            page.bridge = schedulingBridge
            const message = findChild(page, "schedulingError")
            verify(message)
            verify(!message.visible)
            schedulingBridge.lastError = "Could not save the scheduling configuration"
            verify(message.visible)
            const language = I18n.language
            I18n.language = "zh-CN"
            compare(message.text, "无法保存调度配置")
            I18n.language = language
            schedulingBridge.lastError = ""
            verify(!message.visible)
        }
        function test_candidate_controls_only_update_presentation() {
            const page = makePage("IntegrationStatusPage")
            page.bridge = candidateBridge
            candidateBridge.calls = []
            page.snapshot = {inputMethodPresentation:{ready:true, fontSize:15, layout:"engine",
                showAnnotations:true, highContrast:false, reduceMotion:false}}
            const font = findChild(page, "candidateFontSizeSelect")
            const layout = findChild(page, "candidateLayoutSelect")
            const material = findChild(page, "candidateMaterialSelect")
            verify(font !== null && layout !== null && material !== null)
            font.selectionChanged(9)
            layout.selectionChanged(2)
            material.selectionChanged(1)
            compare(candidateBridge.calls.length, 3)
            compare(candidateBridge.calls[0].operation, "presentation")
            compare(candidateBridge.calls[0].patch.fontSize, 21)
            compare(candidateBridge.calls[1].patch.layout, "horizontal")
            compare(candidateBridge.calls[2].operation, "presentation")
            compare(candidateBridge.calls[2].patch.material, "frosted")
            page.snapshot = {inputMethodPresentation:{ready:false}}
            page.setCandidatePreference("highContrast", true)
            compare(candidateBridge.calls.length, 3)
            verify(!font.enabled)
        }
        function test_kwin_abi_mismatch_shows_diagnostic_and_steps() {
            const page = makePage("IntegrationStatusPage")
            const mismatchItem = findChild(page, "kwinAbiMismatchItem")
            const stepsButton = findChild(page, "kwinAbiStepsButton")
            const rebuildStep = findChild(page, "kwinAbiRebuildStep")
            verify(mismatchItem !== null && stepsButton !== null && rebuildStep !== null)
            verify(!mismatchItem.visible)
            verify(!rebuildStep.visible)

            page.snapshot = {
                glassLoaded: false,
                dockAnimationLoaded: false,
                contextMenuInputLoaded: false,
                kwinAbiMismatch: true,
                kwinPluginVersion: "6.7.5",
                kwinCurrentVersion: "6.8.3"
            }
            verify(mismatchItem.visible)
            verify(mismatchItem.description.indexOf("6.7.5") >= 0)
            verify(mismatchItem.description.indexOf("6.8.3") >= 0)
            compare(page.rows[5].label, I18n.tr("Rebuild required"))
            verify(page.rows[5].detail.indexOf("6.7.5") >= 0)
            verify(!rebuildStep.visible)

            stepsButton.clicked()
            verify(rebuildStep.visible)

            page.snapshot = {
                glassLoaded: true,
                dockAnimationLoaded: true,
                contextMenuInputLoaded: true,
                kwinAbiMismatch: false
            }
            verify(!mismatchItem.visible)
            compare(page.rows[5].label, I18n.tr("Loaded"))
        }
        function test_kwin_abi_rebuild_action() {
            const page = makePage("IntegrationStatusPage")
            page.bridge = rebuildBridge
            rebuildBridge.calls = []
            const rebuildNow = findChild(page, "kwinAbiRebuildNow")
            const progress = findChild(page, "kwinAbiRebuildProgress")
            const result = findChild(page, "kwinAbiRebuildResult")
            verify(rebuildNow !== null && progress !== null && result !== null)

            page.snapshot = {
                glassLoaded: false,
                dockAnimationLoaded: false,
                contextMenuInputLoaded: false,
                kwinAbiMismatch: true,
                kwinPluginVersion: "6.7.5",
                kwinCurrentVersion: "6.8.3"
            }
            verify(rebuildNow.visible)
            verify(rebuildNow.enabled)
            verify(!progress.visible)
            verify(!result.visible)

            rebuildNow.clicked()
            compare(rebuildBridge.calls, ["rebuild"])

            // While running the primary button steps aside for the live log.
            rebuildBridge.kwinRebuildRunning = true
            rebuildBridge.kwinRebuildLog = "Building..."
            verify(!rebuildNow.visible)
            verify(progress.visible)
            compare(progress.description, "Building...")
            const cancel = findChild(page, "kwinAbiRebuildCancel")
            verify(cancel !== null)
            cancel.clicked()
            compare(rebuildBridge.calls, ["rebuild", "cancel"])

            // Finished: the summary row replaces the progress.
            rebuildBridge.kwinRebuildRunning = false
            rebuildBridge.kwinRebuildSummary = "Rebuilt."
            verify(!progress.visible)
            verify(result.visible)
            compare(result.description, "Rebuilt.")
        }
        function test_isolated_load(data) {
            const page = makePage(data.name)
            if (data.name === "ResourceSchedulingSettings") {
                compare(page.implicitHeight, 0, "unavailable scheduler hides resource controls")
                page.snapshot = {resourceSchedulingAvailable: true}
            }
            tryVerify(() => page.implicitHeight > 0)
        }
        function test_about_update_terminal_option() {
            const page = makePage("AboutSettingsPage")
            const backend = Qt.createQmlObject('import QtQuick; QtObject {'
                + 'property bool busy: false; property bool available: true; property bool upToDate: false;'
                + 'property bool blocked: false; property bool failed: false; property bool updated: false;'
                + 'property bool needsRestart: false; property string sourceRoot: "/src";'
                + 'property string logPath: ""; property bool canCheck: true; property bool canUpdate: true;'
                + 'property string currentVersion: "1.0.0"; property string currentRevision: "abcdef0";'
                + 'property string currentTag: ""; property string branch: "main"; property string upstream: "origin/main";'
                + 'property string channel: "main"; property int commitsBehind: 1; property bool sourceAhead: false;'
                + 'property string state: "available"; property string stage: ""; property string error: "";'
                + 'property bool useTerminal: true; property var calls: [];'
                + 'function update() { calls = calls.concat(["update"]) }'
                + 'function check() { calls = calls.concat(["check"]) }'
                + 'function restart() {} function openLog() {}'
                + '}', page)
            page.updateBackend = backend
            const toggle = findChild(page, "about-update-use-terminal-switch")
            const action = findChild(page, "about-update-action")
            verify(toggle !== null && action !== null)
            verify(toggle.checked)
            verify(toggle.enabled)
            verify(action.visible)
            toggle.toggled(false)
            compare(backend.useTerminal, false)
            verify(!toggle.checked)
            toggle.toggled(true)
            compare(backend.useTerminal, true)
            verify(toggle.checked)
            backend.busy = true
            tryVerify(() => !toggle.enabled && !action.visible)
            backend.busy = false
            tryVerify(() => toggle.enabled && action.visible)
            action.clicked()
            compare(backend.calls, ["update"])
        }
        function collectSettingsItems(root) {
            let items = []
            if (root.isSettingsItem === true && root.visible) items.push(root)
            if (root.children && root.visible) {
                for (const child of root.children) items = items.concat(collectSettingsItems(child))
            }
            return items
        }
        function test_trailing_alignment_data() {
            const pages = ["ThemeSettingsPage", "DisplaySettingsPage", "FontSettingsPage", "DockSettingsPage",
                "BarSettingsPage", "LauncherSettingsPage", "WindowAnimationSettingsPage",
                "IconAppearanceSection", "WidgetAppearanceSection", "CustomThemeSection",
                "GlassDebugPage",
                "FgSchedSettingsPage", "ResourceSchedulingSettings", "ShortcutsSettingsPage",
                "IntegrationStatusPage", "PowerSettingsPage", "NotificationsSettingsPage",
                "WallpaperSettingsPage", "ServicesSettingsPage", "AboutSettingsPage"]
            const cases = []
            for (const name of pages) {
                for (const width of [560, 306]) cases.push({tag: name + "-" + width, name: name, width: width})
            }
            return cases
        }
        function test_trailing_alignment(data) {
            const page = makePage(data.name)
            page.width = data.width
            if (data.name === "IconAppearanceSection") page.modeIndex = 2
            if (data.name === "NotificationsSettingsPage") page.state = {
                sources: [{key:"test",appName:"A notification source with a long name"}], blockedKeys: []
            }
            if (data.name === "ShortcutsSettingsPage") page.shortcuts = [{
                id:"test", description:"A shortcut", combo:"Meta+Space", defaultCombo:"Meta+Space", custom:true
            }]
            if (data.name === "ResourceSchedulingSettings")
                page.snapshot = {resourceSchedulingAvailable: true}
            if (data.name === "GlassDebugPage") {
                page.showAdvanced = true
                page.controls = [
                    {section:"Material",key:"RefractionStrength",label:"Refraction",type:"real",value:0.4,min:0,max:1,step:0.1},
                    {section:"Material",key:"Enabled",label:"Enabled",type:"bool",value:true},
                    {section:"Colour",key:"TintMode",label:"Tint",type:"int",value:1,min:0,max:2,step:1},
                    {section:"Colour",key:"Name",label:"Name",type:"string",value:"test"}
                ]
            }
            if (data.name === "ServicesSettingsPage") {
                // This page now has application/service catalogue cards instead
                // of SettingsItem rows. Check the visible service action bounds.
                page.selectedCategory = 1
                const action = findChild(page, "spatialServiceAction")
                verify(action !== null)
                tryVerify(() => action.visible && action.width > 0)
                const corner = action.mapToItem(page, action.width, action.height)
                verify(corner.x <= page.width + 0.6, "service action stays inside the page")
                verify(corner.y <= page.implicitHeight + 0.6, "service action is not clipped")
                return
            }
            tryVerify(() => collectSettingsItems(page).length > 0)
            const rows = collectSettingsItems(page)
            for (const row of rows) {
                if (!row.hasControls) continue
                const slot = row.children.find(child => String(child).indexOf("QQuickRowLayout") >= 0)
                verify(slot !== undefined, row.title)
                tryVerify(() => Math.abs(slot.x + slot.width - (row.width - 16)) < 0.6,
                    1000, data.name + ": " + row.title + " controls must keep the right inset")
                const controls = slot.children.filter(child => child.visible && child.width > 0)
                for (const control of controls) {
                    if (control.labels !== undefined)
                        verify(control.labels.length < 3, row.title + " with 3 or more choices must use a dropdown")
                }
                if (!controls.length) continue
                const last = controls[controls.length - 1]
                tryVerify(() => Math.abs(last.x + last.width - slot.width) < 0.6, 1000,
                    data.name + ": " + row.title + " control must reach its slot's right edge: " + last.x + "+" + last.width + " vs " + slot.width)
                verify(last.height <= row.height, row.title + " must not clip the control")
            }
        }
        function test_settingsDropdowns_data() {
            return [
                {tag:"material", name:"ThemeSettingsPage", objectName:"themeMaterialStyleSelect", count:3},
                {tag:"startup-background", name:"ThemeSettingsPage", objectName:"splashBackgroundModeSelect", count:2},
                {tag:"display-material", name:"DisplaySettingsPage", objectName:"displayMaterialStyleSelect", count:3},
                {tag:"launcher", name:"LauncherSettingsPage", objectName:"launcherDisplayModeSelect", count:4},
                {tag:"icon-presets", name:"IconAppearanceSection", objectName:"iconTintPresetSelect", count:4}
            ]
        }
        function test_launcher_animation_style_and_refresh() {
            const page = makePage("LauncherSettingsPage")
            const bridge = Qt.createQmlObject('import QtQuick; QtObject {'
                + 'property string lastError: ""; property var writes: []; '
                + 'signal launcherSnapshotChanged(var state); '
                + 'function launcherSnapshot() {} '
                + 'function updateLauncherMotion(style) {'
                + 'writes = writes.concat([{style: style}]); }'
                + '}', page)
            page.bridge = bridge
            bridge.launcherSnapshotChanged({motion: {style: "slide"}})
            const style = findChild(page, "launcherAnimationStyleSelect")
            verify(style !== null)
            compare(style.model.length, 2)
            compare(style.currentIndex, 0)
            style.selectionChanged(1)
            compare(bridge.writes[0], {style: "spread"})
            compare(page.animationStyle, "spread")
            style.selectionChanged(0)
            compare(bridge.writes[1], {style: "slide"})
            bridge.lastError = "Invalid launcher animation settings"
            bridge.launcherSnapshotChanged({})
            verify(page.errorText.length > 0)
            bridge.lastError = ""
            bridge.launcherSnapshotChanged({motion: {style: "spread"}})
            compare(page.errorText, "")
            compare(page.animationStyle, "spread")
            compare(style.currentIndex, 1)
        }
        function makeCustomThemeSection() {
            const section = makePage("CustomThemeSection")
            section.bridge = customThemeBridge
            section.suppressInitialRequest = true
            return section
        }
        function customThemeSnapshot() {
            return [
                {kind: "lookandfeel", id: "org.kde.a.desktop", name: "Theme A", preview: "", current: false},
                {kind: "icon", id: "mystery", name: "Mystery", preview: "", current: true},
                {kind: "cursor", id: "whitecursors", name: "White Cursors", preview: "", current: false}
            ]
        }
        function test_custom_theme_snapshot_populates_grid() {
            const section = makeCustomThemeSection()
            const grid = findChild(section, "customThemeGrid")
            const tiles = findChild(section, "customThemeTiles")
            const iconGrid = findChild(section, "customThemeIconGrid")
            const iconTiles = findChild(section, "customThemeIconTiles")
            const cursorGrid = findChild(section, "customThemeCursorGrid")
            const cursorTiles = findChild(section, "customThemeCursorTiles")
            verify(grid !== null && tiles !== null)
            verify(iconGrid !== null && iconTiles !== null)
            verify(cursorGrid !== null && cursorTiles !== null)
            tryVerify(() => tiles.count === 0)

            customThemeBridge.customThemeSnapshotChanged(customThemeSnapshot())
            // One grid per theme kind: the kinds are independent KDE settings
            // and are never mixed in a single grid.
            tryVerify(() => tiles.count === 1)
            tryVerify(() => iconTiles.count === 1)
            tryVerify(() => cursorTiles.count === 1)
            verify(section.themes.length === 3)
            verify(section.themes[0].kind === "lookandfeel")
            verify(section.themes[1].current === true)
            verify(section.themes[2].kind === "cursor")
            verify(grid.visible && iconGrid.visible && cursorGrid.visible)

            // The applied tile is selected; the others are not.
            verify(iconTiles.itemAt(0).selected)
            verify(!tiles.itemAt(0).selected)
            verify(!cursorTiles.itemAt(0).selected)
        }
        function test_custom_theme_tile_apply_routes_to_bridge() {
            const section = makeCustomThemeSection()
            customThemeBridge.calls = []
            customThemeBridge.customThemeSnapshotChanged(customThemeSnapshot())
            const tiles = findChild(section, "customThemeTiles")
            tryVerify(() => tiles.count === 1)

            const firstTile = tiles.itemAt(0)
            verify(firstTile !== null)
            firstTile.activated()
            compare(customThemeBridge.calls, [{apply: ["lookandfeel", "org.kde.a.desktop"]}])
            compare(section.errorText, "")

            // Applying (true) re-lists so the applied highlight moves.
            customThemeBridge.calls = []
            customThemeBridge.customThemeApplied(true)
            compare(customThemeBridge.calls, ["snapshot"])
        }
        function test_custom_theme_url_import_and_busy() {
            const section = makeCustomThemeSection()
            customThemeBridge.calls = []
            const urlField = findChild(section, "customThemeUrlField")
            const urlImport = findChild(section, "customThemeUrlImport")
            verify(urlField !== null && urlImport !== null)
            verify(!urlImport.enabled, "import disabled until a URL is typed")

            // Empty URL: rejected with a message, no bridge call.
            urlImport.clicked()
            compare(customThemeBridge.calls, [])
            verify(section.errorText.length > 0)
            compare(section.installing, false)

            // Typing a URL enables the row and starts the install.
            urlField.text = "https://github.com/u/r/releases/download/v1/t.tar.gz"
            verify(urlImport.enabled)
            urlImport.clicked()
            compare(section.installing, true)
            compare(customThemeBridge.calls,
                [{url: "https://github.com/u/r/releases/download/v1/t.tar.gz"}])
            verify(!urlImport.enabled)
            verify(!urlField.enabled)

            // Completion clears the busy state and the field, and re-lists.
            customThemeBridge.calls = []
            customThemeBridge.customThemeInstallFinished({id: "org.kde.a.desktop"})
            compare(section.installing, false)
            compare(urlField.text, "")
            compare(urlField.enabled, true)
            compare(customThemeBridge.calls, ["snapshot"])
        }
        function test_custom_theme_url_import_rejects_bad_bridge() {
            const section = makePage("CustomThemeSection")
            section.suppressInitialRequest = true
            const urlField = findChild(section, "customThemeUrlField")
            urlField.text = "https://github.com/u/r/releases/download/v1/t.tar.gz"
            // No bridge: the import is a no-op, no error thrown.
            section.startUrlImport()
            compare(section.installing, false)
            compare(section.errorText, "")
        }
        function test_custom_theme_local_path_conversion() {
            const section = makeCustomThemeSection()
            customThemeBridge.calls = []
            compare(section.localPathFromUrl("file:///home/u/theme%20v1.tar.gz"),
                "/home/u/theme v1.tar.gz")
            compare(section.localPathFromUrl("/plain/path/theme.tar.gz"),
                "/plain/path/theme.tar.gz")
            section.startFileImport("/home/u/theme.tar.gz")
            compare(section.installing, true)
            compare(customThemeBridge.calls, [{file: "/home/u/theme.tar.gz"}])
        }
        function test_custom_theme_error_surfaces_and_clears_busy() {
            const section = makeCustomThemeSection()
            customThemeBridge.calls = []
            const urlField = findChild(section, "customThemeUrlField")
            urlField.text = "https://github.com/u/r/releases/download/v1/t.tar.gz"
            section.startUrlImport()
            compare(section.installing, true)

            customThemeBridge.customThemeError = "theme-install-failed: 无法下载主题"
            customThemeBridge.customThemeErrorChanged()
            compare(section.errorText, "theme-install-failed: 无法下载主题")
            compare(section.installing, false)

            // The error is channelled by its own property: a failure on the
            // shared lastError must not surface as a banner in this section
            // (it previously did, and also duplicated into unrelated pages).
            section.errorText = ""
            customThemeBridge.lastError = "unrelated shell failure"
            customThemeBridge.lastErrorChanged()
            compare(section.errorText, "")

            // A later snapshot clears the error (apply path resets it).
            customThemeBridge.lastError = ""
            section.applyTheme({kind: "icon", id: "mystery"})
            compare(section.errorText, "")
        }
        function test_custom_theme_preserve_effects_toggle() {
            const section = makeCustomThemeSection()
            customThemeBridge.calls = []
            customThemeBridge.customThemePreserveEffects = true
            const toggle = findChild(section, "customThemePreserveEffectsSwitch")
            verify(toggle !== null, "preserve-effects switch present")
            verify(toggle.visible, "toggle row visible")
            // Default ON: the bridge stub defaults to preserving KOS effects.
            compare(toggle.checked, true)

            // Toggling off writes through to the bridge property.
            toggle.toggled(false)
            compare(customThemeBridge.customThemePreserveEffects, false)
            compare(toggle.checked, false)

            // Toggling back on restores it.
            toggle.toggled(true)
            compare(customThemeBridge.customThemePreserveEffects, true)
            compare(toggle.checked, true)
        }
        function test_custom_theme_current_marker_caption() {
            const section = makeCustomThemeSection()
            const caption = findChild(section, "customThemeCurrentMarkerCaption")
            const grid = findChild(section, "customThemeGrid")
            verify(caption !== null, "current-marker caption present")
            verify(grid !== null, "grid present")
            verify(caption.text.length > 0, "caption carries explanatory text")
            // The caption precedes the grid in the same layout, so it reads as
            // the grid's legend regardless of the translated wording.
            const captionIndex = caption.parent.children.indexOf(caption)
            const gridIndex = caption.parent.children.indexOf(grid)
            verify(captionIndex >= 0 && gridIndex >= 0, "both in the same layout")
            verify(captionIndex < gridIndex, "caption precedes the grid")
        }
        function test_settingsDropdowns(data) {
            const page = makePage(data.name)
            if (data.name === "IconAppearanceSection") page.modeIndex = 2
            const picker = findChild(page, data.objectName)
            verify(picker !== null, data.objectName)
            compare(picker.model.length, data.count)
            compare(picker.indicatorStyle, "upDown")
            verify(picker.plainTrigger)
            verify(picker.indicatorBackground && picker.popupMaterialForm && picker.neutralOptionHighlight)
            compare(picker.sheetColor, "#f0f0f1")
            compare(picker.height, 24)
            compare(picker.textRole, "label")
        }
        function test_splash_image_chooser_visibility_data() {
            return [
                {tag: "solid", mode: "solid", image: ""},
                {tag: "image", mode: "image", image: "/home/u/splash.png"}
            ]
        }
        function test_splash_image_chooser_visibility(data) {
            const page = makePage("ThemeSettingsPage")
            page.splashBackgroundMode = data.mode
            page.splashBackgroundImage = data.image
            const chooser = findChild(page, "splashImageChooser")
            verify(chooser !== null)
            verify(chooser.visible, "the chooser must stay reachable in " + data.tag + " mode")
        }
        function test_splash_background_state_validation() {
            const page = makePage("ThemeSettingsPage")
            page.applyState({
                shellStyle: "macos",
                splashBackgroundMode: "video",
                splashBackgroundImage: "/home/u/splash.png"
            })
            compare(page.splashBackgroundMode, "solid")
            compare(page.splashBackgroundImage, "/home/u/splash.png")
            page.applyState({
                shellStyle: "macos",
                splashBackgroundMode: "image",
                splashBackgroundImage: "/home/u/splash.png"
            })
            compare(page.splashBackgroundMode, "image")
        }
        function test_theme_reports_confirmed_state() {
            const page = makePage("ThemeSettingsPage")
            styleSpy.target = page
            seedSpy.target = page
            page.applyState({shellStyle: "invalid"})
            compare(styleSpy.count, 0)
            page.applyState({shellStyle: "material", materialColorScheme: "monet",
                materialColorSwatches: '[{"id":"monet","colors":["#123456"]}]'})
            compare(styleSpy.count, 1)
            compare(styleSpy.signalArguments[0][0], "material")
            compare(seedSpy.signalArguments[0][0], "#123456")
            page.applyState({shellStyle: "macos", materialColorSwatches: "broken-json"})
            compare(seedSpy.signalArguments[1][0], "")
        }
        function test_font_snapshot_failure_preserves_the_confirmed_family() {
            const page = makePage("FontSettingsPage")
            page.bridge = scaleBridge
            scaleBridge.appearanceSnapshotChanged({desktopFontAvailable: true,
                desktopFontFamily: "Noto Sans", systemFontFamily: "Sans Serif"})
            const picker = findChild(page, "font-picker")
            picker.category = "desktop"
            picker.followSystem = true
            verify(picker.validSelection)
            scaleBridge.appearanceSnapshotChanged({})
            verify(!page.desktopFontAvailable)
            verify(!picker.validSelection)
            compare(page.desktopFontFamily, "Noto Sans")
            compare(page.currentSystemFamily, "Sans Serif")
            scaleBridge.appearanceSnapshotChanged({desktopFontAvailable: true,
                desktopFontFamily: "Noto Sans", systemFontFamily: "Sans Serif"})
            verify(page.desktopFontAvailable && picker.validSelection)
            scaleBridge.appearanceSnapshotChanged({textScaleReady: false})
            verify(!page.desktopFontAvailable)
            compare(page.desktopFontFamily, "Noto Sans")
            compare(page.currentSystemFamily, "Sans Serif")
            scaleBridge.desktopFontSnapshotReceived({desktopFontAvailable: true,
                desktopFontFamily: "New", systemFontFamily: "Fallback"})
            compare(page.desktopFontFamily, "New")
            compare(page.currentSystemFamily, "Fallback")
            verify(picker.validSelection)
            scaleBridge.desktopFontSnapshotReceived({})
            verify(!picker.validSelection)
            compare(page.desktopFontFamily, "New")
            scaleBridge.appearanceSnapshotChanged({desktopFontAvailable: false})
            verify(!page.desktopFontAvailable)
            compare(page.desktopFontFamily, "")
        }
        function test_text_scale_uses_confirmed_values_without_a_kcm() {
            const page = makePage("FontSettingsPage")
            const select = findChild(page, "text-scale-select")
            verify(select !== null)
            verify(!select.enabled)
            scaleBridge.writes = []
            scaleBridge.textScale = 1
            scaleBridge.textScaleAvailable = true
            page.bridge = scaleBridge
            verify(select.enabled)
            compare(select.currentIndex, 1)
            const label = findChild(select, "select-label")
            const menu = findChild(select, "select-menu")
            verify(label !== null && menu !== null)
            const oldScale = Foundation.AppTheme.textScale
            const density = Foundation.AppTheme.densityScale
            const desktop = findChild(page, "choose-desktop-font")
            try {
                const sizes = [11, 12, 13, 15, 18]
                for (let index = 0; index < sizes.length; ++index) {
                    select.select(index)
                    const requested = [0.9, 1, 1.1, 1.25, 1.5][index]
                    compare(scaleBridge.writes[index], requested)
                    scaleBridge.textScale = requested
                    Foundation.AppTheme.textScale = requested
                    compare(select.currentIndex, index)
                    compare(desktop.titleFont.pixelSize, sizes[index])
                    const option = findChild(menu.contentItem, "select-option-" + index)
                    verify(option !== null)
                    compare(label.text, select.model[index])
                    compare(option.text, label.text)
                    compare(label.font.pixelSize, Math.round(13 * requested))
                    compare(option.font.pixelSize, label.font.pixelSize)
                    verify(option.parent.height >= option.implicitHeight)
                    compare(Foundation.AppTheme.densityScale, density)
                }
                const family = findChild(page, "desktop-font-value")
                page.desktopFontFamily = "Noto Sans Regular 123"
                // Leave enough room on its own line, but not alongside the label.
                page.width = Math.ceil(family.implicitWidth) + 96
                tryVerify(() => desktop.stacked && family.width > 0 && !family.truncated)
                const actions = family.parent
                const chevron = actions.children.find(item => item instanceof Demo.VectorIcon)
                verify(chevron !== undefined)
                page.desktopFontFamily = "Noto Sans Mono CJK SC ExtraCondensed SemiBold Oblique 示例长字体名称"
                page.width = 346
                // Wait until the row has laid out the longer family at the new width.
                tryCompare(actions, "width", desktop.availableWidth)
                tryCompare(chevron, "x", actions.width - chevron.width)
                verify(desktop.stacked && family.truncated && family.width > 0)
                verify(family.x + family.width <= chevron.x)
                scaleBridge.textScaleAvailable = false
                select.activated(1)
                compare(scaleBridge.writes.length, 5)
                compare(select.currentIndex, 4)
                scaleBridge.textScale = 42
                compare(select.currentIndex, 1)
            } finally {
                Foundation.AppTheme.textScale = oldScale
            }
        }
        function test_fonts_are_a_theme_subpage() {
            const component = Qt.createComponent("../../main.qml")
            compare(component.status, Component.Ready, component.errorString())
            const app = createTemporaryObject(component, harness, {currentPage: 1})
            const themeLoader = findChild(app.contentItem, "ThemeSettingsPageLoader")
            tryVerify(() => themeLoader.item !== null)
            const entry = findChild(themeLoader.item, "theme-fonts-entry")
            verify(entry !== null)
            verify(waitForRendering(themeLoader.item))
            const language = findChild(themeLoader.item, "theme-language-entry")
            verify(language !== null)
            verify(entry.mapToItem(themeLoader.item, 0, 0).y > language.mapToItem(themeLoader.item, 0, 0).y,
                "Fonts follows the other Theme configuration rows")
            const scroll = findChild(app.contentItem, "settings-page-scroll")
            verify(scroll !== null)
            scroll.contentY = Math.max(0, scroll.contentHeight - scroll.height)
            verify(waitForRendering(entry))
            const position = entry.mapToItem(app.contentItem, 0, 0)
            verify(position.y >= 0 && position.y + entry.height < app.height,
                "Fonts entry is reachable at the bottom of Theme")
            const chevron = findChild(entry, "theme-fonts-chevron")
            verify(chevron !== null && chevron.width > 0)
            const chevronPosition = chevron.mapToItem(entry, 0, 0)
            verify(chevronPosition.x + chevron.width <= entry.width,
                "the trailing chevron stays inside its clickable row")
            mouseClick(entry, entry.width / 2, entry.height / 2)
            tryCompare(app, "currentPage", 14)
            compare(app.navigationPage, 1, "Fonts retains Theme's sidebar selection")
            tryCompare(app, "displayedPage", 14)
            const fontsLoader = findChild(app.contentItem, "FontSettingsPageLoader")
            tryVerify(() => fontsLoader.item !== null)
            compare(fontsLoader.item.fontRoles.length, 6)
            app.navigateHistory(-1)
            compare(app.currentPage, 1)
            app.navigateHistory(1)
            compare(app.currentPage, 14)
        }

        function test_direct_fonts_entry_has_parent_navigation() {
            const component = Qt.createComponent("../../main.qml")
            compare(component.status, Component.Ready, component.errorString())
            const app = createTemporaryObject(component, harness, {currentPage: 14})
            verify(app.canGoBack, "direct font entry can return through the existing toolbar")
            const actions = findChild(app.contentItem, "settingsHistoryNavigation")
            verify(actions !== null)
            actions.triggered(0)
            compare(app.currentPage, 1)
            actions.triggered(1)
            compare(app.currentPage, 14)
        }

        function test_history_toolbar_navigation() {
            const component = Qt.createComponent("../../main.qml")
            compare(component.status, Component.Ready, component.errorString())
            const app = createTemporaryObject(component, harness, {currentPage: 1})
            verify(app !== null, component.errorString())
            compare(app.width, 850)
            compare(app.height, 650)
            verify(!app.canGoBack)
            verify(!app.canGoForward)
            const actions = findChild(app.contentItem, "settingsHistoryNavigation")
            const title = findChild(app.contentItem, "settingsPageTitle")
            const lights = findChild(app.contentItem, "settingsWindowControls")
            const kdeSettings = findChild(app.contentItem, "settingsOpenKdeSettings")
            verify(actions !== null && title !== null && lights !== null && kdeSettings !== null)
            verify(waitForRendering(actions))
            const centerY = item => item.mapToItem(app.contentItem, item.width / 2, item.height / 2).y
            compare(centerY(actions), centerY(lights))
            compare(centerY(title), centerY(lights))
            compare(centerY(kdeSettings), centerY(lights))
            compare(kdeSettings.height, Demo.LiquidStyle.toolbarButtonHeight)
            const kdeLogo = findChild(kdeSettings, "settingsKdeLogo")
            verify(kdeLogo !== null)
            tryCompare(kdeLogo, "status", Image.Ready)
            const left = item => item.mapToItem(app.contentItem, 0, 0).x
            for (const width of [600, 850]) {
                app.width = width
                tryVerify(() => left(kdeSettings) + kdeSettings.width < left(lights))
                tryVerify(() => left(title) + title.width <= left(kdeSettings))
            }
            app.currentPage = 3
            app.currentPage = 2
            verify(app.canGoBack)
            const corner = grabImage(actions).pixel(0, 0)
            const rightCorner = grabImage(actions).pixel(actions.width - 1, 0)
            mouseMove(actions, 13, 13)
            verify(waitForRendering(actions))
            compare(grabImage(actions).pixel(0, 0), corner,
                    "hover must not fill the outside of the capsule")
            mouseClick(actions, 13, 13)
            compare(app.currentPage, 3)
            verify(app.canGoForward)
            mouseMove(actions, 39, 13)
            verify(waitForRendering(actions))
            compare(grabImage(actions).pixel(actions.width - 1, 0), rightCorner,
                    "forward hover must preserve the right endcap")
            mouseClick(actions, 39, 13)
            compare(app.currentPage, 2)
            mouseClick(actions, 13, 13)
            app.currentPage = 4
            verify(!app.canGoForward, "a new route after going back discards forward history")
            mouseClick(actions, 39, 13)
            compare(app.currentPage, 4, "disabled forward action cannot change the page")
            mouseClick(actions, 13, 13)
            compare(app.currentPage, 3)
            mouseClick(actions, 13, 13)
            compare(app.currentPage, 1)
            verify(!app.canGoBack)
            tryCompare(app, "displayedPage", 1)
            compare(title.text, app.contentByPage[1].subtitle)
            const initial = createTemporaryObject(component, harness, {currentPage: 11})
            verify(initial !== null)
            verify(!initial.canGoBack, "a directly opened page starts its own history")
        }
        // A bare letter as a global shortcut could no longer be typed anywhere.
        function test_shortcut_needs_a_modifier() {
            const bridge = createTemporaryObject(shortcutsBridgeComponent, harness)
            const page = makePage("ShortcutsSettingsPage")
            page.bridge = bridge
            page.applyState({shortcuts: [{id: "test", description: "A shortcut",
                                           combo: "Meta+Space", custom: false}]})
            const pill = findChild(page, "shortcutCombo")
            verify(pill !== null)
            const press = (key, modifiers) => {
                if (!pill.recording) pill.clicked()
                verify(pill.recording)
                keyClick(key, modifiers)
            }
            for (const [key, modifiers] of [[Qt.Key_A, Qt.NoModifier], [Qt.Key_A, Qt.ShiftModifier],
                    [Qt.Key_7, Qt.NoModifier], [Qt.Key_Space, Qt.NoModifier],
                    [Qt.Key_Return, Qt.NoModifier], [Qt.Key_Backspace, Qt.ShiftModifier],
                    [Qt.Key_Left, Qt.NoModifier]]) {
                press(key, modifiers)
                compare(bridge.saved, [], "key " + key + " must not be saved on its own")
                verify(pill.recording, "another key can be pressed right away")
                verify(page.errorText.length > 0)
            }
            keyClick(Qt.Key_Escape)
            verify(!pill.recording)
            compare(page.errorText, "")
            press(Qt.Key_A, Qt.MetaModifier)
            verify(!pill.recording)
            press(Qt.Key_Left, Qt.ControlModifier | Qt.AltModifier)
            press(Qt.Key_F9, Qt.NoModifier)
            press(Qt.Key_Print, Qt.ShiftModifier)
            compare(bridge.saved, ["Meta+A", "Ctrl+Alt+Left", "F9", "Shift+Print"])
        }
        function test_navigation_releases_inactive_pages() {
            const component = Qt.createComponent("../../main.qml")
            compare(component.status, Component.Ready, component.errorString())
            const app = createTemporaryObject(component, harness, {currentPage: 1})
            verify(app !== null, component.errorString())
            const routes = [
                [1, "ThemeSettingsPageLoader"], [3, "DockSettingsPageLoader"],
                [4, "LauncherSettingsPageLoader"], [5, "ShortcutsSettingsPageLoader"],
                [6, "IntegrationStatusPageLoader"], [7, "GlassDebugPageLoader"],
                [10, "FgSchedSettingsPageLoader"], [2, "BarSettingsPageLoader"],
                [11, "windowPageLoader"], [1, "ThemeSettingsPageLoader"]
            ]
            let previous = null
            for (const route of routes) {
                app.currentPage = route[0]
                const loader = findChild(app.contentItem, route[1])
                verify(loader !== null, route[1])
                tryVerify(() => loader.item !== null, 3000)
                compare(loader.status, Loader.Ready)
                verify(loader.visible)
                if (previous !== null) {
                    tryVerify(() => previous.item === null)
                    verify(!previous.visible, "inactive page must not leave a layout gap")
                }
                previous = loader
            }
        }
    }
}
