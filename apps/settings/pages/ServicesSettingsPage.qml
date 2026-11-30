import "../../../shared/qml/i18n"
import QtQuick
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
    property bool appsUpToDateFlash: false
    readonly property bool catalogBusy: !!(store && store.catalogBusy)
    readonly property bool checkingWidgetUpdates: !!(store && store.checkingWidgetUpdates)

    Timer {
        id: appsUpToDateTimer
        interval: 2500
        repeat: false
        onTriggered: page.appsUpToDateFlash = false
    }
    function requestPlan(app, updating) {
        if (!store || store.anyBusy) return;
        const previous = app.flatpak ? app.flatpak.plan || ({}) : ({});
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
        if (selectedCategory === 1) Qt.callLater(page.inspectSpatialService);
    }
    onVisibleChanged: {
        if (visible) {
            Qt.callLater(page.refreshVisibleList);
            if (selectedCategory === 1) Qt.callLater(page.inspectSpatialService);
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
            font.pixelSize: 12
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
            font.pixelSize: 12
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
                    font.pixelSize: 13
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
                font.pixelSize: 12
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
            text: page.appUpdateCount ? I18n.tr("%1 apps have updates").arg(page.appUpdateCount) : I18n.tr("Applications")
            color: page.colors.primaryText
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }
        Text {
            textFormat: Text.PlainText
            visible: page.appsUpToDateFlash
            text: I18n.tr("Up to date")
            color: page.colors.secondaryText
            font.pixelSize: 11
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
            onClicked: {
                page.appsUpToDateFlash = false;
                appsUpToDateTimer.stop();
                page.store.checkAllUpdates();
                page.manualAppCheck = page.catalogBusy;
            }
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
            text: page.widgetUpdateCount ? I18n.tr("%1 plugins have updates").arg(page.widgetUpdateCount) : I18n.tr("Plugins")
            color: page.colors.primaryText
            font.pixelSize: 13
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
            onClicked: page.store.checkWidgetUpdates()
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

    RowLayout {
        id: manualUpdateProgress
        objectName: page.selectedCategory === 2 ? "manualWidgetUpdateProgress" : "manualAppUpdateProgress"
        visible: (page.selectedCategory === 0 && page.manualAppCheck && page.catalogBusy)
            || (page.selectedCategory === 2 && page.checkingWidgetUpdates)
        Layout.columnSpan: 2
        Layout.fillWidth: true
        spacing: 8
        Controls.LoadingSpinner {
            running: parent.visible
            size: 16
            color: page.accentColor
        }
        Text {
            Layout.fillWidth: true
            text: I18n.tr("Checking for updates…")
            textFormat: Text.PlainText
            color: page.colors.secondaryText
            font.pixelSize: 12
        }
    }

    StoreErrorBanner {
        objectName: "flatpakMissingBanner"
        visible: page.selectedCategory === 0 && !!(page.store && page.store.flatpakMissing)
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
            font.pixelSize: 12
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
        if (selectedCategory === 1) Qt.callLater(page.inspectSpatialService);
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

    ColumnLayout {
        id: spatialCard
        property bool detailsExpanded: false
        visible: page.selectedCategory === 1
        Layout.fillWidth: true
        Layout.preferredWidth: page.entryWidth
        Layout.minimumWidth: 0
        Layout.alignment: Qt.AlignTop
        spacing: 12
        Controls.ExtensionEntry {
            id: spatialEntry
            Layout.fillWidth: true
            category: I18n.tr("Service")
            colors: page.colors
            title: I18n.tr("Spatial wallpaper")
            description: I18n.tr("Add depth and motion to your wallpaper")
            iconSource: Qt.resolvedUrl("../icons/spatial-wallpaper.svg")
            actionObjectName: "spatialServiceAction"
            actionLoading: !!page.resources.busy || page.checking
            actionText: !page.available ? I18n.tr("Unavailable") : page.resources.busy ? I18n.tr("Preparing…") : page.checking ? I18n.tr("Checking…") : page.resources.enabled ? I18n.tr("Disable") : page.resources.ready ? I18n.tr("Enable") : I18n.tr("Get")
            actionEnabled: page.available && !page.resources.busy && !page.checking
            onDetailsRequested: spatialCard.detailsExpanded = !spatialCard.detailsExpanded
            onActivated: {
                if (page.resources.enabled)
                    page.bridge.disableSpatialService();
                else
                    page.bridge.initializeSpatialService();
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            visible: spatialCard.detailsExpanded || !!page.resources.busy || page.errorText.length > 0
            spacing: 8
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: Qt.rgba(page.secondaryColor.r, page.secondaryColor.g, page.secondaryColor.b, 0.15)
            }
            Text {
                textFormat: Text.PlainText
                objectName: "spatialServiceStatus"
                visible: spatialCard.detailsExpanded || !page.available || page.checking || !!page.resources.busy
                Layout.fillWidth: true
                text: !page.compatible ? I18n.tr("The Settings bridge has not been built") : page.resources.available === false ? I18n.tr("This build does not include the spatial wallpaper component") : page.resources.busy ? I18n.tr("Preparing…") + (Number(page.resources.progress) >= 0 ? " · " + Math.round(Number(page.resources.progress) * 100) + "%" : "") : page.checking ? I18n.tr("Checking resources…") : page.resources.enabled ? I18n.tr("Enabled") : page.resources.ready ? I18n.tr("Ready to enable") : I18n.tr("Required resources are downloaded on first enablement")
                color: page.colors.secondaryText
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }
            ProgressBar {
                id: downloadProgress
                objectName: "spatialServiceProgress"
                Layout.fillWidth: true
                visible: !!page.resources.busy
                indeterminate: !(Number(page.resources.progress) >= 0)
                value: Math.max(0, Math.min(1, Number(page.resources.progress) || 0))
                implicitHeight: 4
                background: Rectangle {
                    radius: 2
                    color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.1)
                }
                contentItem: Item {
                    Rectangle {
                        width: parent.width * (page.resources.progress >= 0 ? downloadProgress.position : 0.3)
                        height: parent.height
                        radius: 2
                        color: page.accentColor
                        SequentialAnimation on opacity {
                            running: !!page.resources.busy && !(Number(page.resources.progress) >= 0)
                            loops: Animation.Infinite
                            NumberAnimation { from: 0.4; to: 1; duration: 650 }
                            NumberAnimation { from: 1; to: 0.4; duration: 650 }
                        }
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                objectName: "spatialServiceError"
                Layout.fillWidth: true
                visible: page.errorText.length > 0
                text: page.errorText
                wrapMode: Text.Wrap
                color: page.colors.primaryText
                font.pixelSize: 12
            }
        }
    }

    Connections {
        target: page.store
        ignoreUnknownSignals: true
        function onChanged() {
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
                const plan = app.flatpak ? app.flatpak.plan || ({}) : ({});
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
            && !manualUpdateProgress.visible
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
            font.pixelSize: 12
            wrapMode: Text.Wrap
        }
    }

    // Catalog cards use the installed backend state. Native installations may coexist
    // and never change Install/Open/Uninstall availability.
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
        category: I18n.tr("App")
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
        actionEnabled: !blocked && !!app.statusKnown && (!!app.installed || (app.available !== false && app.catalogApproved !== false))
        actionAvailable: !blocked && !!page.store && !page.store.hasActiveMutation
            && !!app.statusKnown && (!!app.installed || (app.available !== false && app.catalogApproved !== false))
        onActivated: {
            if (canUpdate) page.requestPlan(app, true);
            else if (app.installed) page.store.open(app.id);
            else page.requestPlan(app, false);
        }
        onDetailsRequested: page.openAppDetails(appCard.app.id)
    }

    RowLayout {
        visible: page.selectedCategory === 2 && page.widgetIds.length === 0 && !manualUpdateProgress.visible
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
            font.pixelSize: 12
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
        property bool working: false
        width: Math.min(420, parent ? parent.width - 32 : 420)
        colors: page.colors
        title: info.exists ? I18n.tr("Replace existing plugin?") : I18n.tr("Import plugin")
        closePolicy: working ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside

        function inspect(file) {
            info = ({});
            errorCode = "";
            working = true;
            open();
            if (!page.store.prepareWidgetImport(file)) {
                working = false;
                errorCode = "BUSY";
            }
        }

        onClosed: if (page.store) page.store.discardWidgetImport()
        contentItem: ColumnLayout {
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
                Layout.fillWidth: true
                visible: text.length > 0
                textFormat: Text.PlainText
                text: widgetImportDialog.errorCode ? page.appError(widgetImportDialog.errorCode) : ""
                color: page.errorColor
                wrapMode: Text.Wrap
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
            }
            function onWidgetImportFinished(code) {
                widgetImportDialog.working = false;
                widgetImportDialog.errorCode = code;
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
            font.pixelSize: 12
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
                font.pixelSize: 12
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
}
