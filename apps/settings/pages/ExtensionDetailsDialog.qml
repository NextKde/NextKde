import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Layouts
import "../../../shared/qml/controls" as LiquidControls
import "../../../shared/qml/i18n"
import "../components" as Controls

// Single reusable details dialog for both Apps ("app") and Plugins ("widget").
SettingsDialogBase {
    id: detailsDialog
    property string mode: "app"
    property string targetId: ""
    property var page: null
    property bool checkRequested: false
    property bool wasChecking: false
    property bool showUpToDateNotice: false
    property bool showTechnicalDetails: false
    readonly property bool technicalVisible: showTechnicalDetails || testMode
    readonly property color errorColor: detailsDialog.isDark ? "#ff6961" : "#d92d20"

    readonly property bool isWidget: mode === "widget"
    readonly property var itemData: {
        if (!page) return ({});
        const map = isWidget ? page.widgetById : page.appById;
        const ids = isWidget ? page.widgetIds : page.appIds;
        const id = targetId || (ids && ids.length ? ids[0] : "");
        return (map && id && map[id]) ? map[id] : (id ? { id: id, name: "" } : ({}));
    }
    readonly property string effectiveId: itemData.id || targetId || ""
    readonly property bool blocked: !!(page && page.store && page.store.anyBusy)
    readonly property bool testMode: !!(page && page.store && page.store.testMode)
    readonly property bool canUpdate: !!itemData.installed && !!itemData.managed && !!itemData.updateAvailable
    readonly property bool canInstall: isWidget && !itemData.installed && itemData.available !== false
        && (itemData.catalogApproved !== false || testMode)

    readonly property string displayTitle: page
        ? page.localText(itemData.nameLocales, I18n.tr(itemData.name || itemData.id || ""))
        : ""
    readonly property string displayDescription: page
        ? ((itemData.updateAvailable ? I18n.tr("Update available") + " · " : "")
            + page.localText(itemData.descriptionLocales, I18n.tr(itemData.description || "")))
        : ""
    readonly property bool checkingStatus: !isWidget && !itemData.statusKnown && !(page && page.appEnvironmentError(itemData))
    readonly property bool actionLoading: isWidget
        ? !!itemData.busy
        : ((!!itemData.busy && itemData.stage !== "status") || checkingStatus)
    readonly property string actionText: isWidget
        ? (itemData.busy ? I18n.tr("Working…") : canUpdate ? I18n.tr("Update") : itemData.installed ? I18n.tr("Installed") : I18n.tr("Install"))
        : ((itemData.busy && itemData.stage === "check-update") || checkingStatus
            ? I18n.tr("Checking…")
            : itemData.busy && itemData.stage !== "status"
            ? I18n.tr("Working…")
            : canUpdate ? I18n.tr("Update") : itemData.installed ? I18n.tr("Open") : I18n.tr("Install"))
    readonly property bool actionEnabled: isWidget
        ? (!blocked && (canUpdate || canInstall))
        : (!blocked && !!itemData.statusKnown && (!!itemData.installed || (itemData.available !== false && (itemData.catalogApproved !== false || testMode))))
    readonly property bool actionAvailable: isWidget
        ? (!blocked && !!(page && page.store) && !page.store.hasActiveMutation && (canUpdate || canInstall))
        : (!blocked && !!(page && page.store) && !page.store.hasActiveMutation && !!itemData.statusKnown && (!!itemData.installed || (itemData.available !== false && (itemData.catalogApproved !== false || testMode))))

    objectName: effectiveId + (isWidget ? "WidgetDetailsDialog" : "DetailsDialog")
    width: Math.min(520, parent ? parent.width - 32 : 520)
    implicitHeight: header.implicitHeight + topPadding + detailsContent.childrenRect.height + 40
        + bottomPadding + footer.implicitHeight + spacing * 2
    height: Math.min(implicitHeight, parent ? parent.height - 32 : implicitHeight)
    padding: 0
    topPadding: 0
    bottomPadding: 0
    spacing: 0
    title: I18n.tr("%1: %2").arg(displayTitle).arg(I18n.tr("Details"))
    header: Item {}

    Timer {
        id: upToDateTimer
        interval: 2500
        repeat: false
        onTriggered: detailsDialog.showUpToDateNotice = false
    }

    onOpened: {
        detailsDialog.checkRequested = false;
        detailsDialog.wasChecking = false;
        detailsDialog.showUpToDateNotice = false;
        detailsDialog.showTechnicalDetails = false;
        upToDateTimer.stop();
        if (!page) return;
        if (!targetId) {
            const ids = isWidget ? page.widgetIds : page.appIds;
            if (ids && ids.length) targetId = ids[0];
        }
        if (!isWidget) {
            const target = detailsDialog.itemData;
            const canCheck = !detailsDialog.blocked && target.backend !== "flatpak-unavailable"
                && (target.backend !== "flatpak" && target.backend !== "flatpak-ready" || !!target.canCheckUpdates);
            if (page.store && canCheck && !target.latestVersion && !target.busy)
                page.store.checkUpdates(target.id);
        }
    }

    Connections {
        target: page
        function onVisibleChanged() {
            if (page && !page.visible) detailsDialog.close();
        }
    }

    Connections {
        target: page ? page.store : null
        ignoreUnknownSignals: true
        function onChanged() {
            if (!detailsDialog.opened || !detailsDialog.checkRequested || !page || !page.store) return;
            const checkingNow = !!page.store.catalogBusy
                || (!!detailsDialog.itemData.busy && detailsDialog.itemData.stage === "check-update");
            if (checkingNow) {
                detailsDialog.wasChecking = true;
                return;
            }
            if (detailsDialog.wasChecking || !page.store.catalogBusy) {
                detailsDialog.checkRequested = false;
                detailsDialog.wasChecking = false;
                if (!detailsDialog.itemData.updateAvailable && !detailsDialog.itemData.code && !page.store.catalogError) {
                    detailsDialog.showUpToDateNotice = true;
                    upToDateTimer.restart();
                }
            }
        }
    }

    footer: Item {
        implicitHeight: 58
        Controls.SettingsTextButton {
            objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetDetailsClose" : "DetailsClose")
            anchors {
                right: parent.right
                bottom: parent.bottom
                rightMargin: 24
                bottomMargin: 20
            }
            label: I18n.tr("Close")
            colors: detailsDialog.colors
            implicitHeight: 30
            cornerRadius: 15
            onClicked: detailsDialog.close()
        }
    }

    contentItem: Flickable {
        implicitHeight: detailsContent.childrenRect.height + 40
        contentWidth: width
        contentHeight: detailsContent.childrenRect.height + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: detailsContent
            x: 20
            y: 18
            width: parent.width - 40
            spacing: 0

            // Header: artwork, identity, subtitle, primary action.
            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 16
                spacing: 14
                Item {
                    Layout.preferredWidth: 60
                    Layout.preferredHeight: 60
                    Image {
                        id: catalogIcon
                        anchors.centerIn: parent
                        width: parent.width
                        height: width
                        source: detailsDialog.itemData.iconSource || ""
                        sourceSize: Qt.size(132, 132)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                    }
                    Rectangle {
                        visible: catalogIcon.status !== Image.Ready
                        anchors.fill: parent
                        radius: 14
                        color: "#5b7cfa"
                        LiquidControls.VectorIcon {
                            anchors.centerIn: parent
                            size: 28
                            name: detailsDialog.itemData.iconName || "grid"
                            color: "white"
                        }
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 3
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: detailsDialog.displayTitle
                        color: detailsDialog.primaryTextColor
                        font.pixelSize: 17
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: detailsDialog.displayDescription
                        color: detailsDialog.secondaryTextColor
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
                Basic.Button {
                    id: detailsAction
                    Layout.alignment: Qt.AlignVCenter
                    Layout.leftMargin: 12
                    Layout.preferredWidth: Math.max(54, detailsActionContent.implicitWidth + 22)
                    implicitHeight: 26
                    padding: 0
                    objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetDetailsAction" : "DetailsAction")
                    text: detailsDialog.actionText
                    enabled: detailsDialog.actionEnabled
                    hoverEnabled: detailsAction.enabled
                    Accessible.name: detailsDialog.displayTitle + ": " + text
                    onClicked: {
                        if (!page || !page.store) return;
                        if (detailsDialog.isWidget) {
                            if (detailsDialog.canUpdate) page.store.updateWidget(detailsDialog.effectiveId);
                            else if (detailsDialog.canInstall) page.store.installWidget(detailsDialog.effectiveId);
                        } else {
                            if (detailsDialog.canUpdate) page.requestPlan(detailsDialog.itemData, true);
                            else if (detailsDialog.itemData.installed) page.store.open(detailsDialog.effectiveId);
                            else page.requestPlan(detailsDialog.itemData, false);
                        }
                    }
                    contentItem: Item {
                        implicitWidth: detailsActionContent.implicitWidth
                        implicitHeight: detailsActionContent.implicitHeight
                        Row {
                            id: detailsActionContent
                            anchors.centerIn: parent
                            spacing: 5
                            Controls.LoadingSpinner {
                                visible: detailsDialog.actionLoading
                                running: detailsDialog.actionLoading
                                size: 12
                                color: detailsDialog.accentColor
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                textFormat: Text.PlainText
                                id: detailsActionLabel
                                text: detailsAction.text
                                color: detailsDialog.actionLoading
                                    ? detailsDialog.accentColor
                                    : (detailsAction.enabled && detailsDialog.actionAvailable)
                                    ? detailsDialog.accentColor
                                    : Qt.rgba(detailsDialog.secondaryTextColor.r, detailsDialog.secondaryTextColor.g, detailsDialog.secondaryTextColor.b, 0.6)
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }
                    background: Rectangle {
                        radius: height / 2
                        color: detailsDialog.actionLoading
                            ? Qt.rgba(detailsDialog.accentColor.r, detailsDialog.accentColor.g, detailsDialog.accentColor.b, 0.12)
                            : (detailsAction.enabled && detailsDialog.actionAvailable)
                            ? Qt.rgba(detailsDialog.accentColor.r, detailsDialog.accentColor.g, detailsDialog.accentColor.b,
                                detailsAction.down ? 0.24 : detailsAction.hovered ? 0.18 : 0.12)
                            : Qt.rgba(detailsDialog.secondaryTextColor.r, detailsDialog.secondaryTextColor.g, detailsDialog.secondaryTextColor.b, 0.10)
                        border.width: detailsAction.visualFocus ? 2 : 0
                        border.color: detailsDialog.accentColor
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: detailsDialog.dividerColor
            }

            // Status section.
            Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                Layout.topMargin: 14
                text: I18n.tr("STATUS")
                color: detailsDialog.secondaryTextColor
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
            }
            Text {
                textFormat: Text.PlainText
                objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetStatus" : "Status")
                Layout.fillWidth: true
                Layout.topMargin: 5
                text: page
                    ? (detailsDialog.isWidget
                        ? page.widgetStatusText(detailsDialog.itemData)
                        : page.appStatusText(detailsDialog.itemData))
                    : ""
                color: detailsDialog.secondaryTextColor
                font.pixelSize: 12
                lineHeight: 1.15
                wrapMode: Text.Wrap
            }
            Text {
                textFormat: Text.PlainText
                objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetVersion" : "Version")
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: !!detailsDialog.itemData.version || !!detailsDialog.itemData.latestVersion || !!detailsDialog.itemData.catalogVersion
                text: I18n.tr("Installed: %1 · Latest: %2")
                    .arg(detailsDialog.itemData.version || I18n.tr("Not installed"))
                    .arg(detailsDialog.itemData.latestVersion || detailsDialog.itemData.catalogVersion || I18n.tr("Not checked"))
                color: detailsDialog.secondaryTextColor
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: !detailsDialog.isWidget && detailsDialog.technicalVisible
                    && (!!detailsDialog.itemData.lastChecked || detailsDialog.itemData.backend === "flatpak")
                spacing: 4
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    visible: !!detailsDialog.itemData.lastChecked
                    text: I18n.tr("Last checked: %1").arg(detailsDialog.itemData.lastChecked || "")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }

                // Flatpak provenance block (apps only, collapsed by default).
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    Layout.topMargin: 8
                    visible: detailsDialog.itemData.backend === "flatpak"
                    text: I18n.tr("SOURCE")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.6
                }
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    visible: detailsDialog.itemData.backend === "flatpak"
                    text: I18n.tr("Flatpak · %1 · %2").arg(detailsDialog.itemData.scope || "").arg(detailsDialog.itemData.origin || "")
                    color: detailsDialog.primaryTextColor
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                }
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    visible: detailsDialog.itemData.backend === "flatpak"
                    text: detailsDialog.itemData.bundleManaged
                        ? (detailsDialog.itemData.developerSignature
                            ? I18n.tr("Developer signature and SHA-256 verification")
                            : I18n.tr("Trusted GitHub repository and SHA-256 verification"))
                        : I18n.tr("This installation could not be associated with its application source. Settings will not update it.")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }
            }

            // Update note (apps only).
            Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                Layout.topMargin: 12
                visible: !detailsDialog.isWidget && detailsDialog.itemData.backend === "flatpak"
                    && !!detailsDialog.itemData.flatpakUpdate && !!detailsDialog.itemData.flatpakUpdate.commit
                text: I18n.tr("WHAT'S NEW")
                color: detailsDialog.secondaryTextColor
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
            }
            Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                Layout.topMargin: 5
                visible: !detailsDialog.isWidget && detailsDialog.itemData.backend === "flatpak"
                    && !!detailsDialog.itemData.flatpakUpdate && !!detailsDialog.itemData.flatpakUpdate.commit
                text: detailsDialog.itemData.flatpakUpdate && detailsDialog.itemData.flatpakUpdate.available
                    ? I18n.tr("An update is available. Review and confirm to install it.")
                    : I18n.tr("The installed version matches the approved catalog release.")
                color: detailsDialog.secondaryTextColor
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }

            // Live progress while a task runs (apps and widgets).
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 14
                visible: !!detailsDialog.itemData.busy
                spacing: 6
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    text: I18n.tr("PROGRESS")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.6
                }
                Basic.ProgressBar {
                    Layout.fillWidth: true
                    indeterminate: !(detailsDialog.itemData.progress >= 0)
                    value: Math.max(0, Math.min(1, detailsDialog.itemData.progress || 0))
                }
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    visible: !detailsDialog.isWidget
                    text: I18n.tr("Elapsed: %1").arg(Math.floor((detailsDialog.itemData.elapsedSeconds || 0) / 60) + ":" + ("0" + ((detailsDialog.itemData.elapsedSeconds || 0) % 60)).slice(-2))
                        + " · " + I18n.tr("Tasks continue in the background after closing this window.")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    visible: !detailsDialog.isWidget && !!detailsDialog.itemData.transactionStatus
                    text: I18n.tr(detailsDialog.itemData.transactionStatus || "")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }
            }

            // Error block.
            Text {
                textFormat: Text.PlainText
                objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetError" : "Error")
                Layout.fillWidth: true
                Layout.topMargin: detailsDialog.isWidget ? 12 : 14
                visible: (!!detailsDialog.itemData.code && detailsDialog.itemData.code !== "EXTERNALLY_MANAGED")
                    || (detailsDialog.isWidget && !!detailsDialog.itemData.invalidReason)
                    || (!detailsDialog.isWidget && !!(page && page.store && page.store.catalogError))
                text: page
                    ? (detailsDialog.itemData.code && detailsDialog.itemData.code !== "EXTERNALLY_MANAGED"
                        ? page.appFailureText(detailsDialog.itemData)
                        : detailsDialog.isWidget && detailsDialog.itemData.invalidReason
                        ? String(detailsDialog.itemData.invalidReason || "")
                        : (!detailsDialog.isWidget && page.store && page.store.catalogError)
                        ? page.catalogMessage(page.store.catalogError)
                        : "")
                    : ""
                color: detailsDialog.errorColor
                font.pixelSize: 12
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }

            // Dependencies (apps only).
            Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                Layout.topMargin: 14
                visible: !detailsDialog.isWidget && (detailsDialog.itemData.dependencies || []).length > 0
                text: I18n.tr("REQUIRES")
                color: detailsDialog.secondaryTextColor
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
            }
            Repeater {
                model: !detailsDialog.isWidget ? (detailsDialog.itemData.dependencies || []) : []
                delegate: Text {
                    textFormat: Text.PlainText
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    text: typeof modelData === "string" ? modelData : (modelData.id || modelData.name || "") + " " + (modelData.required || "")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.topMargin: 16
                implicitHeight: 1
                color: detailsDialog.dividerColor
            }

            // Actions.
            Flow {
                Layout.fillWidth: true
                Layout.topMargin: 12
                spacing: 8
                Controls.SettingsTextButton {
                    implicitHeight: 28
                    cornerRadius: 14
                    objectName: detailsDialog.effectiveId + "RecheckEnvironment"
                    visible: !detailsDialog.isWidget && !!page && !!page.appEnvironmentError(detailsDialog.itemData)
                    enabled: !detailsDialog.blocked && !(detailsDialog.itemData.flatpak || {}).querying
                    label: I18n.tr("Check again")
                    colors: detailsDialog.colors
                    onClicked: if (page && page.store) page.store.refresh()
                }
                Controls.SettingsTextButton {
                    readonly property bool checkingUpdates: detailsDialog.checkRequested
                        || (!!detailsDialog.itemData.busy && detailsDialog.itemData.stage === "check-update")
                        || !!(page && page.store && page.store.catalogBusy)
                    implicitHeight: 28
                    cornerRadius: 14
                    objectName: detailsDialog.effectiveId + "CheckUpdates"
                    visible: !detailsDialog.isWidget
                    loading: checkingUpdates
                    label: checkingUpdates
                        ? I18n.tr("Checking…")
                        : I18n.tr("Check for updates")
                    colors: detailsDialog.colors
                    enabled: !detailsDialog.blocked && !checkingUpdates
                        && detailsDialog.itemData.backend !== "flatpak-unavailable"
                        && (detailsDialog.itemData.backend !== "flatpak" && detailsDialog.itemData.backend !== "flatpak-ready" || !!detailsDialog.itemData.canCheckUpdates)
                    onClicked: {
                        if (page && page.store) {
                            detailsDialog.showUpToDateNotice = false;
                            upToDateTimer.stop();
                            detailsDialog.wasChecking = false;
                            detailsDialog.checkRequested = true;
                            page.store.checkUpdates(detailsDialog.effectiveId);
                            const checkingNow = !!page.store.catalogBusy
                                || (!!detailsDialog.itemData.busy && detailsDialog.itemData.stage === "check-update");
                            if (checkingNow) {
                                detailsDialog.wasChecking = true;
                            } else {
                                detailsDialog.checkRequested = false;
                            }
                        }
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    visible: !detailsDialog.isWidget && detailsDialog.showUpToDateNotice
                    text: I18n.tr("Up to date")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: 11
                    height: 28
                    verticalAlignment: Text.AlignVCenter
                }
                Controls.SettingsTextButton {
                    implicitHeight: 28
                    cornerRadius: 14
                    objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetUpdate" : "Update")
                    visible: detailsDialog.isWidget
                        ? detailsDialog.canUpdate
                        : (!!detailsDialog.itemData.installed && !!detailsDialog.itemData.managed && !!detailsDialog.itemData.updateAvailable)
                    enabled: !detailsDialog.blocked
                    label: I18n.tr("Update")
                    colors: detailsDialog.colors
                    onClicked: {
                        if (!page || !page.store) return;
                        if (detailsDialog.isWidget) page.store.updateWidget(detailsDialog.effectiveId);
                        else page.requestPlan(detailsDialog.itemData, true);
                    }
                }
                Controls.SettingsTextButton {
                    implicitHeight: 28
                    cornerRadius: 14
                    visible: detailsDialog.testMode && !!detailsDialog.itemData.catalogActive
                    objectName: detailsDialog.isWidget ? (detailsDialog.effectiveId + "WidgetSelectRelease") : ""
                    label: detailsDialog.isWidget
                        ? I18n.tr("Plugin Release: %1").arg(detailsDialog.itemData.releaseTag || I18n.tr("Latest stable release"))
                        : I18n.tr("App Release: %1").arg(detailsDialog.itemData.releaseTag || I18n.tr("Latest stable release"))
                    colors: detailsDialog.colors
                    enabled: !detailsDialog.blocked && !!(page && page.store) && !page.store.releasesBusy && !page.store.catalogBusy
                    onClicked: {
                        if (!page) return;
                        const repo = detailsDialog.itemData.repositoryPath
                            || String(detailsDialog.itemData.repository || "").replace("https://github.com/", "");
                        page.chooseRelease(detailsDialog.isWidget ? "widget" : "app",
                            detailsDialog.itemData.appId, repo, detailsDialog.itemData.releaseTag);
                    }
                }
                Text {
                    visible: !detailsDialog.isWidget && !!detailsDialog.itemData.testInstalled
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.tr("Test installation: uninstall it yourself before restoring a normal release.")
                    color: detailsDialog.secondaryTextColor
                    wrapMode: Text.Wrap
                }
                Controls.SettingsTextButton {
                    implicitHeight: 28
                    cornerRadius: 14
                    visible: detailsDialog.technicalVisible
                    label: I18n.tr("Repository")
                    colors: detailsDialog.colors
                    onClicked: {
                        if (!page || !page.store) return;
                        if (detailsDialog.isWidget) page.store.openWidgetRepository(detailsDialog.effectiveId);
                        else page.store.openRepository(detailsDialog.effectiveId);
                    }
                }
                Controls.SettingsTextButton {
                    implicitHeight: 28
                    cornerRadius: 14
                    visible: detailsDialog.technicalVisible && !detailsDialog.isWidget && !!detailsDialog.itemData.logPath
                    label: I18n.tr("View log")
                    colors: detailsDialog.colors
                    onClicked: if (page && page.store) page.store.openLog(detailsDialog.effectiveId)
                }
                Controls.SettingsTextButton {
                    implicitHeight: 28
                    cornerRadius: 14
                    visible: !detailsDialog.testMode
                    label: detailsDialog.showTechnicalDetails ? I18n.tr("Details") + " ▴" : I18n.tr("Details") + " ▾"
                    colors: detailsDialog.colors
                    onClicked: detailsDialog.showTechnicalDetails = !detailsDialog.showTechnicalDetails
                }
            }

            // Destructive / cancel action, kept apart from the rest.
            Controls.SettingsTextButton {
                implicitHeight: 28
                cornerRadius: 14
                objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetActionSecondary" : "ActionSecondary")
                Layout.topMargin: 10
                visible: !!detailsDialog.itemData.busy || (!!detailsDialog.itemData.installed && !!detailsDialog.itemData.managed)
                enabled: detailsDialog.itemData.stage !== "cancelling" && (!!detailsDialog.itemData.busy || !detailsDialog.blocked)
                loading: detailsDialog.itemData.stage === "cancelling"
                label: detailsDialog.itemData.stage === "cancelling" ? I18n.tr("Cancelling…") : detailsDialog.itemData.busy ? I18n.tr("Cancel") : I18n.tr("Uninstall")
                colors: detailsDialog.colors
                onClicked: {
                    if (!page || !page.store) return;
                    if (detailsDialog.itemData.busy) {
                        if (detailsDialog.isWidget) page.store.cancelWidget(detailsDialog.effectiveId);
                        else page.store.cancel(detailsDialog.effectiveId);
                    } else if (detailsDialog.isWidget) {
                        page.openWidgetUninstall(detailsDialog.effectiveId, detailsDialog.displayTitle);
                    } else {
                        page.openAppUninstall(detailsDialog.effectiveId, detailsDialog.itemData.name || detailsDialog.displayTitle);
                    }
                }
            }
        }
    }
}
