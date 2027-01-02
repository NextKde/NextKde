import QtQuick
import "../../../shared/qml/foundation" as Foundation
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
    readonly property bool hasOperationResult: !!itemData.code && itemData.code !== "EXTERNALLY_MANAGED"
    readonly property string validationReason: isWidget ? itemData.invalidReason || "" : ""
    readonly property bool blocked: !!(page && page.store && page.store.anyBusy)
    readonly property bool testMode: !!itemData.testPackage
    readonly property string repositoryUrl: itemData.repository || ""
    readonly property bool canUpdate: !!itemData.installed && !!itemData.managed
        && (itemData.testPackage ? itemData.canCheckUpdates : itemData.updateAvailable)
    readonly property bool canInstall: isWidget && !itemData.installed && itemData.available !== false
        && itemData.catalogApproved !== false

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
            : canUpdate ? (itemData.testPackage ? I18n.tr("Try upgrade") : I18n.tr("Update"))
            : itemData.installed ? I18n.tr("Open") : itemData.testPackage ? I18n.tr("Try install") : I18n.tr("Install"))
    readonly property bool actionEnabled: isWidget
        ? (!blocked && (canUpdate || canInstall))
        : (!blocked && !!itemData.statusKnown && (itemData.installed ? (canUpdate || itemData.canOpen !== false) : itemData.available !== false && itemData.catalogApproved !== false))
    readonly property bool actionAvailable: isWidget
        ? (!blocked && !!(page && page.store) && !page.store.hasActiveMutation && (canUpdate || canInstall))
        : (!blocked && !!(page && page.store) && !page.store.hasActiveMutation && !!itemData.statusKnown && (itemData.installed ? (canUpdate || itemData.canOpen !== false) : itemData.available !== false && itemData.catalogApproved !== false))

    objectName: effectiveId + (isWidget ? "WidgetDetailsDialog" : "DetailsDialog")
    width: Math.min(520, parent ? parent.width - 32 : 520)
    implicitHeight: header.implicitHeight + topPadding + detailsContent.childrenRect.height + 40
        + bottomPadding
    height: Math.min(implicitHeight, parent ? parent.height - 32 : implicitHeight)
    padding: 0
    topPadding: 0
    bottomPadding: 0
    spacing: 0
    title: I18n.tr("%1: %2").arg(displayTitle).arg(I18n.tr("Details"))
    header: Item {}

    onOpened: {
        if (!page || targetId) return;
        const ids = isWidget ? page.widgetIds : page.appIds;
        if (ids && ids.length) targetId = ids[0];
    }

    Connections {
        target: page
        function onVisibleChanged() {
            if (page && !page.visible) detailsDialog.close();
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
                        font.pixelSize: Foundation.AppTheme.px(17)
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: detailsDialog.displayDescription
                        color: detailsDialog.secondaryTextColor
                        font.pixelSize: Foundation.AppTheme.px(12)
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
                                font.pixelSize: Foundation.AppTheme.px(11)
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
                font.pixelSize: Foundation.AppTheme.px(10)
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
                font.pixelSize: Foundation.AppTheme.px(12)
                lineHeight: 1.15
                wrapMode: Text.Wrap
            }
            Text {
                textFormat: Text.PlainText
                objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetVersion" : "Version")
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: !!detailsDialog.itemData.version || !!detailsDialog.itemData.latestVersion || !!detailsDialog.itemData.catalogVersion
                text: detailsDialog.itemData.localImport
                    ? I18n.tr("Installed version: %1").arg(detailsDialog.itemData.version || I18n.tr("Not checked"))
                    : I18n.tr("Installed: %1 · Latest: %2")
                    .arg(detailsDialog.itemData.version || I18n.tr("Not installed"))
                    .arg(detailsDialog.itemData.latestVersion || detailsDialog.itemData.catalogVersion || I18n.tr("Not checked"))
                color: detailsDialog.secondaryTextColor
                font.pixelSize: Foundation.AppTheme.px(11)
                wrapMode: Text.Wrap
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 12
                visible: detailsDialog.repositoryUrl.startsWith("https://github.com/")
                    && detailsDialog.repositoryUrl.length > "https://github.com/".length
                spacing: 4

                Text {
                    textFormat: Text.PlainText
                    text: I18n.tr("GitHub repository")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: Foundation.AppTheme.px(11)
                }
                Basic.Button {
                    id: repositoryLink
                    objectName: detailsDialog.effectiveId + "RepositoryLink"
                    Layout.maximumWidth: detailsContent.width
                    Layout.minimumWidth: 0
                    text: detailsDialog.repositoryUrl
                    padding: 0
                    background: null
                    Accessible.role: Accessible.Link
                    Accessible.name: I18n.tr("GitHub repository") + " " + text
                    onClicked: {
                        if (!page || !page.store) return;
                        if (detailsDialog.isWidget) page.store.openWidgetRepository(detailsDialog.effectiveId);
                        else page.store.openRepository(detailsDialog.effectiveId);
                    }
                    contentItem: Text {
                        textFormat: Text.PlainText
                        text: repositoryLink.text
                        color: detailsDialog.accentColor
                        font.pixelSize: Foundation.AppTheme.px(12)
                        font.underline: true
                        font.weight: repositoryLink.visualFocus ? Font.DemiBold : Font.Normal
                        wrapMode: Text.Wrap
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: !detailsDialog.isWidget && detailsDialog.testMode
                    && (!!detailsDialog.itemData.lastChecked || detailsDialog.itemData.backend === "flatpak"
                        || detailsDialog.itemData.format === "native-bundle")
                spacing: 4
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    visible: !!detailsDialog.itemData.lastChecked
                    text: I18n.tr("Last checked: %1").arg(detailsDialog.itemData.lastChecked || "")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: Foundation.AppTheme.px(11)
                    wrapMode: Text.Wrap
                }

                Text {
                    visible: detailsDialog.itemData.format === "native-bundle"
                    objectName: "nativePackageInfo"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.tr("Prebuilt Linux app · %1 · glibc 2.34+ · Qt 6.8+")
                        .arg(detailsDialog.itemData.architecture || (detailsDialog.itemData.receipt || {}).arch || "—")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: Foundation.AppTheme.px(12)
                    wrapMode: Text.Wrap
                }
                // Flatpak provenance for developer test packages.
                Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    Layout.topMargin: 8
                    visible: detailsDialog.itemData.backend === "flatpak"
                    text: I18n.tr("SOURCE")
                    color: detailsDialog.secondaryTextColor
                    font.pixelSize: Foundation.AppTheme.px(10)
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
                    font.pixelSize: Foundation.AppTheme.px(12)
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
                    font.pixelSize: Foundation.AppTheme.px(11)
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
                font.pixelSize: Foundation.AppTheme.px(10)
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
                font.pixelSize: Foundation.AppTheme.px(11)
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
                    font.pixelSize: Foundation.AppTheme.px(10)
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
                    font.pixelSize: Foundation.AppTheme.px(11)
                    wrapMode: Text.Wrap
                }
            }

            // Error block.
            Text {
                textFormat: Text.PlainText
                objectName: detailsDialog.effectiveId + (detailsDialog.isWidget ? "WidgetError" : "Error")
                Layout.fillWidth: true
                Layout.topMargin: detailsDialog.isWidget ? 12 : 14
                visible: text.length > 0
                text: page
                    ? (detailsDialog.hasOperationResult
                        ? page.appFailureText(detailsDialog.itemData)
                        : detailsDialog.validationReason
                        ? I18n.tr("The installed plugin failed validation.")
                        : (!detailsDialog.isWidget && page.store && page.store.catalogError)
                        ? page.catalogMessage(page.store.catalogError)
                        : "")
                    : ""
                color: detailsDialog.errorColor
                font.pixelSize: Foundation.AppTheme.px(12)
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }

            // Plugins keep no log to open, so the reason stands here. It is
            // English and meant for the plugin's author.
            Text {
                textFormat: Text.PlainText
                objectName: detailsDialog.effectiveId + "WidgetErrorDetail"
                Layout.fillWidth: true
                visible: text.length > 0
                text: {
                    const item = detailsDialog.itemData;
                    if (!detailsDialog.hasOperationResult) return detailsDialog.validationReason;
                    if (!detailsDialog.isWidget || item.code === "CANCELLED" || item.message === detailsDialog.validationReason)
                        return "";
                    return item.message || "";
                }
                color: detailsDialog.secondaryTextColor
                font.pixelSize: Foundation.AppTheme.px(11)
                wrapMode: Text.Wrap
            }

            Text {
                objectName: detailsDialog.effectiveId + "WidgetValidationError"
                Layout.fillWidth: true
                Layout.topMargin: 8
                visible: detailsDialog.hasOperationResult && detailsDialog.validationReason.length > 0
                textFormat: Text.PlainText
                text: I18n.tr("The installed plugin failed validation.") + "\n" + detailsDialog.validationReason
                color: detailsDialog.errorColor
                font.pixelSize: Foundation.AppTheme.px(12)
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
                font.pixelSize: Foundation.AppTheme.px(10)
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
                    font.pixelSize: Foundation.AppTheme.px(11)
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
                visible: !detailsDialog.isWidget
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
                    visible: !detailsDialog.isWidget && !!detailsDialog.itemData.logPath
                        && (detailsDialog.testMode || !!detailsDialog.itemData.code)
                    label: I18n.tr("View log")
                    colors: detailsDialog.colors
                    onClicked: if (page && page.store) page.store.openLog(detailsDialog.effectiveId)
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
