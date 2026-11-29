import "../../../shared/qml/i18n"
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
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
    readonly property var appById: {
        const apps = store && store.apps ? store.apps : [];
        const map = {};
        for (let i = 0; i < apps.length; ++i)
            map[apps[i].id] = apps[i];
        return map;
    }
    readonly property var widgetById: {
        const widgets = store && store.widgets ? store.widgets : [];
        const map = {};
        for (let i = 0; i < widgets.length; ++i)
            map[widgets[i].id] = widgets[i];
        return map;
    }

    function syncAppIds() {
        const apps = store && store.apps ? store.apps : [];
        const ids = [];
        for (let i = 0; i < apps.length; ++i)
            ids.push(apps[i].id);
        if (JSON.stringify(ids) !== JSON.stringify(appIds)) appIds = ids;
    }
    function syncWidgetIds() {
        const widgets = store && store.widgets ? store.widgets : [];
        const ids = [];
        for (let i = 0; i < widgets.length; ++i)
            ids.push(widgets[i].id);
        if (JSON.stringify(ids) !== JSON.stringify(widgetIds)) widgetIds = ids;
    }
    function ensureCatalogFresh() {
        if (visible && store && typeof store.ensureCatalogFresh === "function")
            store.ensureCatalogFresh();
    }
    onStoreChanged: {
        syncAppIds();
        syncWidgetIds();
        Qt.callLater(page.ensureCatalogFresh);
    }

    property var colors
    readonly property color accentColor: colors && colors.accent !== undefined ? colors.accent : "#0a84ff"
    readonly property color secondaryColor: colors && colors.secondaryText !== undefined ? colors.secondaryText : "#6d6d72"
    readonly property color errorColor: (colors && colors.dark) ? "#ff6961" : "#d92d20"
    property var resources: ({})
    property string errorText: ""
    property string requestedApp: ""
    property alias selectedCategory: categoryTabs.currentIndex
    property alias planAppId: planDialog.planAppId
    property alias planId: planDialog.planId
    property alias planData: planDialog.planData
    // A cached plan is data, not a request to show a dialog. Only a click in
    // this page can wait for a fresh plan; navigation destroys that intent.
    property var pendingPlanRequest: null
    property string pendingCheckFeedback: ""
    property bool lastCatalogBusy: false
    property string manualCheckTarget: ""
    property bool appsUpToDateFlash: false
    property bool pluginsUpToDateFlash: false
    readonly property bool catalogBusy: !!(store && store.catalogBusy)

    Timer {
        id: appsUpToDateTimer
        interval: 2500
        repeat: false
        onTriggered: page.appsUpToDateFlash = false
    }
    Timer {
        id: pluginsUpToDateTimer
        interval: 2500
        repeat: false
        onTriggered: page.pluginsUpToDateFlash = false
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
        widgetUninstallDialog.open();
    }

    onSelectedCategoryChanged: {
        if (selectedCategory === 1) refresh();
    }
    onVisibleChanged: {
        if (visible) Qt.callLater(page.ensureCatalogFresh);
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
        Repeater {
            model: [I18n.tr("Apps"), I18n.tr("Services"), I18n.tr("Plugins")]
            delegate: Basic.TabButton {
                id: categoryTab
                required property string modelData
                text: modelData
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
        }
    }

    function catalogMessage(message) { return Messages.catalogMessage(I18n, message); }
    function localText(values, fallback) { return Messages.localText(I18n, values, fallback); }
    function formatBytes(value) { return Messages.formatBytes(I18n, value); }
    function planDownloadBytes(plan) { return Messages.planDownloadBytes(plan); }
    function widgetStatusText(widget) { return Messages.widgetStatusText(I18n, widget, !!(page.store && page.store.testMode)); }
    function appStatusText(app) { return Messages.appStatusText(I18n, app, !!(page.store && page.store.testMode)); }
    function appStage(stage) { return Messages.appStage(I18n, stage); }
    function appEnvironmentError(app) { return Messages.appEnvironmentError(I18n, app); }
    function appFailureText(app) { return Messages.appFailureText(I18n, app); }
    function appError(code) { return Messages.appError(I18n, code); }

    // Test mode banner is shown prominently only while test mode is active.
    // Users toggle test mode inside "Manage app sources".
    Rectangle {
        visible: (page.selectedCategory === 0 || page.selectedCategory === 2) && !!(page.store && page.store.testMode)
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        implicitHeight: testBannerRow.implicitHeight + 16
        radius: 10
        color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.10)
        border.width: 1
        border.color: Qt.rgba(page.accentColor.r, page.accentColor.g, page.accentColor.b, 0.25)
        RowLayout {
            id: testBannerRow
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 12; rightMargin: 12 }
            spacing: 12
            Text {
                objectName: "catalogTestModeBanner"
                textFormat: Text.PlainText
                Layout.fillWidth: true
                text: I18n.tr("Test mode: original app IDs and application data are shared. Uninstall test versions yourself.")
                color: page.accentColor
                wrapMode: Text.Wrap
                font.pixelSize: 12
                font.weight: Font.Medium
            }
            Controls.SettingsTextButton {
                objectName: "catalogTestModeExitButton"
                label: I18n.tr("Exit test mode")
                colors: page.colors
                enabled: !!page.store && !page.store.anyBusy && !page.store.catalogBusy && !page.store.releasesBusy
                onClicked: { modeError.text = ""; testModeDialog.open(); }
            }
        }
    }

    SettingsDialogBase {
        id: testModeDialog
        objectName: "catalogTestModeDialog"
        colors: page.colors
        width: Math.min(480, parent ? parent.width - 32 : 480)
        title: page.store && page.store.testMode ? I18n.tr("Exit test mode") : I18n.tr("Enter test mode")
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.tr("Test mode changes application sources, not application IDs. A test package may replace an installed app and use its existing data. Exiting restores normal sources without uninstalling or restoring applications. Uninstall test versions yourself before reinstalling a normal release.")
                color: page.colors.primaryText
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }
            Text {
                id: modeError
                Layout.fillWidth: true
                textFormat: Text.PlainText
                visible: text.length > 0
                color: page.colors.primaryText
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }
        }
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
                    onClicked: testModeDialog.reject()
                }
                Controls.SettingsTextButton {
                    objectName: "catalogTestModeConfirm"
                    label: I18n.tr("Continue")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: {
                        const error = page.store.setTestMode(!page.store.testMode);
                        modeError.text = page.catalogMessage(error);
                        if (!error) {
                            page.pendingPlanRequest = null;
                            planDialog.close();
                            testModeDialog.close();
                        }
                    }
                }
            }
        }
    }

    function chooseRelease(kind, id, repository, tag) {
        releaseDialog.kind = kind;
        releaseDialog.targetId = id;
        releaseDialog.repository = repository;
        releaseTagField.text = tag || "";
        releaseError.text = "";
        releaseDialog.open();
        page.store.loadReleases(repository);
    }

    SettingsDialogBase {
        id: releaseDialog
        objectName: "catalogReleaseDialog"
        property string kind: ""
        property string targetId: ""
        property string repository: ""
        colors: page.colors
        width: Math.min(560, parent ? parent.width - 32 : 560)
        height: Math.min(560, parent ? parent.height - 32 : 560)
        title: I18n.tr("Select Release")
        contentItem: Flickable {
            clip: true
            contentWidth: width
            contentHeight: releaseContent.implicitHeight + 8
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            ColumnLayout {
                id: releaseContent
                width: parent.width
                spacing: 10
                Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: releaseDialog.repository; color: page.colors.primaryText; font.weight: Font.DemiBold; wrapMode: Text.WrapAnywhere }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.tr("Choose a published Release, including prereleases, or enter its exact tag. Leave blank for the latest stable release. Drafts are not supported.")
                    color: page.colors.secondaryText
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                }
                Basic.TextField {
                    id: releaseTagField
                    objectName: "catalogReleaseTag"
                    Layout.fillWidth: true
                    placeholderText: I18n.tr("Release tag (blank = latest stable)")
                    color: page.colors.primaryText
                    placeholderTextColor: page.colors.secondaryText
                    background: Rectangle {
                        radius: 8
                        color: Qt.rgba(page.secondaryColor.r, page.secondaryColor.g, page.secondaryColor.b, 0.08)
                        border.width: 1
                        border.color: releaseTagField.activeFocus ? page.accentColor : Qt.rgba(page.secondaryColor.r, page.secondaryColor.g, page.secondaryColor.b, 0.20)
                    }
                }
                Controls.SettingsTextButton { label: I18n.tr("Latest stable release"); colors: page.colors; onClicked: releaseTagField.text = "" }
                RowLayout {
                    Layout.fillWidth: true
                    visible: !!page.store && page.store.releasesBusy
                    spacing: 8
                    Controls.LoadingSpinner {
                        size: 12
                        color: page.accentColor
                        running: parent.visible
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: I18n.tr("Loading releases…")
                        color: page.colors.secondaryText
                    }
                }
                Repeater {
                    model: page.store && page.store.releases ? (page.store.releases.releases || []) : []
                    delegate: Controls.SettingsTextButton {
                        required property var modelData
                        label: modelData.tag + (modelData.prerelease ? " · " + I18n.tr("Prerelease") : "")
                        colors: page.colors
                        onClicked: releaseTagField.text = modelData.tag
                    }
                }
                Text { Layout.fillWidth: true; textFormat: Text.PlainText; visible: text.length > 0; text: page.catalogMessage(page.store && page.store.releases ? page.store.releases.error : ""); color: page.colors.secondaryText; wrapMode: Text.Wrap }
                Text { id: releaseError; Layout.fillWidth: true; textFormat: Text.PlainText; visible: text.length > 0; color: page.colors.primaryText; wrapMode: Text.Wrap }
            }
        }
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
                    onClicked: releaseDialog.reject()
                }
                Controls.SettingsTextButton {
                    objectName: "catalogReleaseSave"
                    label: I18n.tr("Apply")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    enabled: !!page.store && page.store.testMode && !page.store.anyBusy && !page.store.catalogBusy
                    onClicked: {
                        const error = releaseDialog.kind === "source"
                            ? page.store.selectSourceRelease(releaseDialog.targetId, releaseDialog.repository, releaseTagField.text)
                            : releaseDialog.kind === "widget"
                            ? page.store.selectWidgetRelease(releaseDialog.targetId, releaseDialog.repository, releaseTagField.text)
                            : page.store.selectAppRelease(releaseDialog.targetId, releaseDialog.repository, releaseTagField.text);
                        releaseError.text = page.catalogMessage(error);
                        if (!error) { page.pendingPlanRequest = null; planDialog.close(); releaseDialog.close(); }
                    }
                }
            }
        }
    }

    // Apps category toolbar (only shown on Apps tab, fixing duplicate toolbar in Plugins).
    RowLayout {
        visible: page.selectedCategory === 0
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        spacing: 8
        Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: page.store && page.store.updateCount ? I18n.tr("%1 apps have updates").arg(page.store.updateCount) : I18n.tr("Applications")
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
            loading: page.manualCheckTarget === "apps" || page.catalogBusy
            label: (page.manualCheckTarget === "apps" || page.catalogBusy)
                ? I18n.tr("Checking for updates…")
                : I18n.tr("Check all updates")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            enabled: !!page.store && page.manualCheckTarget !== "apps" && !page.catalogBusy && !page.store.anyBusy && !page.store.hasActiveMutation
            onClicked: {
                page.appsUpToDateFlash = false;
                appsUpToDateTimer.stop();
                page.pendingCheckFeedback = "apps";
                page.store.checkAllUpdates();
                const busy = !!(page.store && page.store.catalogBusy);
                page.manualCheckTarget = busy ? "apps" : "";
                page.lastCatalogBusy = busy;
                if (!busy) {
                    page.pendingCheckFeedback = "";
                    const err = page.store.catalogError || "";
                    if (!err && !page.store.updateCount) {
                        page.appsUpToDateFlash = true;
                        appsUpToDateTimer.restart();
                    }
                }
            }
        }
        Controls.SettingsTextButton {
            label: I18n.tr("Manage app sources")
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
            text: page.store && page.store.widgetUpdateCount ? I18n.tr("%1 plugins have updates").arg(page.store.widgetUpdateCount) : I18n.tr("Plugins")
            color: page.colors.primaryText
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }
        Text {
            textFormat: Text.PlainText
            visible: page.pluginsUpToDateFlash
            text: I18n.tr("Up to date")
            color: page.colors.secondaryText
            font.pixelSize: 11
        }
        Controls.SettingsTextButton {
            objectName: "widgetCatalogRefresh"
            loading: page.manualCheckTarget === "plugins" || page.catalogBusy
            label: (page.manualCheckTarget === "plugins" || page.catalogBusy)
                ? I18n.tr("Checking…")
                : I18n.tr("Refresh")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            enabled: !!page.store && page.manualCheckTarget !== "plugins" && !page.catalogBusy && !page.store.anyBusy && !page.store.hasActiveMutation
            onClicked: {
                page.pluginsUpToDateFlash = false;
                pluginsUpToDateTimer.stop();
                page.pendingCheckFeedback = "plugins";
                if (typeof page.store.refreshCatalog === "function") page.store.refreshCatalog();
                if (typeof page.store.refreshWidgets === "function") page.store.refreshWidgets();
                const busy = !!(page.store && page.store.catalogBusy);
                page.manualCheckTarget = busy ? "plugins" : "";
                page.lastCatalogBusy = busy;
                if (!busy) {
                    page.pendingCheckFeedback = "";
                    const err = page.store.catalogError || "";
                    if (!err && !page.store.widgetUpdateCount) {
                        page.pluginsUpToDateFlash = true;
                        pluginsUpToDateTimer.restart();
                    }
                }
            }
        }
        Controls.SettingsTextButton {
            label: I18n.tr("Manage app sources")
            colors: page.colors
            implicitHeight: 28
            cornerRadius: 14
            onClicked: sourceDialog.open()
        }
    }

    Rectangle {
        objectName: "catalogErrorBanner"
        visible: (page.selectedCategory === 0 || page.selectedCategory === 2) && catalogErrorText.text.length > 0
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        implicitHeight: catalogErrorRow.implicitHeight + 20
        radius: 10
        color: Qt.rgba(page.errorColor.r, page.errorColor.g, page.errorColor.b, 0.12)
        border.width: 1
        border.color: Qt.rgba(page.errorColor.r, page.errorColor.g, page.errorColor.b, 0.35)
        RowLayout {
            id: catalogErrorRow
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 12; rightMargin: 12 }
            spacing: 8
            Text {
                id: catalogErrorText
                objectName: "catalogErrorText"
                textFormat: Text.PlainText
                Layout.fillWidth: true
                text: page.catalogMessage(page.store ? (page.store.catalogError || "") : "")
                color: page.errorColor
                font.pixelSize: 12
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }
        }
    }

    SourceManagerDialog {
        id: sourceDialog
        colors: page.colors
        page: page
        onRemoveSourceRequested: function(sourceId) {
            removeSourceDialog.sourceId = sourceId;
            removeSourceDialog.open();
        }
        onTestModeDialogRequested: {
            modeError.text = "";
            testModeDialog.open();
        }
    }

    SettingsDialogBase {
        id: removeSourceDialog
        property string sourceId: ""
        colors: page.colors
        width: Math.min(400, parent ? parent.width - 32 : 400)
        title: I18n.tr("Remove source")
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
                    onClicked: removeSourceDialog.reject()
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Remove source")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: removeSourceDialog.accept()
                }
            }
        }
        contentItem: Text {
            textFormat: Text.PlainText
            text: I18n.tr("Installed applications are kept. Updates from this source will stop.")
            color: page.colors.primaryText
            font.pixelSize: 12
            wrapMode: Text.Wrap
        }
        onAccepted: if (page.store) sourceDialog.sourceErrorMessage = page.store.removeSource(sourceId)
    }

    function refresh() {
        if (compatible)
            bridge.wallpaperSnapshot();
    }

    Component.onCompleted: {
        if (requestedApp) requestReveal();
        if (openSourcesOnCompleted) Qt.callLater(function() {
            sourceDialog.open();
            page.sourcesOpened();
        });
        syncAppIds();
        syncWidgetIds();
        Qt.callLater(page.ensureCatalogFresh);
        if (compatible)
            bridge.inspectSpatialService();
        refresh();
        if (store) {
            if (typeof store.refreshApps === "function") store.refreshApps();
            else store.refresh();
            if (typeof store.refreshWidgets === "function") store.refreshWidgets();
        }
    }

    Connections {
        target: page.bridge
        ignoreUnknownSignals: true
        function onWallpaperSnapshotChanged(state) {
            page.resources = state.spatialResources || ({});
            page.snapshotReceived = !!state.spatialResources;
            page.errorText = page.resources.error || "";
        }
    }

    Timer {
        interval: 60000
        running: page.visible && !!page.store
        repeat: true
        onTriggered: page.ensureCatalogFresh()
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
                text: !page.compatible ? I18n.tr("The Settings bridge has not been built") : page.resources.available === false ? I18n.tr("This build does not include the spatial wallpaper component") : page.resources.busy ? (page.resources.stage || I18n.tr("Preparing…")) + (Number(page.resources.progress) >= 0 ? " · " + Math.round(Number(page.resources.progress) * 100) + "%" : "") : page.checking ? I18n.tr("Checking resources…") : page.resources.enabled ? I18n.tr("Enabled") : page.resources.ready ? I18n.tr("Ready to enable") : I18n.tr("Required resources are downloaded on first enablement")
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
            page.syncAppIds();
            page.syncWidgetIds();
            if (page.store) {
                const busyNow = !!page.store.catalogBusy;
                if (!busyNow) page.manualCheckTarget = "";
                if (page.lastCatalogBusy && !busyNow && page.pendingCheckFeedback) {
                    const mode = page.pendingCheckFeedback;
                    page.pendingCheckFeedback = "";
                    const err = page.store.catalogError || "";
                    if (!err) {
                        if (mode === "apps" && !page.store.updateCount) {
                            page.appsUpToDateFlash = true;
                            appsUpToDateTimer.restart();
                        } else if (mode === "plugins" && !page.store.widgetUpdateCount) {
                            page.pluginsUpToDateFlash = true;
                            pluginsUpToDateTimer.restart();
                        }
                    }
                }
                page.lastCatalogBusy = busyNow;
            }
            if (!page.store || planDialog.visible || !page.pendingPlanRequest || !page.visible) return;
            const apps = page.store.apps || [];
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
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.topMargin: 8
        spacing: 8
        Controls.LoadingSpinner {
            visible: page.catalogBusy
            running: page.catalogBusy
            size: 12
            color: page.accentColor
        }
        Text {
            objectName: "appCatalogEmpty"
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: page.catalogBusy
                ? I18n.tr("Checking…")
                : I18n.tr("No applications are available in the configured sources yet.")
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
        delegate: Controls.ExtensionEntry {
            id: appCard
            visible: page.selectedCategory === 0
            required property var modelData
            readonly property var app: (page.appById && page.appById[modelData]) || ({ id: modelData, name: "" })
            readonly property bool cardLocked: page.manualCheckTarget === "apps" || page.catalogBusy || (!!(page.store && page.store.anyBusy) && !app.busy)
            readonly property bool blocked: !!(page.store && page.store.anyBusy) || page.manualCheckTarget === "apps" || page.catalogBusy
            readonly property bool checkingStatus: !app.statusKnown && !page.appEnvironmentError(app)
            enabled: !cardLocked
            opacity: cardLocked ? 0.65 : 1.0
            Behavior on opacity { NumberAnimation { duration: 150 } }
            readonly property bool canUpdate: !!app.installed && !!app.managed && !!app.updateAvailable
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
                + page.localText(app.descriptionLocales, I18n.tr(app.description || ""))
            iconName: app.iconName || "grid"
            iconSource: app.iconSource || ""
            iconInset: 0
            actionObjectName: app.id + "Action"
            actionLoading: (!!app.busy && app.stage !== "status") || checkingStatus
            actionText: (app.busy && app.stage === "check-update") || checkingStatus
                ? I18n.tr("Checking…")
                : app.busy && app.stage !== "status"
                ? I18n.tr("Working…")
                : canUpdate ? I18n.tr("Update")
                : app.installed ? I18n.tr("Open") : I18n.tr("Install")
            actionEnabled: !blocked && !!app.statusKnown && (!!app.installed || (app.available !== false && (app.catalogApproved !== false || !!(page.store && page.store.testMode))))
            actionAvailable: !blocked && !!page.store && !page.store.hasActiveMutation
                && !!app.statusKnown && (!!app.installed || (app.available !== false && (app.catalogApproved !== false || !!(page.store && page.store.testMode))))
            onActivated: {
                if (canUpdate) page.requestPlan(app, true);
                else if (app.installed) page.store.open(app.id);
                else page.requestPlan(app, false);
            }
            onDetailsRequested: page.openAppDetails(appCard.app.id)
        }
    }

    RowLayout {
        visible: page.selectedCategory === 2 && page.widgetIds.length === 0
        Layout.columnSpan: 2
        Layout.fillWidth: true
        Layout.topMargin: 8
        spacing: 8
        Controls.LoadingSpinner {
            visible: page.catalogBusy
            running: page.catalogBusy
            size: 12
            color: page.accentColor
        }
        Text {
            objectName: "widgetCatalogEmpty"
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: page.catalogBusy
                ? I18n.tr("Checking…")
                : I18n.tr("No plugins are available in the configured sources yet.")
            color: page.colors.secondaryText
            font.pixelSize: 12
            wrapMode: Text.Wrap
        }
    }

    Repeater {
        id: widgetEntries
        model: page.widgetIds
        delegate: Controls.ExtensionEntry {
            id: widgetCard
            visible: page.selectedCategory === 2
            required property var modelData
            readonly property var widget: (page.widgetById && page.widgetById[modelData]) || ({ id: modelData, name: "" })
            readonly property bool cardLocked: page.manualCheckTarget === "plugins" || page.catalogBusy || (!!(page.store && page.store.anyBusy) && !widget.busy)
            readonly property bool blocked: !!(page.store && page.store.anyBusy) || page.manualCheckTarget === "plugins" || page.catalogBusy
            enabled: !cardLocked
            opacity: cardLocked ? 0.65 : 1.0
            Behavior on opacity { NumberAnimation { duration: 150 } }
            readonly property bool canUpdate: !!widget.installed && !!widget.managed && !!widget.updateAvailable
            readonly property bool canInstall: !widget.installed && widget.available !== false && (widget.catalogApproved !== false || !!(page.store && page.store.testMode))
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
        colors: page.colors
        width: Math.min(380, parent ? parent.width - 32 : 380)
        title: I18n.tr("Uninstall %1?").arg(widgetName)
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
                    onClicked: widgetUninstallDialog.reject()
                }
                Controls.SettingsTextButton {
                    label: I18n.tr("Uninstall")
                    colors: page.colors
                    implicitHeight: 30
                    cornerRadius: 15
                    emphasized: true
                    onClicked: widgetUninstallDialog.accept()
                }
            }
        }
        onAccepted: if (page.store) page.store.uninstallWidget(widgetId)
        contentItem: Text {
            textFormat: Text.PlainText
            text: I18n.tr("The plugin will be removed from your user widget directory. Your desktop layout records remain safe.")
            color: page.colors.primaryText
            font.pixelSize: 12
            wrapMode: Text.Wrap
        }
    }
}
