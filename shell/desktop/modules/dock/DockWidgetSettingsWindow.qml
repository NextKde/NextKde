import QtQuick
import QtQuick.Controls as Controls
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import "../../../shared/qml/i18n"

// Focusable modal settings sheet for Dock widget packages declaring `Settings.qml`.
// Hosted over KosFloatPanel so TextField/SpinBox keyboard focus and Escape
// handling work natively while keeping DeskCenterConfigService synced live.
KosFloatPanel {
    id: root

    property string cardId: ""
    property string packageId: ""
    property string instanceId: ""
    property string settingsEntry: ""
    property string packageRevision: ""
    property string windowTitle: ""

    property var _liveSettings: ({})
    property var _loadedItem: null
    property var _loadedComponent: null
    property string _loadedUrl: ""
    property bool _openAfterDestroy: false

    modal: true
    backdropMode: "dim"
    dismissOnBackdrop: true
    contentPadding: 0
    radius: 24
    materialTone: "auto"
    onBackdropClicked: root.close()

    readonly property var effectiveAppearance: {
        const base = WidgetHostService.widgetAppearance
        return Object.assign({}, base, {
            isDark: root.finalGlassIsDark,
            foreground: root.contentForegroundColor,
            palette: AppearanceTokens.isMaterial ? (base.palette ?? ({})) : ({})
        })
    }

    function openFor(req) {
        if (!req || typeof req !== "object") return
        cardId = String(req.cardId ?? "")
        packageId = String(req.packageId ?? cardId)
        instanceId = String(req.instanceId ?? ("dock:" + cardId))
        settingsEntry = String(req.settingsEntry ?? "")
        packageRevision = String(req.revision ?? "")
        windowTitle = String(req.title ?? cardId)
        _loadSettingsData()
        _loadComponent()
        open()
    }

    function _loadSettingsData() {
        const stored = DeskCenterConfigService.instanceConfigFor(root.instanceId)
        root._liveSettings = stored !== null ? stored : ({})
        if (root._loadedItem && ("settings" in root._loadedItem))
            root._loadedItem.settings = root._liveSettings
    }

    function _destroyLoaded() {
        if (root._loadedItem) {
            root._loadedItem.destroy()
            root._loadedItem = null
        }
        if (root._loadedComponent) {
            root._loadedComponent.destroy()
            root._loadedComponent = null
        }
        root._loadedUrl = ""
    }

    function _finishCreate(comp) {
        if (!comp) return
        if (comp.status === Component.Error) {
            console.warn("[DockWidgetSettingsWindow] Failed to compile Settings.qml:", comp.errorString())
            comp.destroy()
            return
        }
        if (comp.status !== Component.Ready) return

        const item = comp.createObject(settingsSlot, {
            width: settingsSlot.width,
            settings: root._liveSettings,
            appearance: root.effectiveAppearance
        })
        if (!item) {
            console.warn("[DockWidgetSettingsWindow] Failed to instantiate Settings.qml:", comp.errorString())
            comp.destroy()
            return
        }
        if ("host" in item)
            item.host = settingsHostProxy
        if ("settings" in item)
            item.settings = root._liveSettings
        if ("appearance" in item)
            item.appearance = Qt.binding(() => root.effectiveAppearance)
        item.width = Qt.binding(() => settingsSlot.width)
        item.height = Qt.binding(() => item && item.implicitHeight > 0 ? item.implicitHeight : flick.height)

        if (item.apply !== undefined && typeof item.apply.connect === "function") {
            item.apply.connect(next => {
                DeskCenterConfigService.saveInstanceConfig(root.instanceId, next)
                root._loadSettingsData()
            })
        }

        root._loadedItem = item
        root._loadedComponent = comp
        flick.contentY = 0
    }

    function _loadComponent() {
        if (root.settingsEntry.length === 0) {
            _destroyLoaded()
            return
        }
        const base = root.settingsEntry.startsWith("file://")
            ? root.settingsEntry : ("file://" + root.settingsEntry)
        const url = root.packageRevision.length > 0
            ? (base + "?rev=" + encodeURIComponent(root.packageRevision)) : base
        if (url === root._loadedUrl && root._loadedItem)
            return
        _destroyLoaded()
        root._loadedUrl = url
        const comp = Qt.createComponent(url)
        if (comp.status === Component.Loading) {
            comp.statusChanged.connect(() => root._finishCreate(comp))
        } else {
            _finishCreate(comp)
        }
    }

    Connections {
        target: DeskCenterConfigService
        function onInstanceConfigChanged(changedId) {
            if (changedId === root.instanceId)
                root._loadSettingsData()
        }
    }

    onAboutToHide: {
        // Defer item cleanup slightly until close animation completes if invisible
    }

    onVisibleChanged: {
        if (!visible && !requestedOpen)
            _destroyLoaded()
    }

    QtObject {
        id: settingsHostProxy
        readonly property int sdkVersion: WidgetHostService.sdkVersion
        readonly property int apiRevision: WidgetHostService.apiRevision
        readonly property string locale: WidgetHostService.locale
        readonly property string cardId: root.cardId
        readonly property string packageId: root.packageId
        readonly property string instanceId: root.instanceId
        readonly property var settings: root._liveSettings
        readonly property int dataFileRevision: WidgetUserDataService.revision

        function hasAction(actionName) {
            return WidgetHostService.hasAction(actionName)
        }
        function invokeAction(actionName, payload) {
            return WidgetHostService.invokeAction(actionName, payload)
        }
        function saveSettings(next) {
            const ok = DeskCenterConfigService.saveInstanceConfig(root.instanceId, next)
            if (ok) root._loadSettingsData()
            return ok
        }
        function patchSettings(partial) {
            if (!partial || typeof partial !== "object" || Array.isArray(partial)) return false
            return saveSettings(Object.assign({}, root._liveSettings, partial))
        }
        function dataFilePath(fileName) {
            return WidgetUserDataService.filePath(cardId, fileName)
        }
        function readDataFile(fileName) {
            return WidgetUserDataService.readText(cardId, fileName)
        }
        function reloadDataFile(fileName) {
            return WidgetUserDataService.reloadFile(cardId, fileName)
        }
        function writeDataFile(fileName, content) {
            return WidgetUserDataService.writeText(cardId, fileName, content)
        }
        function closeSettings() {
            root.close()
        }
    }

    Item {
        id: windowBody
        width: Math.min(540, Math.max(360, root.width - 48))
        height: Math.min(620, Math.max(320, root.height - 64))
        focus: true
        Keys.onEscapePressed: root.close()

        // Header bar
        Item {
            id: header
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: 50

            Text {
                anchors {
                    left: parent.left
                    leftMargin: 20
                    right: closePill.left
                    rightMargin: 12
                    verticalCenter: parent.verticalCenter
                }
                text: (root.windowTitle.length > 0 ? root.windowTitle : root.cardId)
                    + (String(WidgetHostService.locale).toLowerCase().startsWith("zh") ? " · 设置" : " · Settings")
                color: root.contentForegroundColor
                elide: Text.ElideRight
                font { pixelSize: 16; weight: Font.Bold }
            }

            Rectangle {
                id: closePill
                anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                width: 28
                height: 28
                radius: 14
                color: closeArea.containsMouse
                    ? Qt.rgba(root.contentForegroundColor.r, root.contentForegroundColor.g, root.contentForegroundColor.b, 0.18)
                    : root.contentControlFill

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: root.contentForegroundColor
                    font { pixelSize: 16; weight: Font.Bold }
                }

                MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.close()
                }
            }
        }

        Rectangle {
            id: divider
            anchors { left: parent.left; right: parent.right; top: header.bottom; leftMargin: 16; rightMargin: 16 }
            height: 1
            color: root.contentControlBorder
        }

        Flickable {
            id: flick
            anchors {
                left: parent.left
                right: parent.right
                top: divider.bottom
                bottom: parent.bottom
                margins: 16
                topMargin: 12
            }
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: Math.max(height, settingsSlot.height)
            Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

            Item {
                id: settingsSlot
                width: flick.width
                height: root._loadedItem ? Math.max(1, root._loadedItem.height) : flick.height
            }
        }
    }
}
