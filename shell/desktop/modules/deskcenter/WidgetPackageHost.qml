import QtQuick
import QtCore
import Quickshell
import qs.desktop.modules.common

// Dynamic runtime host wrapper for any installed widget package loaded from
// disk (`$XDG_DATA_HOME/kos/widgets/<id>/Widget.qml`).
//
// Under the in-process, user-audited trust model:
// - Passes a read-only `host` proxy into `Widget.qml` BEFORE
//   `Component.onCompleted` runs (when declared as `property var host: null`),
//   carrying live reactive R1 snapshots (`clock`, `media`, `weather`, `system`,
//   `activity`, `pim`), per-instance persisted `settings`, `invokeAction(...)`,
//   `hasAction(...)`, `saveSettings(...)`, `patchSettings(...)`, and runtime
//   version/visibility metadata (`sdkVersion`, `apiRevision`, `active`,
//   `visible`).
// - Also binds `widgetSize`, `appearance` (including Material `palette`),
//   `snapshot` (plus legacy `data` fallback only when Widget.qml explicitly
//   shadows `Item.data`), `lastActionResult`, and optional `actionRequested`.
Item {
    id: root

    property string packageId: ""
    property string instanceId: ""
    property string cardId: ""
    property string packageTitle: ""
    property var legacySettingsKeys: []
    property string widgetEntry: ""
    property string settingsEntry: ""
    property string packageRevision: ""
    property string containerType: "desktop"
    property string containerOrientation: "horizontal"
    property string desktopOutput: ""
    property bool editing: false
    property bool hasSettings: false
    property bool hostActive: true
    property bool dockRevealed: true
    property var widgetSize: [1, 1]
    property var appearance: WidgetHostService.widgetAppearance
    property var lastActionResult: null
    property string errorMessage: ""
    property bool hasError: false

    property var backgroundSpec: null
    property string surfaceShape: "roundedRect"
    property bool useImplicitHeight: false
    property real surfaceOriginX: 0
    property real surfaceOriginY: 0
    readonly property Item widgetItem: root._loadedItem
    readonly property string widgetItemSource: root._loadedItem ? root._createdItemUrl : ""
    readonly property bool widgetItemInContainer: root._loadedItem !== null
        && root._loadedItem.parent === widgetContainer
    readonly property real preferredContentHeight: {
        if (!root._loadedItem) return 0
        const explicitH = root._loadedItem.popupHeight
        if (explicitH !== undefined && explicitH !== null
                && Number.isFinite(Number(explicitH)) && Number(explicitH) > 0)
            return Number(explicitH)
        return Number(root._loadedItem.implicitHeight) > 0
            ? Number(root._loadedItem.implicitHeight) : 0
    }
    readonly property int preferredPopupOpenDelayMs: {
        if (!root._loadedItem || root._loadedItem.popupOpenDelayMs === undefined || root._loadedItem.popupOpenDelayMs === null)
            return -1
        const n = Number(root._loadedItem.popupOpenDelayMs)
        return Number.isFinite(n) && n >= 0 ? Math.min(2000, Math.round(n)) : -1
    }

    // Per-instance persisted JSON configuration shared between Widget.qml and
    // optional Settings.qml. Keyed by instanceId so multiple placements of the
    // same package keep independent settings across restarts (R4).
    property var settingsData: ({})
    readonly property string _settingsKey: root.instanceId.length > 0 ? root.instanceId : root.packageId
    readonly property string _effectiveCardId: root.cardId.length > 0 ? root.cardId : root.packageId
    property var _lastCalloutEvent: ({ actionId: "", seq: 0 })
    property bool _completed: false
    property Item _loadedItem: null
    property var _loadedComponent: null
    property bool _itemShadowsData: false
    property string _loadedUrl: ""
    property string _createdItemUrl: ""
    property int _loadToken: 0
    property bool _loadPending: false
    property bool _destroyed: false
    property var _pendingComponent: null

    // One deferred load per burst of entry changes; see onWidgetEntryChanged.
    function _scheduleLoad() {
        if (root._loadPending || root._destroyed)
            return
        root._loadPending = true
        Qt.callLater(() => {
            root._loadPending = false
            if (root._destroyed)
                return
            root._loadWidget()
        })
    }

    // Legacy per-file settings kept solely for one-time migration into
    // DeskCenterConfigService (deskcenter-widgets.ini).
    Settings {
        id: legacyInstanceSettings
        location: "file://" + Quickshell.stateDir + "/widget-instance-"
            + encodeURIComponent(root._settingsKey || "unknown") + ".ini"
        category: "Settings"
        property string configJson: "{}"
    }

    function _loadSettings() {
        const stored = DeskCenterConfigService.instanceConfigFor(root._settingsKey)
        if (stored !== null) {
            root.settingsData = stored
            return
        }
        const legacy = Array.isArray(root.legacySettingsKeys) ? root.legacySettingsKeys : []
        for (let i = 0; i < legacy.length; ++i) {
            const legacyKey = String(legacy[i] ?? "")
            if (legacyKey.length === 0 || legacyKey === root._settingsKey) continue
            const migrated = DeskCenterConfigService.instanceConfigFor(legacyKey)
            if (migrated !== null) {
                DeskCenterConfigService.saveInstanceConfig(root._settingsKey, migrated)
                root.settingsData = migrated
                return
            }
        }
        try {
            const parsed = JSON.parse(legacyInstanceSettings.configJson)
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)
                    && Object.keys(parsed).length > 0) {
                DeskCenterConfigService.saveInstanceConfig(root._settingsKey, parsed)
                root.settingsData = parsed
                return
            }
        } catch (_) {}
        root.settingsData = ({})
    }

    function applySettings(next) {
        if (!DeskCenterConfigService.saveInstanceConfig(root._settingsKey, next))
            return false
        if (!root._completed)
            root.settingsData = DeskCenterConfigService.instanceConfigFor(root._settingsKey) ?? ({})
        return true
    }

    Connections {
        target: DeskCenterConfigService
        function onInstanceConfigChanged(changedId) {
            if (root._completed && changedId === root._settingsKey)
                root._loadSettings()
        }
    }

    Connections {
        target: WidgetHostService
        function onDockCalloutActionTriggered(targetCardId, actionId) {
            if (root._completed && targetCardId === root._effectiveCardId) {
                root._lastCalloutEvent = {
                    actionId: String(actionId ?? ""),
                    seq: (root._lastCalloutEvent ? Number(root._lastCalloutEvent.seq ?? 0) : 0) + 1
                }
            }
        }
    }

    function patchSettings(partial) {
        if (!partial || typeof partial !== "object" || Array.isArray(partial)) return false
        const merged = Object.assign({}, root.settingsData, partial)
        return applySettings(merged)
    }

    function dispatchAction(actionName, payload) {
        const name = String(actionName ?? "")
        let nextPayload = payload
        if (name.indexOf("desktop.") === 0 && root.desktopOutput.length > 0
                && payload && typeof payload === "object" && !Array.isArray(payload)
                && String(payload.output ?? "").length === 0)
            nextPayload = Object.assign({}, payload, { output: root.desktopOutput })
        const result = WidgetHostService.invokeAction(name, nextPayload)
        root.lastActionResult = result
        return result
    }

    readonly property var _liveData: ({
        status: "ready",
        settings: root.settingsData
    })

    // Read-only SDK host proxy passed directly into Widget.qml before
    // Component.onCompleted. Provides reactive R1 snapshots, capability
    // probing, per-instance settings, and the R11 reverse action channel.
    QtObject {
        id: hostProxy
        readonly property int sdkVersion: WidgetHostService.sdkVersion
        readonly property int apiRevision: WidgetHostService.apiRevision
        readonly property string locale: WidgetHostService.locale
        readonly property var availableSources: WidgetHostService.availableSources
        readonly property bool isPreview: false
        readonly property bool active: root.visible && root.hostActive
        readonly property bool visible: root.visible && root.hostActive
        readonly property string container: root.containerType
        readonly property string orientation: root.containerOrientation
        readonly property string packageId: root.packageId
        readonly property string cardId: root._effectiveCardId
        readonly property string instanceId: root.instanceId
        readonly property bool hasSettings: root.hasSettings && root.settingsEntry.length > 0
        readonly property bool dockRevealed: root.dockRevealed
        readonly property bool sessionLocked: WidgetHostService.sessionLocked
        readonly property bool systemSoundEnabled: WidgetHostService.systemSoundEnabled
        readonly property bool systemDoNotDisturb: WidgetHostService.systemDoNotDisturb
        readonly property bool editing: root.editing
        readonly property var clock: WidgetHostService.clock
        readonly property var media: WidgetHostService.media
        readonly property var weather: WidgetHostService.weather
        readonly property var system: WidgetHostService.system
        readonly property var activity: WidgetHostService.activity
        readonly property var pim: WidgetHostService.pim
        readonly property var pointer: WidgetHostService.pointer
        readonly property var desktop: WidgetHostService.desktopSnapshot(root.desktopOutput)
        readonly property var settings: root.settingsData
        readonly property var lastActionResult: root.lastActionResult
        readonly property var calloutEvent: root._lastCalloutEvent
        readonly property int dataFileRevision: WidgetUserDataService.revision

        function globalCenter() {
            const p = root.mapToItem(null, root.width / 2, root.height / 2)
            return { x: root.surfaceOriginX + p.x, y: root.surfaceOriginY + p.y }
        }
        function hasAction(actionName) {
            return WidgetHostService.hasAction(actionName)
        }
        function invokeAction(actionName, payload) {
            return root.dispatchAction(actionName, payload)
        }
        function saveSettings(next) {
            return root.applySettings(next)
        }
        function patchSettings(partial) {
            return root.patchSettings(partial)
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
        function openSettings() {
            return root.dispatchAction("dock.open-settings", {
                cardId: cardId,
                packageId: root.packageId,
                instanceId: root._settingsKey,
                settingsEntry: root.settingsEntry,
                revision: root.packageRevision,
                title: root.packageTitle.length > 0 ? root.packageTitle : cardId
            })
        }
    }

    Item {
        id: widgetContainer
        anchors.fill: parent
    }

    function _entryUrl() {
        const p = String(root.widgetEntry ?? "")
        if (p.length === 0) return ""
        const base = p.startsWith("file://") ? p : ("file://" + p)
        const rev = String(root.packageRevision ?? "")
        return rev.length > 0 ? (base + "?rev=" + encodeURIComponent(rev)) : base
    }

    function _destroyLoaded() {
        root._loadToken++
        root.backgroundSpec = null
        root.surfaceShape = "roundedRect"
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
        root._itemShadowsData = false
        root._createdItemUrl = ""
        root._loadedUrl = ""
    }

    function _finishCreate(component, token) {
        if (token !== root._loadToken || !component) return
        if (component.status === Component.Error) {
            if (root._pendingComponent === component)
                root._pendingComponent = null
            component.destroy()
            _destroyLoaded()
            WidgetCrashGuard.clearPending(root.packageId)
            root.errorMessage = String(component.errorString() ?? "").trim() || "QML compile error"
            root.hasError = true
            console.warn("[WidgetPackageHost] Failed to load widget", root.packageId, root.widgetEntry, root.errorMessage)
            return
        }
        if (component.status !== Component.Ready) return

        // Do NOT pass `data` unconditionally: Qt Quick Item defines `list<QtObject> data`
        // as its default child list, so setting `data` on a widget that did not shadow it
        // silently removes all its visual children.
        const baseProps = {
            width: widgetContainer.width,
            snapshot: root._liveData,
            widgetSize: root.widgetSize,
            appearance: root.appearance,
            host: hostProxy,
            lastActionResult: root.lastActionResult
        }
        if (!root.useImplicitHeight)
            baseProps.height = widgetContainer.height
        let item = component.createObject(widgetContainer, baseProps)
        if (!item) {
            const err = String(component.errorString() ?? "").trim()
            if (err.indexOf("Required property data") >= 0) {
                item = component.createObject(widgetContainer, Object.assign({}, baseProps, {
                    data: root._liveData
                }))
            }
        }
        if (!item) {
            if (root._pendingComponent === component)
                root._pendingComponent = null
            component.destroy()
            _destroyLoaded()
            WidgetCrashGuard.clearPending(root.packageId)
            root.errorMessage = String(component.errorString() ?? "").trim() || "Failed to instantiate Widget.qml"
            root.hasError = true
            console.warn("[WidgetPackageHost] Failed to instantiate widget", root.packageId, root.widgetEntry, root.errorMessage)
            return
        }

        item.width = Qt.binding(() => widgetContainer.width)
        item.height = Qt.binding(() => root.useImplicitHeight
            ? (root.preferredContentHeight > 0 ? root.preferredContentHeight : widgetContainer.height)
            : widgetContainer.height)
        const shadowsData = Object.prototype.toString.call(item.data) !== "[object QML List]"
        if (shadowsData) item.data = root._liveData
        if (item.actionRequested !== undefined && typeof item.actionRequested.connect === "function")
            item.actionRequested.connect(root.dispatchAction)

        // Swap, do not blank: adopt the new instance first and only then retire
        // the previous one, so `_loadedItem` never dips to null mid-switch. A
        // popup that loses its item reports `preferredContentHeight === 0` and
        // collapses to the 160px empty fallback, which is exactly the "popup is
        // there but shows nothing" frame a card switch used to produce.
        const previousItem = root._loadedItem
        const previousComponent = root._loadedComponent
        // Record the revision-qualified URL only once this load has produced an item.
        root._createdItemUrl = root._loadedUrl
        root._itemShadowsData = shadowsData
        root._loadedItem = item
        root._loadedComponent = component
        if (root._pendingComponent === component)
            root._pendingComponent = null
        root.backgroundSpec = Qt.binding(() => item && item.backgroundSpec !== undefined ? item.backgroundSpec : null)
        root.surfaceShape = Qt.binding(() => {
            if (!item || item.surfaceShape === undefined || item.surfaceShape === null)
                return "roundedRect"
            const s = String(item.surfaceShape).trim()
            return s.length > 0 ? s : "roundedRect"
        })
        if (previousItem)
            previousItem.destroy()
        if (previousComponent)
            previousComponent.destroy()
        root.hasError = false
        root.errorMessage = ""
        WidgetCrashGuard.finishLoad(root.packageId)
    }

    function _loadWidget() {
        if (!root._completed) return
        const url = _entryUrl()
        if (url.length === 0) {
            _destroyLoaded()
            root.hasError = false
            root.errorMessage = ""
            return
        }
        if (WidgetCrashGuard.isBlocked(root.packageId, root.packageRevision)) {
            _destroyLoaded()
            root.hasError = true
            root.errorMessage = "Paused after previous crash"
            return
        }
        if (url === root._loadedUrl && (root._loadedItem || root.hasError))
            return

        // Keep the current instance alive while the replacement compiles. It is
        // retired in _finishCreate, once the new item exists. A superseded load
        // only drops its own component; the item on screen is untouched.
        const token = ++root._loadToken
        if (root._pendingComponent) {
            root._pendingComponent.destroy()
            root._pendingComponent = null
        }
        root._loadedUrl = url
        root.hasError = false
        root.errorMessage = ""

        WidgetCrashGuard.beginLoad(root.packageId, root.packageRevision)
        const component = Qt.createComponent(url)
        root._pendingComponent = component
        if (component.status === Component.Loading) {
            component.statusChanged.connect(() => {
                if (token === root._loadToken)
                    root._finishCreate(component, token)
                else if (root._pendingComponent !== component)
                    component.destroy()
            })
        } else {
            _finishCreate(component, token)
        }
    }

    on_SettingsKeyChanged: if (root._completed) _loadSettings()
    // A package switch rewrites packageId, instanceId, widgetEntry and
    // packageRevision. Driving _loadWidget() straight from those change signals
    // loaded the entry twice per switch: once with the new entry and the *old*
    // revision, then again with the new revision. Each load destroys the item
    // first, so in between `preferredContentHeight` drops to 0 and a popup
    // collapses to its 160px empty fallback for a frame before the real content
    // arrives. Coalesce the signals into a single load that runs once every
    // related property has settled, and include packageId so a switch between
    // two packages that resolve to the same entry URL cannot keep a stale item.
    onWidgetEntryChanged: _scheduleLoad()
    onPackageRevisionChanged: _scheduleLoad()
    onPackageIdChanged: _scheduleLoad()
    on_LiveDataChanged: {
        if (!root._loadedItem) return
        if ("snapshot" in root._loadedItem) root._loadedItem.snapshot = root._liveData
        if (root._itemShadowsData) root._loadedItem.data = root._liveData
    }
    onWidgetSizeChanged: {
        if (root._loadedItem && ("widgetSize" in root._loadedItem))
            root._loadedItem.widgetSize = root.widgetSize
    }
    onAppearanceChanged: {
        if (root._loadedItem && ("appearance" in root._loadedItem))
            root._loadedItem.appearance = root.appearance
    }
    onLastActionResultChanged: {
        if (root._loadedItem && ("lastActionResult" in root._loadedItem))
            root._loadedItem.lastActionResult = root.lastActionResult
    }

    Component.onCompleted: {
        _loadSettings()
        _completed = true
        _loadWidget()
    }
    Connections {
        target: WidgetCrashGuard
        function onRevisionChanged() {
            if (root.hasError && !WidgetCrashGuard.isBlocked(root.packageId, root.packageRevision))
                root._loadWidget()
        }
    }
    Component.onDestruction: {
        root._destroyed = true
        _destroyLoaded()
    }

    // Fallback hint if a widget package's Widget.qml fails to compile/load.
    Item {
        anchors.fill: parent
        clip: true
        visible: root.hasError
        Text {
            anchors.centerIn: parent
            width: Math.max(1, parent.width - 20)
            text: root.packageId + "\n" + (root.errorMessage || "QML load error")
            color: root.appearance?.foreground ?? "#ffffff"
            font.pixelSize: AppearanceTokens.typography.px(11)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 6
            elide: Text.ElideRight
        }
    }
}
