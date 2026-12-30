import "../../../shared/qml/i18n"
import QtQuick
import "../../../shared/qml/foundation" as Foundation
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Dialogs as Platform
import QtQuick.Layouts
import "../components" as Controls
import "AppStoreMessages.mjs" as Messages

GridLayout {
    id: page
    property var bridge: null
    property var store: null
    property var aiServices: null
    property bool openSourcesOnCompleted: false
    signal sourcesOpened()
    // Keep delegate identity stable while per-app status queries finish.
    property var appIds: []
    property var widgetIds: []
    readonly property bool developmentEnabled: !!(store && store.developmentEnabled)
    readonly property var developmentApps: developmentEnabled ? store.developmentApps || [] : []
    readonly property var officialApps: store ? store.apps || [] : []
    readonly property var widgets: store ? store.widgets || [] : []
    readonly property int appUpdateCount: officialApps.filter(app => app.updateAvailable).length
    readonly property int widgetUpdateCount: widgets.filter(widget => widget.updateAvailable).length
    readonly property var allApps: officialApps.concat(developmentApps)
    readonly property var appById: {
        const apps = allApps;
        const map = {};
        for (let i = 0; i < apps.length; ++i)
            map[apps[i].id] = apps[i];
        return map;
    }
    readonly property var widgetById: {
        const map = {};
        for (let i = 0; i < widgets.length; ++i)
            map[widgets[i].id] = widgets[i];
        return map;
    }

    function syncAppIds() {
        const apps = officialApps;
        const ids = [];
        for (let i = 0; i < apps.length; ++i)
            ids.push(apps[i].id);
        if (JSON.stringify(ids) !== JSON.stringify(appIds)) appIds = ids;
    }
    function syncWidgetIds() {
        const ids = [];
        for (let i = 0; i < widgets.length; ++i)
            ids.push(widgets[i].id);
        if (JSON.stringify(ids) !== JSON.stringify(widgetIds)) widgetIds = ids;
    }
    onOfficialAppsChanged: syncAppIds()
    onWidgetsChanged: syncWidgetIds()
    onStoreChanged: Qt.callLater(page.refreshVisibleList)

    property var colors
    readonly property color accentColor: colors && colors.accent !== undefined ? colors.accent : "#0a84ff"
    readonly property color secondaryColor: colors && colors.secondaryText !== undefined ? colors.secondaryText : "#6d6d72"
    readonly property color errorColor: (colors && colors.dark) ? "#ff6961" : "#d92d20"
    property var resources: ({})
    readonly property string errorText: Messages.spatialError(I18n, resources.error || "")
    property string requestedApp: ""
    property alias selectedCategory: categoryTabs.currentIndex
    property alias planAppId: planDialog.planAppId
    property alias planId: planDialog.planId
    property alias planData: planDialog.planData
    // A cached plan is data, not a request to show a dialog. Only a click in
    // this page can wait for a fresh plan; navigation destroys that intent.
    property var pendingPlanRequest: null
    property bool manualAppCheck: false
    property bool manualUpdateRequested: false
    property bool appsUpToDateFlash: false
    readonly property bool catalogBusy: !!(store && store.catalogBusy)
    readonly property bool checkingWidgetUpdates: !!(store && store.checkingWidgetUpdates)
    readonly property bool manualUpdateInProgress: updateFeedbackTimer.running || (manualUpdateRequested && catalogBusy)

    Timer {
        id: updateFeedbackTimer
        interval: 350
    }
    Timer {
        id: appsUpToDateTimer
        interval: 2500
        repeat: false
        onTriggered: page.appsUpToDateFlash = false
    }
    function startManualUpdate() {
        manualUpdateRequested = true;
        updateFeedbackTimer.restart();
        if (selectedCategory === 0) {
            appsUpToDateFlash = false;
            appsUpToDateTimer.stop();
            store.checkAllUpdates();
            manualAppCheck = catalogBusy;
        } else {
            store.checkWidgetUpdates();
        }
        if (!catalogBusy) manualUpdateRequested = false;
    }
    function requestPlan(app, updating) {
        if (!store || store.anyBusy) return;
        const previous = app.format === "native-bundle" ? ({}) : (app.flatpak || {}).plan || ({});
        pendingPlanRequest = { appId: app.id, previousPlanId: previous.planId || "" };
        if (updating) store.update(app.id);
        else store.install(app.id);
    }
    function openAppDetails(id) {
        appDetailsDialog.targetId = id || "";
        appDetailsDialog.open();
    }
    function openDevelopmentAppEditor(app) {
        developmentAppDialog.openEditor(app);
    }
    function openWidgetDetails(id) {
        widgetDetailsDialog.targetId = id || "";
        widgetDetailsDialog.open();
    }
    function openAppUninstall(id, name) {
        if ((appById[id] || {}).format === "native-bundle") {
            if (!store || store.anyBusy) return;
            pendingPlanRequest = { appId: id, previousPlanId: "" };
            store.uninstall(id);
            return;
        }
        appUninstallDialog.appId = id;
        appUninstallDialog.appName = name;
        appUninstallDialog.open();
    }
    function openWidgetUninstall(id, name) {
        widgetUninstallDialog.widgetId = id;
        widgetUninstallDialog.widgetName = name;
        widgetUninstallDialog.cleanupIds = store ? store.importedWidgetIds(id) : [];
        widgetUninstallDialog.cleanupFailed = false;
        clearWidgetData.checked = false;
        widgetUninstallDialog.open();
    }

    onSelectedCategoryChanged: {
        Qt.callLater(page.refreshVisibleList);
        if (selectedCategory === 1) {
            Qt.callLater(page.inspectSpatialService);
            Qt.callLater(page.refreshAiServices);
        }
    }
    onVisibleChanged: {
        if (visible) {
            Qt.callLater(page.refreshVisibleList);
            if (selectedCategory === 1) {
                Qt.callLater(page.inspectSpatialService);
                Qt.callLater(page.refreshAiServices);
            }
        }
        if (!visible) {
            pendingPlanRequest = null;
            planDialog.close();
        }
    }

    signal revealRequested(var card)
    property bool revealPending: true
    function requestReveal() {
        if (requestedApp === "plugins") {
            selectedCategory = 2;
            revealPending = false;
            return;
        }
        if (requestedApp) selectedCategory = 0;
        revealPending = true;
        Qt.callLater(page.revealApp);
    }
    function revealApp() {
        if (!requestedApp || !revealPending) return;
        for (let index = 0; index < appEntries.count; ++index) {
            const card = appEntries.itemAt(index);
            if (card && card.app.id === requestedApp) {
                revealPending = false;
                revealRequested(card);
                return;
            }
        }
    }
    onRequestedAppChanged: requestReveal()

    property bool snapshotReceived: false
    readonly property bool compatible: !!bridge && typeof bridge.initializeSpatialService === "function"
    readonly property bool checking: !snapshotReceived || !!resources.checking
    readonly property bool available: compatible && resources.available !== false

    readonly property var aiEngineInfo: aiServices && aiServices.engine ? aiServices.engine : ({})
    readonly property var aiServicesList: aiServices && aiServices.services ? aiServices.services : []
    readonly property var spatialServiceManifest: {
        for (let i = 0; i < aiServicesList.length; ++i) {
            if (aiServicesList[i] && aiServicesList[i].id === "spatial-wallpaper")
                return aiServicesList[i];
        }
        return null;
    }
    readonly property var extraAiServices: aiServicesList.filter(s => s && s.id !== "spatial-wallpaper")
    readonly property bool aiEngineInstalled: !!aiEngineInfo.installed
    readonly property bool aiEngineBusy: !!aiServices && !!aiServices.busy && aiServices.activeTarget === "engine"
    readonly property int aiUpdateCount: {
        let count = 0;
        if (aiEngineInfo.updateAvailable || aiEngineInfo.qtRebuildNeeded) count += 1;
        for (let i = 0; i < aiServicesList.length; ++i) {
            if (aiServicesList[i] && aiServicesList[i].updateAvailable) count += 1;
        }
        return count;
    }

    columns: 2
    columnSpacing: 24
    rowSpacing: 8
    readonly property real entryWidth: Math.max(0, (width - columnSpacing) / columns)

    Basic.TabBar {
        id: categoryTabs
        objectName: "extensionsCategoryTabs"
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 12
        implicitHeight: 38
        spacing: 16
        currentIndex: 0
        background: Rectangle {
            color: "transparent"
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 1
                color: Qt.rgba(page.secondaryColor.r, page.secondaryColor.g, page.secondaryColor.b, 0.15)
            }
        }
        CategoryTab { text: I18n.tr("Apps") }
        CategoryTab { text: I18n.tr("Services") }
        CategoryTab { text: I18n.tr("Plugins") }
    }

    component CategoryTab: Basic.TabButton {
        id: categoryTab
        width: Math.max(72, implicitWidth + 16)
        height: 38
        hoverEnabled: categoryTab.enabled
        Accessible.name: text
        contentItem: Text {
            textFormat: Text.PlainText
            text: categoryTab.text
            color: categoryTab.checked ? page.accentColor : page.colors.secondaryText
            font.pixelSize: Foundation.AppTheme.px(12)
            font.weight: categoryTab.checked ? Font.DemiBold : Font.Normal
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            color: categoryTab.hovered && !categoryTab.checked
                ? Qt.rgba(page.secondaryColor.r, page.secondaryColor.g, page.secondaryColor.b, 0.06)
                : "transparent"
            radius: 6
            border.width: categoryTab.visualFocus ? 1 : 0
            border.color: page.accentColor
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 2
                radius: 1
                color: page.accentColor
                visible: categoryTab.checked
            }
        }
    }

    function catalogMessage(message) { return Messages.catalogMessage(I18n, message); }
    function developmentError(error) { return Messages.developmentError(I18n, error); }
    function localText(values, fallback) { return Messages.localText(I18n, values, fallback); }
    function formatBytes(value) { return Messages.formatBytes(I18n, value); }
    function planDownloadBytes(plan) { return Messages.planDownloadBytes(plan); }
    function widgetStatusText(widget) { return Messages.widgetStatusText(I18n, widget, false); }
    function appStatusText(app) { return Messages.appStatusText(I18n, app, false); }
    function appStage(stage) { return Messages.appStage(I18n, stage); }
    function appEnvironmentError(app) { return Messages.appEnvironmentError(I18n, app); }
    function appFailureText(app) { return Messages.appFailureText(I18n, app); }
    function appError(code) { return Messages.appError(I18n, code); }

    Rectangle {
        objectName: "developmentModeBanner"
        visible: page.selectedCategory === 0 && page.developmentEnabled
        Layout.columnSpan: 2
        Layout.fillWidth: true
        implicitHeight: modeLabel.implicitHeight + 16
        radius: 10
        color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.10)
        border.width: 1
        border.color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.25)
        Text {
            id: modeLabel
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
            text: I18n.tr("Developer mode")
            textFormat: Text.PlainText
            color: page.accentColor
            font.pixelSize: Foundation.AppTheme.px(12)
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
        }
    }

    Rectangle {
        objectName: "developmentAppsSection"
        visible: page.selectedCategory === 0 && page.developmentEnabled
        Layout.columnSpan: 2
        Layout.fillWidth: true
        implicitHeight: developmentList.implicitHeight + 24
        radius: 12
        color: Qt.rgba(page.secondaryColor.r, page.secondaryColor.g, page.secondaryColor.b, 0.07)

        ColumnLayout {
            id: developmentList
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: I18n.tr("Developer mode apps")
                    textFormat: Text.PlainText
                    color: page.colors.primaryText
                    font.pixelSize: Foundation.AppTheme.px(13)
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Official documentation")
                    colors: page.colors
                    onClicked: Qt.openUrlExternally("https://github.com/NextKde/appCatalog/blob/main/"
                        + (I18n.language === "zh-CN" ? "README.zh-CN.md" : I18n.language === "pt-BR" ? "README.pt-BR.md" : "README.md"))
                }
                Controls.SettingsTextButton {
                    objectName: "addDevelopmentApp"
                    label: I18n.tr("Add")
                    colors: page.colors
                    emphasized: true
                    enabled: !!page.store && !page.store.hasActiveMutation
                    onClicked: page.openDevelopmentAppEditor(null)
                }
            }
            Text {
                objectName: "developmentAppsEmpty"
                visible: page.developmentApps.length === 0
                Layout.fillWidth: true
                text: I18n.tr("No developer apps added.")
                textFormat: Text.PlainText
                color: page.secondaryColor
                font.pixelSize: Foundation.AppTheme.px(12)
            }
            Repeater {
                model: page.developmentApps.map(app => app.id)
                delegate: RowLayout {
                    id: developmentRow
                    required property string modelData
                    Layout.fillWidth: true
                    AppCard {
                        modelData: developmentRow.modelData
                        Layout.fillWidth: true
                    }
                    Controls.SettingsTextButton {
                        label: I18n.tr("Edit")
                        colors: page.colors
                        enabled: !page.store.hasActiveMutation
                        onClicked: page.openDevelopmentAppEditor(page.appById[developmentRow.modelData])
                    }
                }
            }
        }
    }

    DevelopmentAppDialog {
        id: developmentAppDialog
        page: page
    }

    RowLayout {
        visible: page.selectedCategory === 0
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        spacing: 8
        Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: page.appUpdateCount === 1 ? I18n.tr("1 app has an update")
                : page.appUpdateCount ? I18n.tr("%1 apps have updates").arg(page.appUpdateCount) : I18n.tr("Applications")
            color: page.colors.primaryText
            font.pixelSize: Foundation.AppTheme.px(13)
            font.weight: Font.DemiBold
        }
        Text {
            textFormat: Text.PlainText
            visible: page.appsUpToDateFlash
            text: I18n.tr("Up to date")
            color: page.colors.secondaryText
            font.pixelSize: Foundation.AppTheme.px(11)
        }
        Controls.SettingsTextButton {
            objectName: "appsCheckAllUpdates"
            loading: !!(page.store && page.store.catalogFetching) && !page.checkingWidgetUpdates
            label: loading
                ? I18n.tr("Checking for updates…")
                : I18n.tr("Check all updates")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            enabled: !!page.store && !page.catalogBusy && !page.store.anyBusy && !page.store.hasActiveMutation
            onClicked: page.startManualUpdate()
        }
        Controls.SettingsTextButton {
            label: sourceDialog.title
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            onClicked: sourceDialog.open()
        }
    }

    // Plugins category toolbar.
    RowLayout {
        visible: page.selectedCategory === 2
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        spacing: 8
        Text {
            objectName: "widgetCatalogSummary"
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: page.widgetUpdateCount === 1 ? I18n.tr("1 plugin has an update")
                : page.widgetUpdateCount ? I18n.tr("%1 plugins have updates").arg(page.widgetUpdateCount) : I18n.tr("Plugins")
            color: page.colors.primaryText
            font.pixelSize: Foundation.AppTheme.px(13)
            font.weight: Font.DemiBold
        }
        Controls.SettingsTextButton {
            objectName: "widgetCatalogRefresh"
            loading: page.checkingWidgetUpdates && !!(page.store && page.store.catalogFetching)
            label: loading ? I18n.tr("Checking for updates…") : I18n.tr("Check for updates")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            enabled: !!page.store && !page.catalogBusy && !page.store.anyBusy && !page.store.hasActiveMutation
            onClicked: page.startManualUpdate()
        }
        Controls.SettingsTextButton {
            objectName: "importWidget"
            label: I18n.tr("Import plugin…")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            enabled: !!page.store && !page.catalogBusy && !page.store.anyBusy && !page.store.hasActiveMutation
            onClicked: widgetArchiveDialog.open()
        }
        Controls.SettingsTextButton {
            label: sourceDialog.title
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            onClicked: sourceDialog.open()
        }
    }

    StoreErrorBanner {
        objectName: "flatpakMissingBanner"
        visible: page.selectedCategory === 0 && !!(page.store && page.store.flatpakMissing)
            && (!page.allApps.length || page.allApps.some(app => app.format !== "native-bundle"))
        message: page.appError("FLATPAK_NOT_INSTALLED")
        messageObjectName: "flatpakMissingText"
    }

    StoreErrorBanner {
        objectName: "catalogErrorBanner"
        visible: (page.selectedCategory === 0 || page.selectedCategory === 2) && message.length > 0
        message: page.catalogMessage(page.store
            ? (page.selectedCategory === 2 ? page.store.widgetCatalogError : page.store.catalogError)
            : "")
        messageObjectName: "catalogErrorText"
    }

    component StoreErrorBanner: Rectangle {
        id: banner
        required property string message
        required property string messageObjectName
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        implicitHeight: messageText.implicitHeight + 20
        radius: 10
        color: Qt.rgba(page.errorColor.r, page.errorColor.g, page.errorColor.b, 0.12)
        border.width: 1
        border.color: Qt.rgba(page.errorColor.r, page.errorColor.g, page.errorColor.b, 0.35)
        Text {
            id: messageText
            objectName: banner.messageObjectName
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 12; rightMargin: 12 }
            textFormat: Text.PlainText
            text: banner.message
            color: page.errorColor
            font.pixelSize: Foundation.AppTheme.px(12)
            font.weight: Font.Medium
            wrapMode: Text.Wrap
        }
    }

    SourceManagerDialog {
        id: sourceDialog
        colors: page.colors
        page: page

    }

    function refresh() {
        if (compatible)
            bridge.wallpaperSnapshot();
    }

    function inspectSpatialService() {
        if (!visible || selectedCategory !== 1 || !compatible) return;
        bridge.inspectSpatialService();
        refresh();
    }

    function refreshAiServices() {
        if (!visible || selectedCategory !== 1 || !aiServices) return;
        aiServices.refresh();
    }

    function openAiUninstall(targetType, targetId, targetName) {
        aiUninstallDialog.targetType = targetType;
        aiUninstallDialog.targetId = targetId || "";
        aiUninstallDialog.targetName = targetName || "";
        aiPurgeModelsCheckbox.checked = false;
        aiUninstallDialog.open();
    }

    function aiAgentErrorText(code, raw) {
        return Messages.aiAgentError(I18n, code, raw);
    }

    function refreshVisibleList() {
        if (!visible || !store) return;
        if (selectedCategory === 0) store.refreshApps();
        else if (selectedCategory === 2) store.refreshWidgets();
    }

    Component.onCompleted: {
        if (requestedApp) requestReveal();
        if (openSourcesOnCompleted) Qt.callLater(function() {
            sourceDialog.open();
            page.sourcesOpened();
        });
        syncAppIds();
        syncWidgetIds();
        Qt.callLater(page.refreshVisibleList);
        if (selectedCategory === 1) {
            Qt.callLater(page.inspectSpatialService);
            Qt.callLater(page.refreshAiServices);
        }
    }

    Connections {
        target: page.aiServices
        ignoreUnknownSignals: true
        function onOperationFinished(action, target, ok) {
            if (ok && page.compatible) {
                page.bridge.inspectSpatialService();
                if (target === "spatial-wallpaper" && (action === "install-service" || action === "update-service"))
                    page.bridge.initializeSpatialService();
                page.refresh();
            }
            if (ok && (action === "install-engine" || action === "rebuild-engine")
                    && page.aiServices && page.aiServices.shellRestartRecommended) {
                aiShellRestartDialog.open();
            }
        }
    }

    Connections {
        target: page.bridge
        ignoreUnknownSignals: true
        function onWallpaperSnapshotChanged(state) {
            const error = state.spatialResources ? state.spatialResources.error || "" : "";
            if (error && error !== page.resources.error)
                console.warn("Spatial wallpaper:", error);
            page.resources = state.spatialResources || ({});
            page.snapshotReceived = !!state.spatialResources;
        }
    }

    // Poll spatial service progress only while Services tab is active and work/checking is ongoing.
    Timer {
        interval: 1000
        running: page.visible && page.compatible && page.selectedCategory === 1
            && (!!page.resources.busy || page.checking)
        repeat: true
        onTriggered: page.refresh()
    }

    // Services category toolbar (visible when AiServicesController is attached).
    RowLayout {
        visible: page.selectedCategory === 1 && !!page.aiServices
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        spacing: 8
        Text {
            objectName: "aiServicesSummary"
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: page.aiUpdateCount
                ? I18n.tr("%1 AI updates available").arg(page.aiUpdateCount)
                : I18n.tr("On-device AI services")
            color: page.colors.primaryText
            font.pixelSize: Foundation.AppTheme.px(13)
            font.weight: Font.DemiBold
        }
        Controls.SettingsTextButton {
            objectName: "aiEngineViewLog"
            visible: !!(page.aiServices && page.aiServices.logPath)
            label: I18n.tr("View log")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            onClicked: page.aiServices.openLog()
        }
        Controls.SettingsTextButton {
            objectName: "aiServicesCheckUpdates"
            loading: !!(page.aiServices && page.aiServices.checking)
            label: loading ? I18n.tr("Checking for updates…") : I18n.tr("Check for updates")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            enabled: !!(page.aiServices && !page.aiServices.busy)
            onClicked: page.aiServices.checkUpdates()
        }
    }

    StoreErrorBanner {
        id: aiMissingDepsBanner
        readonly property var missingDeps: page.aiServices && page.aiServices.missingDeps && page.aiServices.missingDeps.length
            ? page.aiServices.missingDeps
            : (page.aiEngineInfo.missingRequiredDeps || [])
        visible: page.selectedCategory === 1 && !!page.aiServices && missingDeps.length > 0
        message: I18n.tr("Missing build dependencies: %1. Install them with your system package manager and retry.")
            .arg(missingDeps.join(", "))
        messageObjectName: "aiEngineMissingDeps"
    }

    StoreErrorBanner {
        id: aiGlobalErrorBanner
        readonly property bool showEngineError: !!(page.aiServices && page.aiServices.error && page.aiServices.errorCode !== "MISSING_DEPS"
            && (page.aiServices.activeTarget === "engine" || page.aiServices.action === "check-updates"
                || page.aiServices.action === "install-engine" || page.aiServices.action === "rebuild-engine"
                || page.aiServices.action === "uninstall-engine"))
        visible: page.selectedCategory === 1 && showEngineError
        message: page.aiServices ? page.aiAgentErrorText(page.aiServices.errorCode, page.aiServices.error) : ""
        messageObjectName: "aiEngineError"
    }

    Rectangle {
        objectName: "aiShellRestartBanner"
        visible: page.selectedCategory === 1 && !!page.aiServices && !!page.aiServices.shellRestartRecommended
        Layout.columnSpan: 2
        Layout.fillWidth: true
        implicitHeight: aiRestartBannerRow.implicitHeight + 16
        radius: 10
        color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.10)
        border.width: 1
        border.color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.25)
        RowLayout {
            id: aiRestartBannerRow
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
            spacing: 12
            Text {
                Layout.fillWidth: true
                text: I18n.tr("3D wallpaper plugin installed. Restart the desktop shell to take effect.")
                textFormat: Text.PlainText
                color: page.colors.primaryText
                font.pixelSize: Foundation.AppTheme.px(12)
                wrapMode: Text.Wrap
            }
            Controls.SettingsTextButton {
                objectName: "aiRestartShellButton"
                label: I18n.tr("Restart now")
                colors: page.colors
                implicitHeight: 28
                cornerRadius: 14
                emphasized: true
                onClicked: if (page.aiServices) page.aiServices.restartShell()
            }
        }
    }

    ColumnLayout {
        id: aiEngineCard
        objectName: "aiEngineCard"
        readonly property var missingDeps: aiMissingDepsBanner.missingDeps
        readonly property bool isChecking: !!(page.aiServices && page.aiServices.checking && !page.aiEngineInfo.qtVersion && !page.aiEngineInstalled)
        readonly property bool isBusy: page.aiEngineBusy
        visible: page.selectedCategory === 1 && !!page.aiServices
        Layout.fillWidth: true
        Layout.preferredWidth: page.entryWidth
        Layout.minimumWidth: 0
        Layout.alignment: Qt.AlignTop
        spacing: 8
        Controls.ExtensionEntry {
            id: aiEngineEntry
            Layout.fillWidth: true
            category: I18n.tr("Service")
            colors: page.colors
            title: I18n.tr("On-device AI engine")
            description: {
                if (aiEngineCard.isBusy) {
                    const pct = Number(page.aiServices.progress) >= 0
                        ? " · " + Math.round(Number(page.aiServices.progress) * 100) + "%" : "";
                    return (page.aiServices.stage || I18n.tr("Preparing…")) + pct;
                }
                if (page.aiEngineInfo.qtRebuildNeeded) return I18n.tr("Qt updated · Rebuild required");
                if (page.aiServices && page.aiServices.shellRestartRecommended) return I18n.tr("Restart shell to enable 3D plugin");
                if (page.aiEngineInfo.updateAvailable) return I18n.tr("Update available");
                if (page.aiEngineInstalled)
                    return page.aiEngineInfo.hasSpatial3D ? I18n.tr("Ready · 3D enabled") : I18n.tr("Ready");
                return I18n.tr("Local inference runtime for spatial wallpaper and AI services");
            }
            iconName: "cpu"
            actionObjectName: "aiEngineAction"
            actionLoading: aiEngineCard.isBusy || aiEngineCard.isChecking
            actionText: aiEngineCard.isBusy
                ? I18n.tr("Working…")
                : aiEngineCard.isChecking
                ? I18n.tr("Checking…")
                : !page.aiEngineInstalled
                ? I18n.tr("Install")
                : page.aiEngineInfo.qtRebuildNeeded
                ? I18n.tr("Rebuild")
                : page.aiEngineInfo.updateAvailable
                ? I18n.tr("Update")
                : I18n.tr("Installed")
            actionEnabled: !!page.aiServices && !page.aiServices.busy
                && (page.aiEngineInstalled ? true : (aiEngineCard.missingDeps.length === 0 && page.aiEngineInfo.sourceRootAvailable !== false))
            onDetailsRequested: aiEngineDetailsDialog.open()
            onActivated: {
                if (!page.aiServices) return;
                if (!page.aiEngineInstalled) page.aiServices.installEngine();
                else if (page.aiEngineInfo.qtRebuildNeeded || page.aiEngineInfo.updateAvailable) page.aiServices.rebuildEngine();
                else aiEngineDetailsDialog.open();
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: aiEngineCard.isBusy
            spacing: 8
            ProgressBar {
                objectName: "aiEngineProgress"
                Layout.fillWidth: true
                indeterminate: !(Number(page.aiServices ? page.aiServices.progress : -1) >= 0)
                value: Math.max(0, Math.min(1, Number(page.aiServices ? page.aiServices.progress : 0) || 0))
                implicitHeight: 4
                background: Rectangle {
                    radius: 2
                    color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.1)
                }
                contentItem: Item {
                    Rectangle {
                        width: parent.width * (Number(page.aiServices ? page.aiServices.progress : -1) >= 0 ? parent.parent.position : 0.3)
                        height: parent.height
                        radius: 2
                        color: page.accentColor
                    }
                }
            }
            Controls.SettingsTextButton {
                objectName: "aiEngineCancel"
                label: I18n.tr("Cancel")
                colors: page.colors
                onClicked: page.aiServices.cancel()
            }
        }
    }

    ColumnLayout {
        id: spatialCard
        readonly property var svc: page.spatialServiceManifest
        readonly property bool agentBusy: !!page.aiServices && !!page.aiServices.busy && page.aiServices.activeTarget === "spatial-wallpaper"
        readonly property bool serviceBusy: agentBusy || !!page.resources.busy
        readonly property bool serviceInstalled: !!(svc && svc.installed) || !!page.resources.ready
        readonly property bool canRunWithEngine: !!page.aiServices && page.aiEngineInstalled && !(svc && svc.engineUpgradeRequired)
        readonly property double activeProgress: agentBusy ? Number(page.aiServices.progress) : Number(page.resources.progress)
        readonly property string agentErrorMsg: (page.aiServices && page.aiServices.error && page.aiServices.activeTarget === "spatial-wallpaper")
            ? page.aiAgentErrorText(page.aiServices.errorCode, page.aiServices.error) : ""
        readonly property string combinedErrorText: page.errorText.length > 0 ? page.errorText : agentErrorMsg
        visible: page.selectedCategory === 1
        Layout.fillWidth: true
        Layout.preferredWidth: page.entryWidth
        Layout.minimumWidth: 0
        Layout.alignment: Qt.AlignTop
        spacing: 8
        Controls.ExtensionEntry {
            id: spatialEntry
            Layout.fillWidth: true
            category: I18n.tr("Service")
            colors: page.colors
            title: I18n.tr("Spatial wallpaper")
            description: {
                if (spatialCard.serviceBusy) {
                    const pct = spatialCard.activeProgress >= 0 ? " · " + Math.round(spatialCard.activeProgress * 100) + "%" : "";
                    return (spatialCard.agentBusy ? (page.aiServices.stage || I18n.tr("Preparing…")) : I18n.tr("Preparing…")) + pct;
                }
                if (!page.aiServices || !page.aiEngineInstalled) return I18n.tr("Install On-device AI engine first");
                if (spatialCard.svc && spatialCard.svc.engineUpgradeRequired) return I18n.tr("Update On-device AI engine first");
                if (spatialCard.svc && spatialCard.svc.updateAvailable)
                    return I18n.tr("Update available") + " · " + I18n.tr("Add depth and motion to your wallpaper");
                if (page.resources.enabled)
                    return I18n.tr("Enabled") + " · " + I18n.tr("Add depth and motion to your wallpaper");
                return I18n.tr("Add depth and motion to your wallpaper");
            }
            iconSource: Qt.resolvedUrl("../icons/spatial-wallpaper.svg")
            actionObjectName: "spatialServiceAction"
            actionLoading: spatialCard.serviceBusy || (!!page.aiServices && page.aiServices.checking && !spatialCard.svc)
            actionText: {
                if (spatialCard.serviceBusy) return I18n.tr("Preparing…");
                if (!spatialCard.canRunWithEngine) return I18n.tr("Install");
                if (spatialCard.svc && spatialCard.svc.updateAvailable) return I18n.tr("Update");
                if (!spatialCard.serviceInstalled) return I18n.tr("Install");
                return page.resources.enabled ? I18n.tr("Disable") : I18n.tr("Enable");
            }
            actionEnabled: spatialCard.canRunWithEngine && !spatialCard.serviceBusy && !(page.aiServices && page.aiServices.busy)
            onDetailsRequested: spatialDetailsDialog.open()
            onActivated: {
                if (!page.aiServices) return;
                if (spatialCard.svc && spatialCard.svc.updateAvailable) {
                    page.aiServices.updateService("spatial-wallpaper");
                } else if (!spatialCard.serviceInstalled) {
                    page.aiServices.installService("spatial-wallpaper");
                } else if (page.resources.enabled) {
                    if (page.bridge) page.bridge.disableSpatialService();
                } else if (page.bridge) {
                    page.bridge.initializeSpatialService();
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: spatialCard.serviceBusy
            spacing: 8
            ProgressBar {
                id: downloadProgress
                objectName: "spatialServiceProgress"
                Layout.fillWidth: true
                indeterminate: !(spatialCard.activeProgress >= 0)
                value: Math.max(0, Math.min(1, spatialCard.activeProgress || 0))
                implicitHeight: 4
                background: Rectangle {
                    radius: 2
                    color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.1)
                }
                contentItem: Item {
                    Rectangle {
                        width: parent.width * (spatialCard.activeProgress >= 0 ? downloadProgress.position : 0.3)
                        height: parent.height
                        radius: 2
                        color: page.accentColor
                        SequentialAnimation on opacity {
                            running: spatialCard.serviceBusy && !(spatialCard.activeProgress >= 0)
                            loops: Animation.Infinite
                            NumberAnimation { from: 0.4; to: 1; duration: 650 }
                            NumberAnimation { from: 1; to: 0.4; duration: 650 }
                        }
                    }
                }
            }
            Controls.SettingsTextButton {
                objectName: "spatialServiceCancel"
                visible: spatialCard.agentBusy
                label: I18n.tr("Cancel")
                colors: page.colors
                onClicked: page.aiServices.cancel()
            }
        }
        Text {
            textFormat: Text.PlainText
            objectName: "spatialServiceError"
            Layout.fillWidth: true
            visible: spatialCard.combinedErrorText.length > 0
            text: spatialCard.combinedErrorText
            wrapMode: Text.Wrap
            color: page.errorColor
            font.pixelSize: Foundation.AppTheme.px(11)
        }
    }

    Repeater {
        model: page.selectedCategory === 1 && !!page.aiServices ? page.extraAiServices : []
        delegate: ColumnLayout {
            id: extraSvcCard
            required property var modelData
            readonly property bool svcBusy: !!page.aiServices && !!page.aiServices.busy && page.aiServices.activeTarget === modelData.id
            readonly property bool canRun: page.aiEngineInstalled && !modelData.engineUpgradeRequired
            visible: page.selectedCategory === 1 && !!page.aiServices
            Layout.fillWidth: true
            Layout.preferredWidth: page.entryWidth
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignTop
            spacing: 8
            Controls.ExtensionEntry {
                Layout.fillWidth: true
                category: I18n.tr("Service")
                colors: page.colors
                title: page.localText(modelData.nameLocales, I18n.tr(modelData.name || modelData.id))
                description: !page.aiEngineInstalled
                    ? I18n.tr("Install On-device AI engine first")
                    : modelData.engineUpgradeRequired
                    ? I18n.tr("Update On-device AI engine first")
                    : page.localText(modelData.descriptionLocales, I18n.tr(modelData.description || ""))
                iconName: modelData.iconName || "grid"
                actionObjectName: modelData.id + "ServiceAction"
                actionLoading: extraSvcCard.svcBusy
                actionText: extraSvcCard.svcBusy
                    ? I18n.tr("Preparing…")
                    : !extraSvcCard.canRun
                    ? I18n.tr("Install")
                    : modelData.updateAvailable
                    ? I18n.tr("Update")
                    : modelData.installed
                    ? I18n.tr("Installed")
                    : I18n.tr("Install")
                actionEnabled: extraSvcCard.canRun && !extraSvcCard.svcBusy && !(page.aiServices && page.aiServices.busy)
                    && (!modelData.installed || !!modelData.updateAvailable)
                onDetailsRequested: extraServiceDetailsDialog.openFor(modelData)
                onActivated: {
                    if (modelData.updateAvailable) page.aiServices.updateService(modelData.id);
                    else if (!modelData.installed) page.aiServices.installService(modelData.id);
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: extraSvcCard.svcBusy
                spacing: 8
                ProgressBar {
                    Layout.fillWidth: true
                    indeterminate: !(Number(page.aiServices ? page.aiServices.progress : -1) >= 0)
                    value: Math.max(0, Math.min(1, Number(page.aiServices ? page.aiServices.progress : 0) || 0))
                    implicitHeight: 4
                    background: Rectangle {
                        radius: 2
                        color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.1)
                    }
                    contentItem: Item {
                        Rectangle {
                            width: parent.width * (Number(page.aiServices ? page.aiServices.progress : -1) >= 0 ? parent.parent.position : 0.3)
                            height: parent.height
                            radius: 2
                            color: page.accentColor
                        }
                    }
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Cancel")
                    colors: page.colors
                    onClicked: page.aiServices.cancel()
                }
            }
        }
    }

    Connections {
        target: page.store
        ignoreUnknownSignals: true
        function onChanged() {
            if (!page.catalogBusy) page.manualUpdateRequested = false;
            if (page.store && page.manualAppCheck && !page.catalogBusy) {
                page.manualAppCheck = false;
                if (!page.store.catalogError && !page.store.flatpakMissing && !page.appUpdateCount
                        && !(page.store.updateStatus && page.store.updateStatus.incomplete)) {
                    page.appsUpToDateFlash = true;
                    appsUpToDateTimer.restart();
                }
            }
            if (!page.store || planDialog.visible || !page.pendingPlanRequest || !page.visible) return;
            const apps = page.allApps;
            for (let i = 0; i < apps.length; ++i) {
                const app = apps[i];
                if (app.id !== page.pendingPlanRequest.appId) continue;
                if (app.busy || (app.flatpak && app.flatpak.busy)) return;
                if (app.code || (app.flatpak && app.flatpak.error)) {
                    page.pendingPlanRequest = null;
                    if (app.code !== "CANCELLED" && !appDetailsDialog.visible)
                        page.openAppDetails(app.id);
                    return;
                }
                const adapter = app.format === "native-bundle" ? app.nativeBundle : app.flatpak;
                const plan = (adapter || {}).plan || ({});
                const id = plan.planId || "";
                if (!id || id === page.pendingPlanRequest.previousPlanId) return;
                page.pendingPlanRequest = null;
                page.planAppId = app.id;
                page.planId = id;
                page.planData = plan;
                planDialog.open();
                return;
            }
        }
    }

    RowLayout {
        visible: page.selectedCategory === 0 && page.appIds.length === 0
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.topMargin: 8
        spacing: 8
        Text {
            objectName: "appCatalogEmpty"
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: I18n.tr("No applications are available in the configured sources yet.")
            color: page.colors.secondaryText
            font.pixelSize: Foundation.AppTheme.px(12)
            wrapMode: Text.Wrap
        }
    }

    // Cards reflect the selected adapter. Other installations stay separate.
    Repeater {
        id: appEntries
        onItemAdded: Qt.callLater(page.revealApp)
        model: page.appIds
        delegate: AppCard { visible: page.selectedCategory === 0 }
    }

    component AppCard: Controls.ExtensionEntry {
        id: appCard
        required property var modelData
        readonly property var app: (page.appById && page.appById[modelData]) || ({ id: modelData, name: "" })
        readonly property bool cardLocked: page.catalogBusy || (!!(page.store && page.store.anyBusy) && !app.busy)
        readonly property bool blocked: !!(page.store && page.store.anyBusy) || page.catalogBusy
        readonly property bool checkingStatus: !app.statusKnown && !page.appEnvironmentError(app)
        enabled: !cardLocked
        opacity: cardLocked ? 0.65 : 1.0
        Behavior on opacity { NumberAnimation { duration: 150 } }
        readonly property bool canUpdate: !!app.installed && !!app.managed
            && (app.testPackage ? app.canCheckUpdates : app.updateAvailable)
        readonly property var detailsDialog: appDetailsDialog
        objectName: app.id + "Entry"
        Layout.fillWidth: true
        Layout.preferredWidth: page.entryWidth
        Layout.minimumWidth: 0
        Layout.alignment: Qt.AlignTop
        colors: page.colors
        title: page.localText(app.nameLocales, I18n.tr(app.name))
        category: app.format === "native-bundle" ? I18n.tr("Native app") : I18n.tr("App")
        description: (app.busy && app.stage !== "status"
                ? page.appStage(app.stage) + " · "
                : app.updateAvailable ? I18n.tr("Update available") + " · " : "")
            + (app.testPackage ? I18n.tr("Version %1").arg(app.catalogVersion)
                : page.localText(app.descriptionLocales, I18n.tr(app.description || "")))
        iconName: app.iconName || "grid"
        iconSource: app.iconSource || ""
        iconInset: 0
        actionObjectName: app.id + "Action"
        actionLoading: (!!app.busy && app.stage !== "status") || checkingStatus
        actionText: (app.busy && app.stage === "check-update") || checkingStatus
            ? I18n.tr("Checking…")
            : app.busy && app.stage !== "status"
            ? I18n.tr("Working…")
            : canUpdate ? (app.testPackage ? I18n.tr("Try upgrade") : I18n.tr("Update"))
            : app.installed ? I18n.tr("Open") : app.testPackage ? I18n.tr("Try install") : I18n.tr("Install")
        actionEnabled: !blocked && !!app.statusKnown && (app.installed ? (canUpdate || app.canOpen !== false) : app.available !== false && app.catalogApproved !== false)
        actionAvailable: !blocked && !!page.store && !page.store.hasActiveMutation
            && !!app.statusKnown && (app.installed ? (canUpdate || app.canOpen !== false) : app.available !== false && app.catalogApproved !== false)
        onActivated: {
            if (canUpdate) page.requestPlan(app, true);
            else if (app.installed) page.store.open(app.id);
            else page.requestPlan(app, false);
        }
        onDetailsRequested: page.openAppDetails(appCard.app.id)
    }

    RowLayout {
        visible: page.selectedCategory === 2 && page.widgetIds.length === 0
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.topMargin: 8
        spacing: 8
        Text {
            objectName: "widgetCatalogEmpty"
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: I18n.tr("No plugins are available in the configured sources yet.")
            color: page.colors.secondaryText
            font.pixelSize: Foundation.AppTheme.px(12)
            wrapMode: Text.Wrap
        }
    }

    Repeater {
        id: widgetEntries
        model: page.selectedCategory === 2 ? page.widgetIds : []
        delegate: Controls.ExtensionEntry {
            id: widgetCard
            visible: page.selectedCategory === 2
            required property var modelData
            readonly property var widget: (page.widgetById && page.widgetById[modelData]) || ({ id: modelData, name: "" })
            readonly property bool cardLocked: page.catalogBusy || (!!(page.store && page.store.anyBusy) && !widget.busy)
            readonly property bool blocked: !!(page.store && page.store.anyBusy) || page.catalogBusy
            enabled: !cardLocked
            opacity: cardLocked ? 0.65 : 1.0
            Behavior on opacity { NumberAnimation { duration: 150 } }
            readonly property bool canUpdate: !!widget.installed && !!widget.managed && !!widget.updateAvailable
            readonly property bool canInstall: !widget.installed && widget.available !== false && widget.catalogApproved !== false
            readonly property var detailsDialog: widgetDetailsDialog
            objectName: widget.id + "WidgetEntry"
            Layout.fillWidth: true
            Layout.preferredWidth: page.entryWidth
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignTop
            colors: page.colors
            title: page.localText(widget.nameLocales, I18n.tr(widget.name || widget.id))
            category: I18n.tr("Plugin")
            description: (widget.busy
                    ? page.appStage(widget.stage) + " · "
                    : widget.updateAvailable ? I18n.tr("Update available") + " · " : "")
                + page.localText(widget.descriptionLocales, I18n.tr(widget.description || ""))
            iconName: widget.iconName || "grid"
            iconSource: widget.iconSource || ""
            iconInset: 0
            actionObjectName: widget.id + "WidgetAction"
            actionLoading: !!widget.busy
            actionText: widget.busy ? I18n.tr("Working…") : canUpdate ? I18n.tr("Update") : widget.installed ? I18n.tr("Installed") : I18n.tr("Install")
            actionEnabled: !blocked && (canUpdate || canInstall)
            actionAvailable: !blocked && !!page.store && !page.store.hasActiveMutation && (canUpdate || canInstall)
            onActivated: {
                if (canUpdate) page.store.updateWidget(widget.id);
                else if (canInstall) page.store.installWidget(widget.id);
            }
            onDetailsRequested: page.openWidgetDetails(widgetCard.widget.id)
        }
    }

    ExtensionDetailsDialog {
        id: appDetailsDialog
        mode: "app"
        colors: page.colors
        page: page
    }

    ExtensionDetailsDialog {
        id: widgetDetailsDialog
        mode: "widget"
        colors: page.colors
        page: page
    }

    Platform.FileDialog {
        id: widgetArchiveDialog
        title: I18n.tr("Choose a plugin archive")
        fileMode: Platform.FileDialog.OpenFile
        nameFilters: [I18n.tr("Plugin archives (*.tgz *.tar.gz)")]
        onAccepted: widgetImportDialog.inspect(selectedFile)
    }

    SettingsDialogBase {
        id: widgetImportDialog
        objectName: "widgetImportDialog"
        property var info: ({})
        property string errorCode: ""
        property string errorDetail: ""
        property bool working: false
        width: Math.min(420, parent ? parent.width - 32 : 420)
        height: Math.min(implicitHeight, parent ? parent.height - 32 : implicitHeight)
        colors: page.colors
        title: info.exists ? I18n.tr("Replace existing plugin?") : I18n.tr("Import plugin")
        closePolicy: working ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside

        function inspect(file) {
            info = ({});
            errorCode = "";
            errorDetail = "";
            contentItem.contentY = 0;
            working = true;
            open();
            if (!page.store.prepareWidgetImport(file)) {
                working = false;
                errorCode = "BUSY";
            }
        }

        onClosed: if (page.store) page.store.discardWidgetImport()
        contentItem: Flickable {
            implicitHeight: importContent.implicitHeight
            contentWidth: width
            contentHeight: importContent.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: importContent
                width: parent.width
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    text: widgetImportDialog.info.appId
                        ? widgetImportDialog.info.name + "\n" + widgetImportDialog.info.appId + " · " + widgetImportDialog.info.version
                        : widgetImportDialog.working ? I18n.tr("Checking plugin archive…") : ""
                    color: page.colors.primaryText
                    wrapMode: Text.Wrap
                }
                Text {
                    Layout.fillWidth: true
                    visible: widgetImportDialog.info.exists === true
                    textFormat: Text.PlainText
                    text: I18n.tr("A plugin with this ID already exists. Replacing it keeps your desktop layout and plugin settings.")
                    color: page.colors.secondaryText
                    wrapMode: Text.Wrap
                }
                Text {
                    objectName: "widgetImportError"
                    Layout.fillWidth: true
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    text: widgetImportDialog.errorCode ? page.appError(widgetImportDialog.errorCode) : ""
                    color: page.errorColor
                    wrapMode: Text.Wrap
                }
                Text {
                    objectName: "widgetImportDetail"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    text: widgetImportDialog.errorDetail
                    color: page.colors.secondaryText
                    font.pixelSize: Foundation.AppTheme.px(11)
                    wrapMode: Text.Wrap
                }
            }
        }
        footer: Item {
            implicitHeight: 56
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                Controls.SettingsTextButton {
                    label: I18n.tr("Cancel")
                    colors: page.colors
                    enabled: !widgetImportDialog.working
                    onClicked: widgetImportDialog.reject()
                }
                Controls.SettingsTextButton {
                    objectName: "confirmWidgetImport"
                    label: widgetImportDialog.info.exists ? I18n.tr("Replace") : I18n.tr("Import")
                    colors: page.colors
                    emphasized: true
                    loading: widgetImportDialog.working
                    enabled: !widgetImportDialog.working && !!widgetImportDialog.info.appId && !widgetImportDialog.errorCode
                    onClicked: {
                        widgetImportDialog.working = true;
                        if (!page.store.confirmWidgetImport(!!widgetImportDialog.info.exists)) {
                            widgetImportDialog.working = false;
                            widgetImportDialog.errorCode = "BUSY";
                        }
                    }
                }
            }
        }
        Connections {
            target: page.store
            ignoreUnknownSignals: true
            function onWidgetImportPrepared(info) {
                if (!widgetImportDialog.visible) {
                    page.store.discardWidgetImport();
                    return;
                }
                widgetImportDialog.working = false;
                widgetImportDialog.info = info;
                widgetImportDialog.errorCode = info.code || "";
                widgetImportDialog.errorDetail = info.detail || "";
            }
            function onWidgetImportFinished(code, detail) {
                widgetImportDialog.working = false;
                widgetImportDialog.errorCode = code;
                widgetImportDialog.errorDetail = detail;
                if (!code) widgetImportDialog.accept();
            }
        }
    }

    FlatpakPlanDialog {
        id: planDialog
        colors: page.colors
        page: page
    }

    SettingsDialogBase {
        id: appUninstallDialog
        objectName: "appUninstallDialog"
        property string appId: ""
        property string appName: ""
        colors: page.colors
        width: Math.min(380, parent ? parent.width - 32 : 380)
        title: I18n.tr("Uninstall %1?").arg(appName)
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    label: I18n.tr("Cancel")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    onClicked: appUninstallDialog.reject()
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: appUninstallDialog.accept()
                }
            }
        }
        onAccepted: if (page.store) page.store.uninstall(appId)
        contentItem: Text {
            textFormat: Text.PlainText
            text: I18n.tr("Only the Flatpak version will be uninstalled. Your personal data, preferences and any native version will be kept.")
            color: page.colors.primaryText
            font.pixelSize: Foundation.AppTheme.px(12)
            wrapMode: Text.Wrap
        }
    }

    SettingsDialogBase {
        id: widgetUninstallDialog
        objectName: "widgetUninstallDialog"
        property string widgetId: ""
        property string widgetName: ""
        property var cleanupIds: []
        property bool cleaning: false
        property bool cleanupFailed: false
        colors: page.colors
        width: Math.min(380, parent ? parent.width - 32 : 380)
        title: I18n.tr("Uninstall %1?").arg(widgetName)
        closePolicy: cleaning ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    label: I18n.tr("Cancel")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    enabled: !widgetUninstallDialog.cleaning
                    onClicked: widgetUninstallDialog.reject()
                }
                Controls.SettingsTextButton {
                    objectName: "confirmWidgetUninstall"
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    enabled: !widgetUninstallDialog.cleaning
                    loading: widgetUninstallDialog.cleaning
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: {
                        if (!clearWidgetData.checked) {
                            widgetUninstallDialog.accept();
                            return;
                        }
                        widgetUninstallDialog.cleanupFailed = false;
                        widgetUninstallDialog.cleaning = true;
                        page.bridge.clearImportedWidgetData(widgetUninstallDialog.cleanupIds);
                    }
                }
            }
        }
        onAccepted: if (page.store) page.store.uninstallWidget(widgetId)
        Connections {
            target: page.bridge
            ignoreUnknownSignals: true
            function onImportedWidgetDataCleared(success) {
                if (!widgetUninstallDialog.cleaning) return;
                widgetUninstallDialog.cleaning = false;
                if (success) widgetUninstallDialog.accept();
                else widgetUninstallDialog.cleanupFailed = true;
            }
        }
        contentItem: ColumnLayout {
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: clearWidgetData.checked
                    ? I18n.tr("The plugin, its desktop placements, and its settings will be removed.")
                    : I18n.tr("The plugin will be removed from your user widget directory. Your desktop layout records remain safe.")
                color: page.colors.primaryText
                font.pixelSize: Foundation.AppTheme.px(12)
                wrapMode: Text.Wrap
            }
            Basic.CheckBox {
                id: clearWidgetData
                objectName: "clearImportedWidgetData"
                visible: widgetUninstallDialog.cleanupIds.length > 0 && !!page.bridge
                    && typeof page.bridge.clearImportedWidgetData === "function"
                enabled: !widgetUninstallDialog.cleaning
                text: I18n.tr("Also remove desktop placements and settings")
            }
            Text {
                Layout.fillWidth: true
                visible: widgetUninstallDialog.cleanupFailed
                text: I18n.tr("Could not clear plugin data. Make sure the Shell is running and try again.")
                textFormat: Text.PlainText
                color: page.errorColor
                wrapMode: Text.Wrap
            }
        }
    }

    SettingsDialogBase {
        id: aiUninstallDialog
        objectName: "aiUninstallDialog"
        property string targetType: ""
        property string targetId: ""
        property string targetName: ""
        colors: page.colors
        width: Math.min(400, parent ? parent.width - 32 : 400)
        title: I18n.tr("Uninstall %1?").arg(targetName)
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    label: I18n.tr("Cancel")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    onClicked: aiUninstallDialog.reject()
                }
                Controls.SettingsTextButton {
                    objectName: "confirmAiUninstall"
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: aiUninstallDialog.accept()
                }
            }
        }
        onAccepted: {
            if (!page.aiServices) return;
            const purge = aiPurgeModelsCheckbox.checked;
            if (targetType === "engine") {
                if (page.bridge) page.bridge.disableSpatialService();
                page.aiServices.uninstallEngine(purge);
            } else if (targetType === "service") {
                if (targetId === "spatial-wallpaper" && page.bridge)
                    page.bridge.disableSpatialService();
                page.aiServices.uninstallService(targetId, purge);
            }
        }
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: (aiUninstallDialog.targetType === "engine"
                    ? I18n.tr("The AI engine, compiled 3D plugin and generated wallpaper cache will be removed.")
                    : I18n.tr("The service and its generated cache will be removed."))
                    + "\n"
                    + (aiPurgeModelsCheckbox.checked
                        ? I18n.tr("Downloaded model files will also be deleted and must be downloaded again if reinstalled.")
                        : I18n.tr("Downloaded model files will be kept on disk for faster reinstallation."))
                color: page.colors.primaryText
                font.pixelSize: Foundation.AppTheme.px(12)
                wrapMode: Text.Wrap
            }
            Basic.CheckBox {
                id: aiPurgeModelsCheckbox
                objectName: "aiPurgeModelsCheckbox"
                text: I18n.tr("Also delete downloaded AI models")
            }
        }
    }

    SettingsDialogBase {
        id: aiEngineDetailsDialog
        objectName: "aiEngineDetailsDialog"
        colors: page.colors
        width: Math.min(440, parent ? parent.width - 32 : 440)
        title: I18n.tr("On-device AI engine")
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    objectName: "aiEngineRebuild"
                    visible: page.aiEngineInstalled
                    label: I18n.tr("Rebuild")
                    colors: page.colors
                    enabled: !!(page.aiServices && !page.aiServices.busy)
                    onClicked: {
                        aiEngineDetailsDialog.close();
                        page.aiServices.rebuildEngine();
                    }
                }
                Controls.SettingsTextButton {
                    objectName: "aiEngineUninstall"
                    visible: page.aiEngineInstalled
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    enabled: !!(page.aiServices && !page.aiServices.busy)
                    onClicked: {
                        aiEngineDetailsDialog.close();
                        page.openAiUninstall("engine", "engine", I18n.tr("On-device AI engine"));
                    }
                }
                Controls.SettingsTextButton {
                    objectName: "aiEngineRestartShell"
                    visible: !!page.aiServices && !!page.aiServices.shellRestartRecommended
                    label: I18n.tr("Restart shell")
                    colors: page.colors
                    onClicked: {
                        if (page.aiServices) page.aiServices.restartShell();
                        aiEngineDetailsDialog.close();
                    }
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Close")
                    colors: page.colors
                    emphasized: true
                    onClicked: aiEngineDetailsDialog.close()
                }
            }
        }
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                objectName: "aiEngineStatus"
                textFormat: Text.PlainText
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: Foundation.AppTheme.px(12)
                color: page.colors.primaryText
                text: {
                    if (page.aiEngineInfo.qtRebuildNeeded)
                        return I18n.tr("System Qt updated (%1 → %2). Rebuild the AI engine to keep 3D effects compatible.")
                            .arg(page.aiEngineInfo.installedQtVersion || "?").arg(page.aiEngineInfo.qtVersion || "?");
                    if (page.aiServices && page.aiServices.shellRestartRecommended)
                        return I18n.tr("Restart the shell to activate the newly installed 3D wallpaper plugin.");
                    if (page.aiEngineInfo.updateAvailable)
                        return I18n.tr("Source update available for the AI engine.");
                    if (page.aiEngineInstalled) {
                        if (page.aiEngineInfo.hasSpatial3D)
                            return I18n.tr("Ready (Qt %1, 3D plugin enabled)").arg(page.aiEngineInfo.installedQtVersion || page.aiEngineInfo.qtVersion || "?");
                        if ((page.aiEngineInfo.missingOptionalDeps || []).indexOf("qt6-quick3d") >= 0)
                            return I18n.tr("Qt Quick 3D is unavailable; spatial wallpaper will use the 2D parallax shader.");
                        return I18n.tr("Ready (Qt %1)").arg(page.aiEngineInfo.installedQtVersion || page.aiEngineInfo.qtVersion || "?");
                    }
                    return I18n.tr("Builds locally from your KOS checkout (requires OpenCV and a C++ compiler).");
                }
            }
        }
    }

    SettingsDialogBase {
        id: spatialDetailsDialog
        objectName: "spatialDetailsDialog"
        colors: page.colors
        width: Math.min(440, parent ? parent.width - 32 : 440)
        title: I18n.tr("Spatial wallpaper")
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    objectName: "spatialServiceClearCache"
                    visible: !!page.bridge && Number(page.resources.generatedBytes || (spatialCard.svc ? spatialCard.svc.generatedBytes : 0) || 0) > 0
                    label: I18n.tr("Clear cache")
                    colors: page.colors
                    enabled: !spatialCard.serviceBusy && !(page.aiServices && page.aiServices.busy)
                    onClicked: page.bridge.clearSpatialCache("generated")
                }
                Controls.SettingsTextButton {
                    objectName: "spatialServiceUninstall"
                    visible: !!page.aiServices && spatialCard.serviceInstalled
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    enabled: !spatialCard.serviceBusy && !(page.aiServices && page.aiServices.busy)
                    onClicked: {
                        spatialDetailsDialog.close();
                        page.openAiUninstall("service", "spatial-wallpaper", I18n.tr("Spatial wallpaper"));
                    }
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Close")
                    colors: page.colors
                    emphasized: true
                    onClicked: spatialDetailsDialog.close()
                }
            }
        }
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                objectName: "spatialServiceStatus"
                textFormat: Text.PlainText
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: Foundation.AppTheme.px(12)
                color: page.colors.primaryText
                text: {
                    if (!page.aiServices || !page.aiEngineInstalled) return I18n.tr("Install the On-device AI engine first");
                    if (spatialCard.svc && spatialCard.svc.engineUpgradeRequired) return I18n.tr("Update On-device AI engine to use this service");
                    if (spatialCard.svc && spatialCard.svc.updateAvailable)
                        return I18n.tr("Version %1 · Update to %2 available").arg(spatialCard.svc.installedVersion || "1.0.0").arg(spatialCard.svc.version || "");
                    if (page.resources.enabled) return I18n.tr("Enabled");
                    if (spatialCard.serviceInstalled)
                        return spatialCard.svc && spatialCard.svc.installedVersion
                            ? I18n.tr("Installed version %1").arg(spatialCard.svc.installedVersion)
                            : I18n.tr("Ready to enable");
                    if (spatialCard.svc && spatialCard.svc.modelsReady)
                        return I18n.tr("Models cached locally; click Install to activate");
                    return I18n.tr("Required resources are downloaded on first enablement");
                }
            }
            Text {
                objectName: "spatialMotionHint"
                visible: spatialCard.serviceInstalled
                textFormat: Text.PlainText
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: Foundation.AppTheme.px(12)
                color: page.colors.secondaryText
                text: I18n.tr("3D parallax and foreground layering pause while application windows are visible and resume after 5 seconds on an empty desktop.")
            }
        }
    }

    SettingsDialogBase {
        id: extraServiceDetailsDialog
        objectName: "extraServiceDetailsDialog"
        property var serviceData: ({})
        function openFor(data) {
            serviceData = data || ({});
            open();
        }
        colors: page.colors
        width: Math.min(440, parent ? parent.width - 32 : 440)
        title: page.localText(serviceData.nameLocales, I18n.tr(serviceData.name || serviceData.id || ""))
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    visible: !!page.aiServices && !!extraServiceDetailsDialog.serviceData.installed
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    enabled: !(page.aiServices && page.aiServices.busy)
                    onClicked: {
                        const data = extraServiceDetailsDialog.serviceData;
                        extraServiceDetailsDialog.close();
                        page.openAiUninstall("service", data.id,
                            page.localText(data.nameLocales, data.name || data.id));
                    }
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Close")
                    colors: page.colors
                    emphasized: true
                    onClicked: extraServiceDetailsDialog.close()
                }
            }
        }
        contentItem: Text {
            textFormat: Text.PlainText
            text: page.localText(extraServiceDetailsDialog.serviceData.descriptionLocales,
                I18n.tr(extraServiceDetailsDialog.serviceData.description || ""))
            color: page.colors.primaryText
            font.pixelSize: Foundation.AppTheme.px(12)
            wrapMode: Text.Wrap
        }
    }

    SettingsDialogBase {
        id: aiShellRestartDialog
        objectName: "aiShellRestartDialog"
        colors: page.colors
        width: Math.min(420, parent ? parent.width - 32 : 420)
        title: I18n.tr("Restart desktop shell")
        footer: Item {
            implicitHeight: 58
            RowLayout {
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: 20; bottomMargin: 16 }
                spacing: 8
                Controls.SettingsTextButton {
                    objectName: "aiShellRestartLater"
                    label: I18n.tr("Later")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    onClicked: aiShellRestartDialog.close()
                }
                Controls.SettingsTextButton {
                    objectName: "aiShellRestartConfirm"
                    label: I18n.tr("Restart now")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: {
                        if (page.aiServices) page.aiServices.restartShell();
                        aiShellRestartDialog.close();
                    }
                }
            }
        }
        contentItem: Text {
            textFormat: Text.PlainText
            text: I18n.tr("The 3D spatial wallpaper plugin has been installed. Restart the desktop shell now to enable 3D mesh rendering and foreground layering.")
            color: page.colors.primaryText
            font.pixelSize: Foundation.AppTheme.px(12)
            wrapMode: Text.Wrap
        }
    }
}
