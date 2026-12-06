import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import "../../../shared/qml/i18n"

// Native top-level desktop settings window for Dock widget packages declaring `Settings.qml`.
// Hosted inside Quickshell FloatingWindow so the compositor provides real window
// chrome (titlebar, drag, minimize/maximize/close) without a fullscreen modal dim.
FloatingWindow {
    id: root

    property var targetScreen: null
    property string cardId: ""
    property string packageId: ""
    property string instanceId: ""
    property string settingsEntry: ""
    property string packageRevision: ""
    property string windowTitle: ""

    property var _liveSettings: ({})
    property var _loadedItem: null
    property var _loadedComponent: null
    property var _pendingComponent: null
    property string _loadedUrl: ""
    property int _loadToken: 0
    property bool _pendingRaise: false
    property string _registeredPresentationTitle: ""

    readonly property bool isDarkWindow: AppearanceTokens.resolvedAppearanceIsDark
    readonly property color fgColor: isDarkWindow ? "#f4f6fb" : "#151821"
    readonly property color bgColor: AppearanceTokens.isMaterial
        ? AppearanceTokens.colors.surfaceContainer
        : (isDarkWindow ? "#1c1e24" : "#f5f6f8")

    visible: false
    screen: root.targetScreen ? root.targetScreen : ScreenLifecycle.activeScreen
    title: (root.windowTitle.length > 0 ? root.windowTitle : (root.cardId.length > 0 ? root.cardId : "Widget"))
        + (String(WidgetHostService.locale).toLowerCase().startsWith("zh") ? " · 设置" : " · Settings")
    implicitWidth: 560
    implicitHeight: 660
    color: root.bgColor

    readonly property var effectiveAppearance: {
        const base = WidgetHostService.widgetAppearance
        return Object.assign({}, base, {
            isDark: root.isDarkWindow,
            foreground: root.fgColor,
            palette: AppearanceTokens.isMaterial ? (base.palette ?? ({})) : ({})
        })
    }

    // Never call QWindow::requestActivate here: Qt6 Wayland requests an
    // xdg_activation_v1 token for org.quickshell on every call, triggering
    // KWin's StartupFeedback cursor bounce even though this FloatingWindow is
    // already in-process. Raise/focus through WindowService -> window-bridge.js.
    function _findOwnWindowRecord() {
        if (typeof WindowService === "undefined" || !WindowService || !WindowService.records)
            return null
        const records = WindowService.records
        const targetTitle = String(root.title || "")
        for (let i = 0; i < records.length; i++) {
            const rec = records[i]
            if (!rec) continue
            const cls = String(rec.resourceClass || rec.identity?.rawAppId || "").toLowerCase()
            if ((cls === "org.quickshell" || cls === "quickshell")
                    && String(rec.title || "") === targetTitle)
                return rec
        }
        return null
    }

    function _tryActivateViaCompositor() {
        const rec = _findOwnWindowRecord()
        if (!rec) return false
        root._pendingRaise = false
        _raiseExpireTimer.stop()
        if (!rec.toplevel || !rec.toplevel.activated || rec.toplevel.minimized)
            WindowService.activateWindow(rec.windowId)
        return true
    }

    function _syncShellWindowPresentation() {
        if (typeof WindowService === "undefined" || !WindowService
                || typeof WindowService.registerShellWindowPresentation !== "function")
            return
        const nextTitle = root.visible ? String(root.title || "").trim() : ""
        if (root._registeredPresentationTitle.length > 0
                && root._registeredPresentationTitle !== nextTitle) {
            WindowService.registerShellWindowPresentation(root._registeredPresentationTitle, null)
            root._registeredPresentationTitle = ""
        }
        if (nextTitle.length > 0) {
            WindowService.registerShellWindowPresentation(nextTitle, {
                iconAppId: "kos-settings",
                iconName: "preferences-system",
                displayName: nextTitle,
                hasDesktopEntry: false
            })
            root._registeredPresentationTitle = nextTitle
        }
    }

    Timer {
        id: _raiseExpireTimer
        interval: 1500
        repeat: false
        onTriggered: root._pendingRaise = false
    }

    function openFor(req) {
        if (!req || typeof req !== "object") return
        const entry = String(req.settingsEntry ?? "").trim()
        if (entry.length === 0) return
        if (!root.visible || !root.backingWindowVisible)
            root.visible = false
        cardId = String(req.cardId ?? "")
        packageId = String(req.packageId ?? cardId)
        instanceId = String(req.instanceId ?? ("dock:" + cardId))
        settingsEntry = entry
        packageRevision = String(req.revision ?? "")
        windowTitle = String(req.title ?? cardId)
        _loadSettingsData()
        _loadComponent()
        root.visible = true
        root._syncShellWindowPresentation()
        if (root.minimized)
            root.minimized = false
        root._pendingRaise = true
        _raiseExpireTimer.restart()
        root._tryActivateViaCompositor()
        Qt.callLater(() => {
            if (root.visible)
                windowBody.forceActiveFocus()
        })
    }

    function close() {
        root.visible = false
    }

    function _loadSettingsData() {
        const stored = DeskCenterConfigService.instanceConfigFor(root.instanceId)
        root._liveSettings = stored !== null ? stored : ({})
        if (root._loadedItem && ("settings" in root._loadedItem))
            root._loadedItem.settings = root._liveSettings
    }

    function _destroyLoaded() {
        root._loadToken++
        if (root._pendingComponent) {
            root._pendingComponent.destroy()
            root._pendingComponent = null
        }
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

    function _finishCreate(comp, token) {
        if (token !== root._loadToken || !comp) {
            if (comp && comp !== root._pendingComponent && comp !== root._loadedComponent)
                comp.destroy()
            return
        }
        if (comp.status === Component.Error) {
            console.warn("[DockWidgetSettingsWindow] Failed to compile Settings.qml:", comp.errorString())
            if (root._pendingComponent === comp)
                root._pendingComponent = null
            comp.destroy()
            return
        }
        if (comp.status !== Component.Ready) return

        if (root._pendingComponent === comp)
            root._pendingComponent = null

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
        const token = ++root._loadToken
        root._loadedUrl = url
        const comp = Qt.createComponent(url)
        root._pendingComponent = comp
        if (comp.status === Component.Loading) {
            comp.statusChanged.connect(() => {
                if (token === root._loadToken)
                    root._finishCreate(comp, token)
                else if (root._pendingComponent !== comp)
                    comp.destroy()
            })
        } else {
            _finishCreate(comp, token)
        }
    }

    Connections {
        target: DeskCenterConfigService
        function onInstanceConfigChanged(changedId) {
            if (changedId === root.instanceId)
                root._loadSettingsData()
        }
    }

    Connections {
        target: WindowService
        function onRevisionChanged() {
            if (root._pendingRaise && root.visible)
                root._tryActivateViaCompositor()
        }
    }

    onTitleChanged: root._syncShellWindowPresentation()

    onClosed: {
        // Quickshell 0.3.1 ProxyFloatingWindow keeps its internal bWantsVisible
        // flag set to true after compositor-initiated closes (titlebar X / Alt+F4),
        // causing later `visible = true` writes to short-circuit as no-ops until
        // `visible = false` is explicitly written.
        root._pendingRaise = false
        _raiseExpireTimer.stop()
        root.visible = false
        root._syncShellWindowPresentation()
        _destroyLoaded()
    }

    onVisibleChanged: {
        root._syncShellWindowPresentation()
        if (visible) {
            Qt.callLater(() => {
                if (root.visible)
                    windowBody.forceActiveFocus()
            })
        } else {
            root._pendingRaise = false
            _raiseExpireTimer.stop()
            _destroyLoaded()
        }
    }

    Component.onDestruction: {
        if (typeof WindowService !== "undefined" && WindowService
                && typeof WindowService.registerShellWindowPresentation === "function"
                && root._registeredPresentationTitle.length > 0) {
            WindowService.registerShellWindowPresentation(root._registeredPresentationTitle, null)
            root._registeredPresentationTitle = ""
        }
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
        readonly property bool systemSoundEnabled: WidgetHostService.systemSoundEnabled
        readonly property bool systemDoNotDisturb: WidgetHostService.systemDoNotDisturb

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
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.close()

        Flickable {
            id: flick
            anchors {
                fill: parent
                margins: 18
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
