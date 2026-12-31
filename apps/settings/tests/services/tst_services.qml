import QtQuick
import QtTest
import "../../pages" as Settings
import "../../../../shared/qml/i18n"

TestCase {
    name: "SpatialServices"
    when: windowShown
    visible: true
    width: 760
    height: 640
    QtObject {
        id: bridge
        property int starts: 0
        property int stops: 0
        property var cleanedIds: []
        signal wallpaperSnapshotChanged(var state)
        signal importedWidgetDataCleared(bool success)
        function wallpaperSnapshot() {}
        function inspectSpatialService() {}
        function initializeSpatialService() { starts++ }
        function disableSpatialService() { stops++ }
        function clearImportedWidgetData(ids) { cleanedIds = ids }
    }
    QtObject {
        id: fakeAiServices
        property bool busy: false
        property bool checking: false
        property string action: ""
        property string activeTarget: ""
        property string stage: ""
        property real progress: -1
        property string error: ""
        property string errorCode: ""
        property var missingDeps: []
        property string logPath: ""
        property bool shellRestartRecommended: false
        property var engine: ({
            installed: false,
            workerInstalled: false,
            hasSpatial3D: false,
            sourceRootAvailable: true,
            qtVersion: "6.11.0",
            installedQtVersion: "",
            updateAvailable: false,
            qtRebuildNeeded: false,
            missingRequiredDeps: [],
            missingOptionalDeps: []
        })
        property var services: []
        property int refreshes: 0
        property int updateChecks: 0
        property int engineInstalls: 0
        property int engineRebuilds: 0
        property var engineUninstalls: []
        property var installedServices: []
        property var updatedServices: []
        property var uninstalledServices: []
        property int cancellations: 0
        property int shellRestarts: 0
        signal changed()
        signal operationFinished(string action, string target, bool ok)
        function refresh() { refreshes++ }
        function checkUpdates() { updateChecks++ }
        function installEngine() { engineInstalls++ }
        function rebuildEngine() { engineRebuilds++ }
        function uninstallEngine(purge) { engineUninstalls.push(purge) }
        function installService(id) { installedServices.push(id) }
        function updateService(id) { updatedServices.push(id) }
        function uninstallService(id, purge) { uninstalledServices.push([id, purge]) }
        function cancel() { cancellations++ }
        function openLog() {}
        function restartShell() { shellRestarts++; shellRestartRecommended = false; return true }
    }
    QtObject {
        id: fakeStore
        property var music: ({available: true, installed: false, busy: false})
        property var apps: []
        property var widgets: []
        property var updateStatus: ({})
        property int updateCount: 0
        property int widgetUpdateCount: 0
        property bool developmentEnabled: false
        property var developmentApps: []
        function setDevelopmentEnabled(enabled) {
            developmentEnabled = enabled
            changed()
            return ""
        }
        function saveDevelopmentApp(configuration) {
            developmentApps = [appState("test:" + configuration.appId, {testPackage: true,
                name: configuration.name, catalogVersion: configuration.version, installed: false})]
            changed()
            return ""
        }
        property bool catalogBusy: false
        property bool catalogFetching: false
        property bool checkingWidgetUpdates: false
        property bool flatpakMissing: false
        property string catalogError: ""
        property string widgetCatalogError: ""
        property bool automaticUpdates: true
        property bool updateNotifications: true
        property bool anyBusy: false
        property bool hasActiveMutation: false
        property int refreshes: 0
        property int widgetRefreshes: 0
        property int appRefreshes: 0
        property int catalogRequests: 0
        property int widgetChecks: 0
        property string lastId: ""
        property int checks: 0
        property int updates: 0
        property int installs: 0
        property int opens: 0
        property int removals: 0
        property int cancellations: 0
        property int confirmations: 0
        property string confirmedPlan: ""
        property int widgetInstalls: 0
        property int widgetUpdates: 0
        property int widgetRemovals: 0
        property int widgetCancellations: 0
        signal changed()
        function checkAllUpdates() {
            catalogRequests++
            catalogBusy = true
            catalogFetching = true
            changed()
        }
        function checkWidgetUpdates() {
            widgetChecks++
            checkingWidgetUpdates = true
            catalogBusy = true
            catalogFetching = true
            changed()
        }
        function confirmPlan(id, planId) { confirmations++; lastId = id; confirmedPlan = planId }
        function refresh() { refreshes++ }
        function refreshApps() { appRefreshes++ }
        function refreshWidgets() { widgetRefreshes++ }
        function install(id) { installs++; lastId = id || "kmusic" }
        function open(id) { opens++; lastId = id || "kmusic" }
        function uninstall(id) { removals++; lastId = id || "kmusic" }
        function cancel(id) { cancellations++; lastId = id || "kmusic" }
        function checkUpdates(id) { checks++; lastId = id }
        function update(id) { updates++; lastId = id }
        function installWidget(id) { widgetInstalls++; lastId = id }
        function updateWidget(id) { widgetUpdates++; lastId = id }
        function uninstallWidget(id) { widgetRemovals++; lastId = id }
        property var importedIds: []
        function importedWidgetIds(id) { return importedIds }
        property bool importReplace: false
        signal widgetImportPrepared(var info)
        signal widgetImportFinished(string code, string detail)
        function prepareWidgetImport(file) { return true }
        function confirmWidgetImport(replace) { importReplace = replace; return true }
        function discardWidgetImport() {}
        function cancelWidget(id) { widgetCancellations++; lastId = id }
        property string openedRepository: ""
        function openRepository(id) { openedRepository = id }
        function openWidgetRepository(id) { openedRepository = id }
        function openLog() {}
    }
    Component {
        id: factory
        Settings.ServicesSettingsPage {
            width: 700
            height: implicitHeight
            selectedCategory: store ? 0 : 1
            colors: ({card: "#222222", primaryText: "#ffffff", secondaryText: "#aaaaaa", accent: Qt.rgba(10/255, 132/255, 1, 1)})
        }
    }
    function init() {
        fakeStore.developmentEnabled = false
        fakeStore.developmentApps = []
        bridge.starts = 0
        bridge.stops = 0
        bridge.cleanedIds = []
        fakeStore.importedIds = []
        fakeStore.importReplace = false
        I18n.language = "en"
        fakeStore.music = {available: true, installed: false, busy: false}
        fakeStore.installs = fakeStore.opens = fakeStore.removals = fakeStore.cancellations = 0
        fakeStore.confirmations = 0; fakeStore.confirmedPlan = ""
        fakeStore.hasActiveMutation = false
        fakeStore.catalogBusy = false
        fakeStore.catalogFetching = false
        fakeStore.catalogError = ""
        fakeStore.widgetCatalogError = ""
        fakeStore.checkingWidgetUpdates = false
        fakeStore.widgetChecks = 0
        fakeStore.flatpakMissing = false
        fakeStore.catalogRequests = 0
        fakeStore.appRefreshes = 0
        fakeStore.openedRepository = ""
        fakeStore.apps = []; fakeStore.widgets = []; fakeStore.widgetUpdateCount = 0
        fakeStore.anyBusy = false; fakeStore.lastId = ""; fakeStore.checks = fakeStore.updates = 0
        fakeStore.widgetInstalls = fakeStore.widgetUpdates = fakeStore.widgetRemovals = fakeStore.widgetCancellations = 0
        fakeStore.widgetRefreshes = 0
        fakeAiServices.busy = false
        fakeAiServices.checking = false
        fakeAiServices.action = ""
        fakeAiServices.activeTarget = ""
        fakeAiServices.stage = ""
        fakeAiServices.progress = -1
        fakeAiServices.error = ""
        fakeAiServices.errorCode = ""
        fakeAiServices.missingDeps = []
        fakeAiServices.logPath = ""
        fakeAiServices.shellRestartRecommended = false
        fakeAiServices.engine = {
            installed: false, workerInstalled: false, hasSpatial3D: false,
            sourceRootAvailable: true, qtVersion: "6.11.0", installedQtVersion: "",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        }
        fakeAiServices.services = []
        fakeAiServices.refreshes = fakeAiServices.updateChecks = 0
        fakeAiServices.engineInstalls = fakeAiServices.engineRebuilds = 0
        fakeAiServices.engineUninstalls = []
        fakeAiServices.installedServices = []
        fakeAiServices.updatedServices = []
        fakeAiServices.uninstalledServices = []
        fakeAiServices.cancellations = 0
        fakeAiServices.shellRestarts = 0
    }
    function snapshot(state) { bridge.wallpaperSnapshotChanged({spatialResources: state}) }

    function test_app_catalog_shows_progress_only_for_manual_checks() {
        fakeStore.apps = [appState("calculator")]
        fakeStore.catalogBusy = true
        fakeStore.catalogFetching = true
        const page = createTemporaryObject(factory, this, {store: fakeStore})
        const check = findChild(page, "appsCheckAllUpdates")
        verify(check)
        verify(!page.manualUpdateInProgress)

        fakeStore.catalogBusy = false
        fakeStore.catalogFetching = false
        fakeStore.changed()
        check.clicked()
        verify(page.manualUpdateInProgress)
        verify(findChild(page, "calculatorEntry").visible)

        fakeStore.catalogBusy = false
        fakeStore.catalogFetching = false
        fakeStore.changed()
        verify(page.manualUpdateInProgress, "a fast check leaves time to render progress")
        tryVerify(() => !page.manualUpdateInProgress)
    }

    function test_app_list_entry_refreshes_only_local_installation_state() {
        const page = createTemporaryObject(factory, this, {store: fakeStore})
        verify(page)
        tryCompare(fakeStore, "appRefreshes", 1)
        verify(page.visible)
        verify(page.enabled)
        page.selectedCategory = 2
        tryCompare(fakeStore, "widgetRefreshes", 1)
        compare(fakeStore.widgetChecks, 0)
        compare(fakeStore.appRefreshes, 1)
        page.selectedCategory = 0
        tryCompare(fakeStore, "appRefreshes", 2)
        page.visible = false
        wait(10)
        compare(fakeStore.appRefreshes, 2)
        page.visible = true
        tryCompare(fakeStore, "appRefreshes", 3)
        compare(fakeStore.catalogRequests, 0)
    }

    function test_plugin_check_has_its_own_progress_and_error() {
        const page = createTemporaryObject(factory, this, {store: fakeStore, selectedCategory: 2})
        const button = findChild(page, "widgetCatalogRefresh")
        compare(button.label, "Check for updates")
        verify(!page.manualUpdateInProgress)
        button.clicked()
        compare(fakeStore.widgetChecks, 1)
        compare(fakeStore.catalogRequests, 0)
        verify(button.loading)
        verify(page.manualUpdateInProgress)

        fakeStore.catalogBusy = false
        fakeStore.catalogFetching = false
        fakeStore.checkingWidgetUpdates = false
        fakeStore.widgetCatalogError = "GitHub release request failed"
        fakeStore.changed()
        tryVerify(() => !page.manualUpdateInProgress)
        verify(!button.loading)
        verify(findChild(page, "catalogErrorBanner").visible)
        page.selectedCategory = 0
        verify(!findChild(page, "catalogErrorBanner").visible)
    }

    function test_local_plugin_replace_and_uninstall_with_data_cleanup() {
        const page = createTemporaryObject(factory, this, {store: fakeStore, bridge: bridge, selectedCategory: 2})
        const importer = findChild(page, "widgetImportDialog")
        importer.inspect("file:///tmp/plugin.tgz")
        fakeStore.widgetImportPrepared({appId: "org.example.Widget", name: "Clock", version: "1.0.1", exists: true})
        tryCompare(importer, "opened", true)
        const confirm = findChild(importer.footer, "confirmWidgetImport")
        compare(confirm.label, "Replace")
        confirm.clicked()
        verify(fakeStore.importReplace)
        fakeStore.widgetImportFinished("", "")
        tryVerify(() => !importer.visible)

        fakeStore.importedIds = ["org.example.Widget"]
        page.openWidgetUninstall("org.example.Widget", "Clock")
        const uninstall = findChild(page, "widgetUninstallDialog")
        tryCompare(uninstall, "opened", true)
        const cleanup = findChild(uninstall.contentItem, "clearImportedWidgetData")
        verify(cleanup.visible)
        verify(!cleanup.checked)
        cleanup.checked = true
        findChild(uninstall.footer, "confirmWidgetUninstall").clicked()
        compare(bridge.cleanedIds, ["org.example.Widget"])
        compare(fakeStore.widgetRemovals, 0)
        bridge.importedWidgetDataCleared(true)
        compare(fakeStore.widgetRemovals, 1)
    }

    function test_rejected_plugin_archive_says_why() {
        const page = createTemporaryObject(factory, this, {store: fakeStore, bridge: bridge, selectedCategory: 2})
        const importer = findChild(page, "widgetImportDialog")
        const detail = findChild(importer.contentItem, "widgetImportDetail")
        importer.inspect("file:///tmp/plugin.tgz")
        fakeStore.widgetImportPrepared({code: "WIDGET_IMPORT_INVALID", detail: "metadata.json 'style' must be \"material\" or \"macos\""})
        tryCompare(importer, "opened", true)
        verify(detail.visible)
        compare(detail.text, "metadata.json 'style' must be \"material\" or \"macos\"")
        verify(!findChild(importer.footer, "confirmWidgetImport").enabled)
        // The next archive starts clean.
        importer.inspect("file:///tmp/plugin.tgz")
        verify(!detail.visible)
        importer.close()
    }

    function test_long_import_detail_scrolls_above_footer() {
        const page = createTemporaryObject(factory, this, {store: fakeStore, selectedCategory: 2})
        const importer = findChild(page, "widgetImportDialog")
        importer.inspect("file:///tmp/plugin.tgz")
        const message = "Missing or unsafe " + "a".repeat(8000) + ".qml"
        fakeStore.widgetImportPrepared({code: "WIDGET_IMPORT_INVALID", detail: message})
        tryCompare(importer, "opened", true)
        const view = importer.contentItem
        tryVerify(() => view.height > 0 && view.contentHeight > view.height)
        verify(importer.height <= importer.parent.height - 32)
        verify(importer.footer.mapToItem(importer.parent, 0, importer.footer.height).y <= importer.parent.height)
        view.contentY = view.contentHeight - view.height
        verify(view.atYEnd)
        importer.inspect("file:///tmp/another.tgz")
        compare(view.contentY, 0)
        importer.close()
    }

    function test_import_confirmation_failure() {
        const page = createTemporaryObject(factory, this, {store: fakeStore, selectedCategory: 2})
        const importer = findChild(page, "widgetImportDialog")
        importer.inspect("file:///tmp/plugin.tgz")
        fakeStore.widgetImportPrepared({appId: "org.example.Clock", name: "Clock", version: "1.0.0", exists: false})
        tryCompare(importer, "opened", true)
        const confirm = findChild(importer.footer, "confirmWidgetImport")
        confirm.clicked()
        fakeStore.widgetImportFinished("WIDGET_IMPORT_ROLLED_BACK", "Could not save local plugin installation record")
        verify(importer.opened && !confirm.enabled && !importer.working)
        const error = findChild(importer.contentItem, "widgetImportError")
        const detail = findChild(importer.contentItem, "widgetImportDetail")
        compare(error.text, "The plugin import failed. Changes were rolled back.")
        compare(detail.text, "Could not save local plugin installation record")
        verify(detail.visible)
        importer.inspect("file:///tmp/another.tgz")
        verify(!detail.visible)
        fakeStore.widgetImportPrepared({appId: "org.example.Clock", name: "Clock", version: "1.0.0", exists: true})
        confirm.clicked()
        fakeStore.widgetImportFinished("WIDGET_IMPORT_ROLLBACK_FAILED", "Could not restore the previous plugin")
        compare(error.text, "The plugin import failed. Check the installation before retrying.")
        compare(detail.text, "Could not restore the previous plugin")
        importer.close()
    }

    function test_native_qt_version_explains_incompatibility() {
        const page = createTemporaryObject(factory, this, {store: fakeStore})
        verify(page)
        const state = {format: "native-bundle", code: "NATIVE_QT_VERSION", qtVersion: "6.4.2"}
        for (const language of ["en", "zh-CN", "pt-BR"]) {
            I18n.language = language
            const text = page.appFailureText(state)
            verify(text.includes("6.4.2") && text.includes("6.8"))
            if (language === "zh-CN") verify(text.includes("没有自动安装"))
        }
    }

    function test_catalog_translation_fallback() {
        const page = createTemporaryObject(factory, this, {store: fakeStore})
        verify(page)
        const names = {en: "Notes", "zh-CN": "笔记", "pt-BR": "Notas"}
        I18n.language = "pt-BR"
        compare(page.localText(names, "Legacy"), "Notas")
        compare(page.catalogMessage("example: Catalog signature is invalid"), "A assinatura do catálogo é inválida")
        I18n.language = "zh-CN"
        compare(page.localText(names, "Legacy"), "笔记")
        compare(page.catalogMessage("Catalog signature is invalid"), "目录签名无效")
        compare(page.catalogMessage("nextkde: GitHub release request failed"), "无法连接到 GitHub，请检查网络连接后重试。")
        fakeStore.catalogError = "nextkde: unknown backend error\nnextkde (widgets): another unknown backend error"
        compare(findChild(page, "catalogErrorText").text, "无法刷新应用目录，请查看日志。")
        compare(page.developmentError("Invalid test package ID, name, icon, version or SHA-256"),
            "测试包的应用 ID、名称、图标、版本或 SHA-256 无效")
        compare(page.developmentError("unexpected backend response"), "操作失败，请查看日志。")
        compare(page.localText({en: "Third-party notes"}, "Legacy"), "Third-party notes")
        I18n.language = "en"
        compare(page.localText(names, "Legacy"), "Notes")
        compare(page.catalogMessage("nextkde: GitHub release request failed"), "Could not connect to GitHub. Check your network connection and try again.")
        compare(findChild(page, "catalogErrorText").text, "Could not refresh the app catalog. View the log for details.")
    }

    function test_developer_mode_keeps_official_apps_and_adds_from_form() {
        fakeStore.apps = [appState("calendar")]
        const page = createTemporaryObject(factory, this, {store: fakeStore, openSourcesOnCompleted: true})
        verify(page)
        const settings = findChild(page, "appUpdateSettingsDialog")
        tryCompare(settings, "opened", true)
        const toggle = findChild(page, "localDevelopmentToggle")
        compare(toggle.label, "Turn on")
        toggle.clicked()
        verify(fakeStore.developmentEnabled)
        compare(toggle.label, "Turn off")
        settings.close()
        tryCompare(settings, "opened", false)
        verify(findChild(page, "developmentModeBanner").visible)
        verify(findChild(page, "developmentAppsEmpty").visible)
        verify(findChild(page, "calendarEntry").visible)
        findChild(page, "addDevelopmentApp").clicked()
        const form = findChild(page, "developmentAppDialog")
        tryCompare(form, "opened", true)
        findChild(form.contentItem, "developerAppName").text = "Notes"
        findChild(form.contentItem, "developerAppId").text = "org.example.Notes"
        findChild(form.contentItem, "developerAppVersion").text = "1.0.0"
        findChild(form.contentItem, "developerAppReleaseUrl").text = "https://github.com/Example/Notes/releases/download/v1.0.0/notes.flatpak"
        findChild(form.contentItem, "developerAppSha256").text = "a".repeat(64)
        form.iconFile = "file:///tmp/notes.png"
        findChild(form.footer, "saveDevelopmentApp").clicked()
        tryCompare(form, "opened", false)
        verify(!findChild(page, "developmentAppsEmpty").visible)
        verify(findChild(page, "calendarEntry").visible)
        const action = findChild(page, "test:org.example.NotesAction")
        verify(action)
        tryCompare(action, "text", "Try install")
        action.clicked()
        compare(fakeStore.installs, 1)
        fakeStore.setDevelopmentEnabled(false)
        verify(!findChild(page, "developmentModeBanner").visible)
        verify(findChild(page, "calendarEntry").visible)
    }

    function test_action_waits_for_backend() {
        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.11.0", installedQtVersion: "6.11.0",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        }
        fakeAiServices.services = [{
            id: "spatial-wallpaper", version: "1.0.0", installedVersion: "1.0.0",
            installed: true, modelsReady: true, updateAvailable: false, engineUpgradeRequired: false
        }]
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1})
        verify(page)
        const action = findChild(page, "spatialServiceAction")
        verify(action)
        snapshot({available: true, enabled: false, ready: true})
        compare(action.text, "Enable")
        verify(action.enabled)
        verify(waitForRendering(page))
        mouseClick(action, action.width / 2, action.height / 2)
        compare(bridge.starts, 1)
        compare(action.text, "Enable") // no optimistic completion
        snapshot({available: true, enabled: false, busy: true, progress: 0.5})
        compare(action.enabled, false)
        compare(findChild(page, "spatialServiceProgress").value, 0.5)
        verify(waitForRendering(page))
        mouseClick(action, action.width / 2, action.height / 2)
        compare(bridge.starts, 1)
        snapshot({available: true, enabled: true, ready: true})
        compare(action.text, "Disable")
        action.forceActiveFocus()
        keyClick(Qt.Key_Space)
        compare(bridge.stops, 1)
        snapshot({available: true, enabled: false, ready: true})
        compare(action.text, "Enable")
        verify(waitForRendering(page))
        mouseClick(action, action.width / 2, action.height / 2)
        compare(bridge.starts, 2)
    }
    function test_unavailable_and_retry() {
        fakeAiServices.services = [{
            id: "spatial-wallpaper", version: "1.0.0", installedVersion: "",
            installed: false, modelsReady: false, updateAvailable: false, engineUpgradeRequired: false
        }]
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1})
        const action = findChild(page, "spatialServiceAction")
        compare(action.enabled, false)
        compare(action.text, "Install")

        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.11.0", installedQtVersion: "6.11.0",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        }
        fakeAiServices.services = [{
            id: "spatial-wallpaper", version: "1.0.0", installedVersion: "1.0.0",
            installed: true, modelsReady: true, updateAvailable: false, engineUpgradeRequired: false
        }]
        snapshot({available: true, enabled: false, error: "Download failed"})
        compare(findChild(page, "spatialServiceError").text, "Download failed. Check your connection and try again.")
        verify(findChild(page, "spatialServiceError").visible, "download errors remain visible after busy ends")
        snapshot({available: true, enabled: false, error: "Raw spatial backend exception"})
        I18n.language = "zh-CN"
        compare(findChild(page, "spatialServiceError").text, "空间壁纸服务未能完成操作，请重试。")
        I18n.language = "en"
        verify(action.enabled)
        verify(waitForRendering(page))
        mouseClick(action, action.width / 2, action.height / 2)
        compare(bridge.starts, 1)
        snapshot({available: true, busy: true, progress: -1})
        verify(findChild(page, "spatialServiceProgress").indeterminate)
        compare(findChild(page, "spatialServiceError").visible, false)
    }
    function test_no_bridge() {
        const page = createTemporaryObject(factory, this)
        compare(findChild(page, "spatialServiceAction").enabled, false)
        compare(findChild(page, "spatialServiceAction").text, "Install")
    }
    function test_appearance_data() {
        return [
            {tag: "light", language: "en", width: 700, colors: {card: "#ffffff", primaryText: "#1c1c1e", secondaryText: "#6d6d72", accent: Qt.rgba(0, 122/255, 1, 1)}},
            {tag: "dark", language: "zh-CN", width: 700, colors: {card: "#222222", primaryText: "#ffffff", secondaryText: "#aaaaaa", accent: Qt.rgba(10/255, 132/255, 1, 1)}},
            {tag: "narrow", language: "en", width: 420, colors: {card: "#ffffff", primaryText: "#1c1c1e", secondaryText: "#6d6d72", accent: Qt.rgba(0, 122/255, 1, 1)}}
        ]
    }
    function test_appearance(data) {
        I18n.language = data.language
        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.11.0", installedQtVersion: "6.11.0",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        }
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1, colors: data.colors, width: data.width})
        snapshot({available: true, enabled: false, ready: false})
        verify(waitForRendering(page))
        const action = findChild(page, "spatialServiceAction")
        const corner = action.mapToItem(page, action.width, action.height)
        verify(corner.x <= page.width)
        verify(corner.y <= page.height)
        grabImage(page).save("extensions-" + data.tag + ".png")
    }
    function appState(id, extra) {
        return Object.assign({id: id, name: id, description: "", available: true, statusKnown: true, managed: true, installed: true, busy: false, version: "1.0", latestVersion: "2.0", updateAvailable: false}, extra || {});
    }
    function appDetails(page, id) {
        for (const appId of page.appIds) {
            const other = findChild(page, appId + "Entry").detailsDialog;
            if (other && appId !== id) other.close();
        }
        const dialog = findChild(page, id + "Entry").detailsDialog;
        verify(dialog);
        if (!dialog.visible) {
            findChild(page, id + "ActionDetails").clicked();
            tryCompare(dialog, "opened", true);
        }
        return dialog;
    }
    function appControl(page, id, suffix) {
        const control = findChild(appDetails(page, id).contentItem, id + suffix);
        verify(control, id + suffix);
        return control;
    }
    function test_details_pointer_keyboard_and_navigation() {
        fakeStore.apps = [appState("calculator")];
        const page = createTemporaryObject(factory, this, {store: fakeStore});
        const row = findChild(page, "calculatorEntry");
        const title = findChild(page, "calculatorActionDetails");
        const action = findChild(page, "calculatorAction");
        const dialog = row.detailsDialog;
        verify(waitForRendering(page));
        mouseClick(row, 22, row.height / 2);
        tryCompare(dialog, "opened", true, 1000, "artwork area opens details");
        dialog.close();
        tryCompare(dialog, "visible", false);
        mouseClick(action, action.width / 2, action.height / 2);
        compare(fakeStore.opens, 1);
        compare(dialog.visible, false, "primary action does not open details");
        fakeStore.anyBusy = true;
        mouseClick(action, action.width / 2, action.height / 2);
        compare(fakeStore.opens, 1);
        compare(dialog.visible, false, "disabled action does not fall through to details");
        fakeStore.anyBusy = false;
        mouseClick(title, title.width / 2, title.height / 2);
        tryCompare(dialog, "opened", true);
        compare(fakeStore.checks, 0, "known version needs no implicit request");
        const open = findChild(dialog.contentItem, "calculatorDetailsAction");
        mouseClick(open, open.width / 2, open.height / 2);
        compare(fakeStore.opens, 2);
        mouseClick(page, 4, 4);
        tryCompare(dialog, "visible", false);
        title.forceActiveFocus();
        keyClick(Qt.Key_Space);
        tryCompare(dialog, "opened", true);
        dialog.forceActiveFocus();
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
        appDetails(page, "calculator");
        page.visible = false;
        tryCompare(dialog, "visible", false, 1000, "navigation closes the overlay");
    }
    function test_details_repository_and_install_confirmation() {
        const repository = "https://github.com/NextKde/kos-calculator";
        fakeStore.apps = [appState("calculator", {installed:false, latestVersion:"", repository:repository})];
        const page = createTemporaryObject(factory, this, {store:fakeStore});
        const dialog = appDetails(page, "calculator");
        compare(fakeStore.checks, 0);
        verify(!findChild(dialog.contentItem, "calculatorCheckUpdates"));
        fakeStore.catalogBusy = true;
        fakeStore.changed();
        fakeStore.catalogBusy = false;
        fakeStore.changed();
        compare(fakeStore.checks, 0);
        const link = findChild(dialog.contentItem, "calculatorRepositoryLink");
        verify(link.visible);
        compare(link.text, repository);
        mouseClick(link, link.width / 2, link.height / 2);
        compare(fakeStore.openedRepository, "calculator");
        fakeStore.apps = [appState("calculator", {installed:false, latestVersion:"2.0"})];
        verify(!link.visible);
        const action = findChild(dialog.contentItem, "calculatorDetailsAction");
        mouseClick(action, action.width / 2, action.height / 2);
        compare(fakeStore.installs, 1);
        fakeStore.apps = [planState("from-details")];
        fakeStore.changed();
        const plan = findChild(page, "flatpakPlanDialog");
        tryCompare(plan, "opened", true);
        compare(fakeStore.confirmations, 0);
        plan.forceActiveFocus();
        keyClick(Qt.Key_Escape);
        tryCompare(plan, "visible", false);
        compare(fakeStore.confirmations, 0, "closing a plan never installs");
        verify(dialog.visible, "details remains available after dismissing a plan");
        dialog.close();
        fakeStore.apps = [appState("calculator", {latestVersion:"", backend:"flatpak-unavailable"})];
        appDetails(page, "calculator");
        compare(fakeStore.checks, 0, "unavailable publisher does not request updates");
    }
    function test_details_layout_data() {
        return [
            {tag:"light", language:"en", dark:false},
            {tag:"dark", language:"zh-CN", dark:true},
            {tag:"portuguese", language:"pt-BR", dark:false}
        ];
    }
    function test_details_layout(data) {
        I18n.language = data.language;
        fakeStore.apps = [appState("calculator", {name:"Calculator", description:"A desktop calculator",
            backend:"flatpak", scope:"user", origin:"github", bundleManaged:true, canCheckUpdates:true,
            code:"RATE_LIMITED", busy:true, stage:"download", progress:0.5, elapsedSeconds:12,
            dependencies:Array.from({length:32}, (_, index) => "Required component " + (index + 1))})];
        const page = createTemporaryObject(factory, this, {store:fakeStore,
            colors:{dark:data.dark, card:data.dark?"#222222":"#ffffff", primaryText:data.dark?"#ffffff":"#1c1c1e",
                secondaryText:data.dark?"#aaaaaa":"#6d6d72", accent:Qt.rgba(0,122/255,1,1)}});
        const dialog = appDetails(page, "calculator");
        verify(waitForRendering(page));
        verify(dialog.height <= height - 32);
        verify(dialog.width <= width - 32);
        verify(dialog.contentItem.contentHeight > dialog.contentItem.height, "long details can scroll");
        verify(waitForRendering(page));
        grabImage(dialog.contentItem.parent).save("extensions-details-" + data.tag + ".png");
        const cancel = findChild(dialog.contentItem, "calculatorActionSecondary");
        dialog.contentItem.contentY = dialog.contentItem.contentHeight - dialog.contentItem.height;
        verify(waitForRendering(page));
        mouseClick(cancel, cancel.width/2, cancel.height/2);
        compare(fakeStore.cancellations, 1, "cancel remains reachable in scrolled details");
    }
    function test_multi_app_actions_and_busy() {
        fakeStore.apps = [appState("calendar", {installed: false}), appState("calculator"), appState("weather"), appState("listenfree", {updateAvailable: true})];
        const page = createTemporaryObject(factory, this, {store: fakeStore});
        tryVerify(function() { return !!findChild(page, "calendarAction") });
        findChild(page, "calendarAction").clicked();
        compare(fakeStore.lastId, "calendar"); compare(fakeStore.installs, 1);
        // Install first prepares a plan. Dismissing it must not confirm deployment.
        fakeStore.apps = [appState("calendar", {installed: false, flatpak: {plan: {planId: "first", operation: "install"}}}), appState("calculator"), appState("weather"), appState("listenfree", {updateAvailable: true})];
        fakeStore.changed();
        const installation = findChild(page, "flatpakPlanDialog");
        tryCompare(installation, "visible", true);
        compare(fakeStore.confirmations, 0);
        installation.reject();
        tryCompare(installation, "visible", false);
        tryCompare(page, "planId", "");
        compare(fakeStore.confirmations, 0);
        fakeStore.changed();
        compare(installation.visible, false); // a dismissed plan stays dismissed
        findChild(page, "calendarAction").clicked();
        fakeStore.apps = [appState("calendar", {installed: false, flatpak: {plan: {planId: "second", operation: "install"}}}), appState("calculator"), appState("weather"), appState("listenfree", {updateAvailable: true})];
        fakeStore.changed();
        tryCompare(installation, "visible", true);
        findChild(installation, "flatpakPlanConfirm").clicked();
        compare(fakeStore.lastId, "calendar"); compare(fakeStore.confirmations, 1);
        compare(fakeStore.confirmedPlan, "second");
        tryCompare(page, "planId", "");
        findChild(page, "weatherAction").clicked(); compare(fakeStore.lastId, "weather"); compare(fakeStore.opens, 1);
        compare(findChild(page, "listenfreeAction").text, "Update");
        findChild(page, "listenfreeAction").clicked(); compare(fakeStore.lastId, "listenfree"); compare(fakeStore.updates, 1);
        const update = appControl(page, "listenfree", "DetailsAction");
        compare(update.text, "Update");
        update.clicked(); compare(fakeStore.lastId, "listenfree"); compare(fakeStore.updates, 2);
        appControl(page, "weather", "ActionSecondary").clicked();
        const dialog = findChild(page, "appUninstallDialog"); verify(dialog.visible); compare(fakeStore.removals, 0);
        dialog.accept(); compare(fakeStore.lastId, "weather"); compare(fakeStore.removals, 1);
        fakeStore.anyBusy = true;
        compare(findChild(page, "calendarAction").enabled, false);
        compare(appControl(page, "calculator", "DetailsAction").enabled, false);
        fakeStore.apps = [appState("calendar", {busy: true, stage: "build"}), appState("calculator")];
        tryCompare(appControl(page, "calendar", "Status"), "text", "Building from source…");
        appControl(page, "calendar", "ActionSecondary").clicked(); compare(fakeStore.lastId, "calendar"); compare(fakeStore.cancellations, 1);
    }
    function test_multi_app_offline_and_external() {
        fakeStore.apps = [appState("weather", {code: "RATE_LIMITED"}), appState("calculator", {managed: false, code: "EXTERNALLY_MANAGED", message: "Executable already supplied by another installation"})];
        const page = createTemporaryObject(factory, this, {store: fakeStore, width: 420});
        verify(appControl(page, "weather", "Error"));
        compare(appControl(page, "weather", "Error").text, "GitHub request limit reached. Try again later.");
        compare(findChild(page, "weatherAction").text, "Open"); verify(findChild(page, "weatherAction").enabled);
        compare(appControl(page, "calculator", "Error").visible, false);
        compare(appControl(page, "calculator", "ActionSecondary").visible, false);
        compare(appControl(page, "calculator", "DetailsAction").text, "Open");
        verify(appControl(page, "calculator", "Status").text.indexOf("Installed outside Settings") === 0);
        compare(appControl(page, "weather", "Version").text, "Installed: 1.0 · Latest: 2.0");
    }

    function planState(planId, busy) {
        return appState("calculator", {name: "Calculator", installed: false, busy: !!busy,
            flatpak: {known: true, busy: !!busy, plan: {planId: planId, operation: "install", version: "0.2.2",
                operationSet: [{role: "application", downloadBytes: 1024}, {role: "runtime", downloadBytes: 2048}]}}});
    }
    function test_cached_plan_does_not_open_on_navigation_or_refresh() {
        fakeStore.apps = [planState("cached")];
        let page = factory.createObject(this, {store: fakeStore});
        verify(page);
        fakeStore.changed();
        const dialog = findChild(page, "flatpakPlanDialog");
        compare(dialog.visible, false);
        page.destroy();
        wait(0);
        page = createTemporaryObject(factory, this, {store: fakeStore});
        fakeStore.changed();
        compare(findChild(page, "flatpakPlanDialog").visible, false);
    }
    function test_escape_then_reenter_requires_another_install_click() {
        fakeStore.apps = [planState("")];
        let page = factory.createObject(this, {store: fakeStore});
        verify(page);
        findChild(page, "calculatorAction").clicked();
        fakeStore.apps = [planState("first")];
        fakeStore.changed();
        let dialog = findChild(page, "flatpakPlanDialog");
        tryCompare(dialog, "visible", true);
        verify(dialog.height < 440, "confirmation follows content height");
        grabImage(dialog.contentItem.parent).save("flatpak-plan-confirmation.png");
        dialog.forceActiveFocus();
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
        compare(fakeStore.confirmations, 0);
        page.destroy();
        wait(0);
        page = createTemporaryObject(factory, this, {store: fakeStore});
        fakeStore.changed();
        dialog = findChild(page, "flatpakPlanDialog");
        compare(dialog.visible, false);
        findChild(page, "calculatorAction").clicked();
        fakeStore.changed();
        compare(dialog.visible, false); // cached first plan cannot satisfy a new click
        fakeStore.apps = [planState("second")];
        fakeStore.changed();
        tryCompare(dialog, "visible", true);
        findChild(dialog, "flatpakPlanConfirm").clicked();
        compare(fakeStore.confirmations, 1);
        compare(fakeStore.confirmedPlan, "second");
    }
    function test_leaving_during_preparation_does_not_open_on_return() {
        fakeStore.apps = [planState("")];
        let page = factory.createObject(this, {store: fakeStore});
        findChild(page, "calculatorAction").clicked();
        fakeStore.apps = [planState("", true)];
        fakeStore.changed();
        page.destroy();
        wait(0);
        page = createTemporaryObject(factory, this, {store: fakeStore});
        fakeStore.apps = [planState("late")];
        fakeStore.changed();
        compare(findChild(page, "flatpakPlanDialog").visible, false);
    }
    function test_busy_catalog_explains_unknown_installation_without_duplicate_error() {
        I18n.language = "zh-CN";
        fakeStore.apps = [appState("calendar", {statusKnown: false, catalogApproved: true,
            code: "FLATPAK_UNAVAILABLE", message: "The application state is unknown or conflicts with another installation.",
            flatpak: {known: false, error: "Application source configuration is busy"}})];
        const page = createTemporaryObject(factory, this, {store: fakeStore});
        const status = appControl(page, "calendar", "Status");
        const error = appControl(page, "calendar", "Error");
        compare(status.text, "应用目录正在使用中，请稍后重试。");
        verify(!error.visible);

        fakeStore.apps = [appState("calendar", {code: "FLATPAK_UNAVAILABLE", message: "Internal worker detail"})];
        fakeStore.changed();
        verify(error.visible);
        compare(error.text, "Flatpak 无法确认此应用的安装状态。请检查安装后重试。");
        fakeStore.apps = [appState("calendar", {code: "FLATPAK_FAILED", message: "Raw Flatpak failure"})];
        fakeStore.changed();
        compare(error.text, "Flatpak 未能完成操作，请查看日志。");
        I18n.language = "pt-BR";
        compare(error.text, "O Flatpak não conseguiu concluir a operação. Consulte o log para mais detalhes.");
        fakeStore.apps = [appState("calendar", {code: "UNKNOWN_FAILURE", message: "Internal worker detail"})];
        fakeStore.changed();
        compare(error.text, "A operação falhou. Consulte o log para mais detalhes.");
    }
    function test_missing_flatpak_shows_actionable_error_and_retry() {
        I18n.language = "zh-CN";
        const page = createTemporaryObject(factory, this, {store: fakeStore});
        const banner = findChild(page, "flatpakMissingBanner");
        verify(banner);
        verify(!banner.visible);
        fakeStore.flatpakMissing = true;
        fakeStore.changed();
        verify(banner.visible);
        verify(findChild(banner, "flatpakMissingText").text.indexOf("未安装 Flatpak") === 0);

        fakeStore.apps = [appState("calculator", {installed: false, available: false, statusKnown: false,
            flatpak: {known: false, error: "missing", errorCode: "FLATPAK_NOT_INSTALLED"}})];
        fakeStore.changed();
        verify(appControl(page, "calculator", "Status").text.indexOf("未安装 Flatpak") === 0);
        verify(!findChild(page, "calculatorAction").enabled);
        const before = fakeStore.refreshes;
        appControl(page, "calculator", "RecheckEnvironment").clicked();
        compare(fakeStore.refreshes, before + 1);
        fakeStore.flatpakMissing = false;
        fakeStore.changed();
        verify(!banner.visible);
    }
    function test_plugins_tab_install_update_and_uninstall() {
        fakeStore.widgets = [{
            id: "clock",
            appId: "org.nextkde.example.clock",
            name: "Clock",
            description: "Desktop and Dock clock plugin",
            repository: "https://github.com/NextKde/clock-widget",
            repositoryPath: "NextKde/clock-widget",
            installed: false,
            managed: false,
            available: true,
            catalogActive: true,
            catalogApproved: true,
            busy: false,
            latestVersion: "1.0.0",
            catalogVersion: "1.0.0",
            updateAvailable: false
        }];
        const page = createTemporaryObject(factory, this, {store: fakeStore, selectedCategory: 2});
        verify(page);
        compare(page.selectedCategory, 2);
        const action = findChild(page, "clockWidgetAction");
        verify(action);
        compare(action.text, "Install");
        action.clicked();
        compare(fakeStore.widgetInstalls, 1);
        compare(fakeStore.lastId, "clock");

        // Update available triggers updateWidget.
        fakeStore.widgets = [{
            id: "clock",
            appId: "org.nextkde.example.clock",
            name: "Clock",
            description: "Desktop and Dock clock plugin",
            repository: "https://github.com/NextKde/clock-widget",
            repositoryPath: "NextKde/clock-widget",
            installed: true,
            managed: true,
            available: true,
            catalogActive: true,
            catalogApproved: true,
            busy: false,
            version: "1.0.0",
            latestVersion: "1.1.0",
            catalogVersion: "1.1.0",
            invalidReason: "Raw widget validation error",
            updateAvailable: true
        }];
        fakeStore.widgetUpdateCount = 1;
        fakeStore.changed();
        compare(findChild(page, "widgetCatalogSummary").text, "1 plugin has an update");
        compare(action.text, "Update");
        action.clicked();
        compare(fakeStore.widgetUpdates, 1);

        // Details dialog opens the uninstall confirmation.
        const widgetDetails = findChild(page, "clockWidgetEntry").detailsDialog;
        widgetDetails.open();
        tryCompare(widgetDetails, "opened", true);
        verify(!findChild(widgetDetails.contentItem, "clockWidgetUpdate"));
        const detailsUpdate = findChild(widgetDetails.contentItem, "clockWidgetDetailsAction");
        compare(detailsUpdate.text, "Update");
        detailsUpdate.clicked();
        compare(fakeStore.widgetUpdates, 2);
        I18n.language = "zh-CN";
        compare(findChild(widgetDetails.contentItem, "clockWidgetError").text, "已安装的插件未通过校验。");
        compare(findChild(widgetDetails.contentItem, "clockWidgetErrorDetail").text, "Raw widget validation error");
        findChild(widgetDetails.contentItem, "clockWidgetActionSecondary").clicked();
        const dialog = findChild(page, "widgetUninstallDialog");
        verify(dialog.visible);
        dialog.accept();
        compare(fakeStore.widgetRemovals, 1);
        compare(fakeStore.lastId, "clock");
    }
    function test_widget_operation_and_validation_errors() {
        const widget = {id: "clock", name: "Clock", installed: false, available: true, catalogApproved: true}
        fakeStore.widgets = [widget]
        const page = createTemporaryObject(factory, this, {store: fakeStore, selectedCategory: 2})
        page.openWidgetDetails("clock")
        const dialog = findChild(page, "clockWidgetEntry").detailsDialog
        tryCompare(dialog, "opened", true)
        const action = findChild(dialog.contentItem, "clockWidgetDetailsAction")
        const detail = findChild(dialog.contentItem, "clockWidgetErrorDetail")
        const validation = findChild(dialog.contentItem, "clockWidgetValidationError")
        action.clicked()
        compare(fakeStore.widgetInstalls, 1)
        fakeStore.widgets = [Object.assign({}, widget, {code: "INVALID_PACKAGE", message: "Missing <b>Widget.qml</b>"})]
        verify(detail.visible)
        compare(detail.textFormat, Text.PlainText)
        compare(detail.text, "Missing <b>Widget.qml</b>")
        const installed = Object.assign({}, widget, {installed: true, managed: true, updateAvailable: true,
            invalidReason: "Missing Snapshot.qml"})
        fakeStore.widgets = [installed]
        action.clicked()
        compare(fakeStore.widgetUpdates, 1)
        fakeStore.widgets = [Object.assign({}, installed, {code: "INVALID_PACKAGE", message: "Invalid release"})]
        compare(detail.text, "Invalid release")
        verify(validation.visible && validation.text.includes(installed.invalidReason))
        fakeStore.widgets = [Object.assign({}, installed, {code: "CANCELLED", message: "Operation cancelled"})]
        verify(!detail.visible && validation.visible)
        fakeStore.widgets = [Object.assign({}, installed, {code: "INVALID_PACKAGE", message: installed.invalidReason})]
        verify(!detail.visible && validation.visible)
        action.clicked()
        fakeStore.widgets = [Object.assign({}, installed, {invalidReason: "", updateAvailable: false})]
        verify(!detail.visible && !validation.visible)
        verify(!findChild(dialog.contentItem, "clockWidgetError").visible)
        dialog.close()
    }

    function test_loading_spinner_and_disabled_feedback() {
        fakeStore.apps = [
            appState("calculator", {busy: true, stage: "check-update"}),
            appState("weather", {busy: false})
        ];
        fakeStore.anyBusy = true;
        const page = createTemporaryObject(factory, this, {store: fakeStore});
        verify(page);
        const calcEntry = findChild(page, "calculatorEntry");
        const weatherEntry = findChild(page, "weatherEntry");
        verify(calcEntry);
        verify(weatherEntry);
        compare(calcEntry.enabled, true);
        compare(weatherEntry.enabled, false);
        compare(calcEntry.actionLoading, true);
        compare(calcEntry.actionText, "Checking…");
        compare(calcEntry.actionEnabled, false);
        const calcSpinner = findChild(calcEntry, "calculatorActionSpinner");
        verify(calcSpinner);
        compare(calcSpinner.visible, true);
        compare(weatherEntry.actionLoading, false);
        compare(weatherEntry.actionEnabled, false);
        compare(weatherEntry.actionAvailable, false);
        const weatherSpinner = findChild(weatherEntry, "weatherActionSpinner");
        verify(weatherSpinner);
        compare(weatherSpinner.visible, false);

        fakeStore.anyBusy = false;
        fakeStore.catalogBusy = true;
        fakeStore.changed();
        compare(calcEntry.enabled, false);
        compare(weatherEntry.enabled, false);
        const appsCheck = findChild(page, "appsCheckAllUpdates");
        const pluginsRefresh = findChild(page, "widgetCatalogRefresh");
        verify(appsCheck);
        verify(pluginsRefresh);
        compare(appsCheck.loading, false);
        compare(appsCheck.label, "Check all updates");
        fakeStore.catalogFetching = true;
        compare(appsCheck.loading, true);
        compare(appsCheck.label, "Checking for updates…");
        compare(appsCheck.enabled, false);
        compare(appsCheck.hoverEnabled, false);
        compare(pluginsRefresh.loading, false);
        compare(pluginsRefresh.enabled, false);
        compare(pluginsRefresh.hoverEnabled, false);

        fakeStore.catalogBusy = false;
        fakeStore.catalogFetching = false;
        fakeStore.apps = [appState("calculator", {statusKnown: false, busy: false})];
        fakeStore.changed();
        const unknownEntry = findChild(page, "calculatorEntry");
        verify(unknownEntry);
        compare(unknownEntry.actionLoading, true);
        compare(unknownEntry.actionText, "Checking…");

        fakeStore.apps = [appState("calculator", {busy: true, stage: "cancelling"})];
        fakeStore.changed();
        const dialog = appDetails(page, "calculator");
        const secondary = findChild(dialog.contentItem, "calculatorActionSecondary");
        verify(secondary);
        compare(secondary.loading, true);
        compare(secondary.label, "Cancelling…");
    }

    function test_ai_engine_missing_deps_and_rebuild() {
        fakeAiServices.errorCode = "MISSING_DEPS";
        fakeAiServices.missingDeps = ["opencv4", "cmake"];
        fakeAiServices.services = [{
            id: "spatial-wallpaper",
            version: "1.0.0",
            installed: false,
            modelsReady: false,
            updateAvailable: false,
            engineUpgradeRequired: false
        }];
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1});
        verify(page);
        const engineAction = findChild(page, "aiEngineAction");
        verify(engineAction);
        compare(engineAction.text, "Install");
        compare(engineAction.enabled, false);
        const missing = findChild(page, "aiEngineMissingDeps");
        verify(missing.visible);
        verify(missing.text.indexOf("opencv4, cmake") >= 0);
        const spatialAction = findChild(page, "spatialServiceAction");
        compare(spatialAction.text, "Install");
        compare(spatialAction.enabled, false);

        fakeAiServices.missingDeps = [];
        fakeAiServices.errorCode = "";
        verify(engineAction.enabled);
        engineAction.clicked();
        compare(fakeAiServices.engineInstalls, 1);

        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.11.2", installedQtVersion: "6.11.0",
            updateAvailable: false, qtRebuildNeeded: true,
            missingRequiredDeps: [], missingOptionalDeps: []
        };
        compare(engineAction.text, "Rebuild");
        engineAction.clicked();
        compare(fakeAiServices.engineRebuilds, 1);
    }

    function test_ai_service_install_update_and_uninstall_purge_checkbox() {
        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.11.2", installedQtVersion: "6.11.2",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        };
        fakeAiServices.services = [{
            id: "spatial-wallpaper",
            version: "1.0.0",
            installedVersion: "",
            installed: false,
            modelsReady: false,
            updateAvailable: false,
            engineUpgradeRequired: false,
            generatedBytes: 1024
        }];
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1});
        verify(page);
        snapshot({available: true, enabled: false, ready: false});
        const spatialAction = findChild(page, "spatialServiceAction");
        compare(spatialAction.text, "Install");
        verify(spatialAction.enabled);
        const startsBeforeInstall = bridge.starts;
        spatialAction.clicked();
        compare(fakeAiServices.installedServices, ["spatial-wallpaper"]);
        fakeAiServices.operationFinished("install-service", "spatial-wallpaper", true);
        compare(bridge.starts, startsBeforeInstall + 1);

        fakeAiServices.services = [{
            id: "spatial-wallpaper",
            version: "2.0.0",
            installedVersion: "1.0.0",
            installed: true,
            modelsReady: true,
            updateAvailable: true,
            engineUpgradeRequired: false,
            generatedBytes: 1024
        }];
        compare(spatialAction.text, "Update");
        spatialAction.clicked();
        compare(fakeAiServices.updatedServices, ["spatial-wallpaper"]);

        // Open details dialog and uninstall with purgeModels checkbox checked
        findChild(page, "spatialServiceActionDetails").clicked();
        const detailsDialog = findChild(page, "spatialDetailsDialog");
        tryCompare(detailsDialog, "opened", true);
        const uninstallBtn = findChild(detailsDialog.footer, "spatialServiceUninstall");
        tryVerify(() => uninstallBtn.visible);
        uninstallBtn.clicked();
        const dialog = findChild(page, "aiUninstallDialog");
        tryCompare(dialog, "opened", true);
        const purgeBox = findChild(dialog.contentItem, "aiPurgeModelsCheckbox");
        verify(purgeBox);
        compare(purgeBox.checked, false);
        purgeBox.checked = true;
        findChild(dialog.footer, "confirmAiUninstall").clicked();
        compare(bridge.stops, 1);
        compare(fakeAiServices.uninstalledServices.length, 1);
        compare(fakeAiServices.uninstalledServices[0][0], "spatial-wallpaper");
        compare(fakeAiServices.uninstalledServices[0][1], true);
    }

    function test_ai_cancel_and_error_localization() {
        fakeAiServices.busy = true;
        fakeAiServices.activeTarget = "engine";
        fakeAiServices.stage = "Downloading ONNX Runtime SDK";
        fakeAiServices.progress = 0.4;
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1});
        verify(page);
        const engCancel = findChild(page, "aiEngineCancel");
        tryVerify(() => engCancel.visible);
        engCancel.clicked();
        compare(fakeAiServices.cancellations, 1);

        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.12.0", installedQtVersion: "6.12.0",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        };
        fakeAiServices.activeTarget = "spatial-wallpaper";
        fakeAiServices.stage = "Downloading model (1/2)";
        const svcCancel = findChild(page, "spatialServiceCancel");
        tryVerify(() => svcCancel.visible);
        svcCancel.clicked();
        compare(fakeAiServices.cancellations, 2);

        fakeAiServices.busy = false;
        fakeAiServices.errorCode = "DOWNLOAD_TIMEOUT";
        fakeAiServices.error = "timed out";
        I18n.language = "zh-CN";
        compare(findChild(page, "spatialServiceError").text, "下载超时，请检查网络连接或代理后重试。");
        fakeAiServices.errorCode = "CHECKSUM_MISMATCH";
        compare(findChild(page, "spatialServiceError").text, "下载文件校验失败，请重试。");
    }

    function test_ai_shell_restart_banner_and_auto_dialog() {
        fakeAiServices.engine = {
            installed: true, workerInstalled: true, hasSpatial3D: true,
            sourceRootAvailable: true, qtVersion: "6.11.2", installedQtVersion: "6.11.2",
            updateAvailable: false, qtRebuildNeeded: false,
            missingRequiredDeps: [], missingOptionalDeps: []
        };
        const page = createTemporaryObject(factory, this, {bridge: bridge, aiServices: fakeAiServices, selectedCategory: 1});
        verify(page);

        fakeAiServices.shellRestartRecommended = true;
        const banner = findChild(page, "aiShellRestartBanner");
        verify(banner);
        tryVerify(() => banner.visible);

        fakeAiServices.operationFinished("install-engine", "engine", true);
        const dialog = findChild(page, "aiShellRestartDialog");
        verify(dialog);
        tryCompare(dialog, "opened", true);
        findChild(dialog.footer, "aiShellRestartLater").clicked();
        tryCompare(dialog, "opened", false);
        compare(fakeAiServices.shellRestarts, 0);

        findChild(page, "aiRestartShellButton").clicked();
        compare(fakeAiServices.shellRestarts, 1);
        compare(fakeAiServices.shellRestartRecommended, false);
        tryVerify(() => !banner.visible);
    }
}
