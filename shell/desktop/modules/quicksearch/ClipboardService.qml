pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.desktop.modules.platform
import "ClipboardHistory.mjs" as ClipboardHistory

// Presentation adapter for the platform-owned clipboard history. cliphist is
// supervised by kos-platform, while QuickSearch only keeps the parsed model.
QtObject {
    id: service

    readonly property string configDir: Quickshell.stateDir + "/clipboard"
    readonly property string configPath: configDir + "/config.json"
    property bool watchImages: true
    property int maxItems: 200
    // Kill switch for the click-to-paste half: with it off every activation
    // degrades to plain "copy", which isolates a broken paste to either the
    // clipboard write or the key injection.
    property bool pasteEnabled: true

    property var entries: []
    property bool historyTruncated: false
    property int revision: 0
    // False when the platform reports cliphist/wl-paste missing, so the panel
    // can say why it is empty instead of claiming there is no history.
    property bool historyAvailable: true
    property var _listProcess: null

    function setWatchImages(enabled) {
        if (service.watchImages === enabled)
            return
        service.watchImages = enabled
        _syncWatchImages()
        service.scheduleSave()
    }

    function setMaxItems(count) {
        const clamped = Math.max(20, Math.min(1000, count))
        if (service.maxItems === clamped)
            return
        service.maxItems = clamped
        service.scheduleSave()
        service.refresh()
    }

    property Timer _saveTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: service._save()
    }
    function scheduleSave() { _saveTimer.restart() }

    function _save() {
        const json = JSON.stringify({
            watchImages: service.watchImages,
            maxItems: service.maxItems,
        }, null, 2)
        JsonConfigStore.writePath(configPath, json)
    }

    function _syncWatchImages() {
        PlatformClient.request("clipboard.history.watch-images",
            { enabled: service.watchImages }, function(response) {
            if (!response?.ok)
                console.warn("[Clipboard] image history watcher unavailable: "
                    + (response?.error?.message || "platform unavailable"))
        })
    }

    function load() {
        JsonConfigStore.readPath(configPath, function(data, exists) {
            if (exists && data) {
                try {
                    const saved = JSON.parse(data)
                    if (typeof saved.watchImages === "boolean")
                        service.watchImages = saved.watchImages
                    if (typeof saved.maxItems === "number" && saved.maxItems > 0)
                        service.maxItems = saved.maxItems
                } catch (e) {
                    console.warn("[Clipboard] load config parse error: " + e)
                }
            }
            service._syncWatchImages()
        })
    }

    function refresh() {
        if (_listProcess)
            return

        _listProcess = true
        PlatformClient.request("clipboard.history.list", {}, function(response) {
            _listProcess = null
            const unavailable = response?.error?.code === "command-unavailable"
            service.historyAvailable = !unavailable
            if (response?.ok)
                service._readList(response.result?.stdout ?? "")
            else if (!unavailable)
                console.warn("[Clipboard] cliphist list failed: "
                    + (response?.error?.message || "platform unavailable"))
        })
    }

    // ================================================================ pinned
    // A pin is a copy the platform keeps on its own, so history rotation can
    // never take it away. The panel only mirrors that store.
    property var pinned: []
    property int pinnedRevision: 0
    readonly property int pinnedCount: pinned.length
    property bool _pinnedInFlight: false

    function refreshPinned() {
        if (service._pinnedInFlight)
            return
        service._pinnedInFlight = true
        PlatformClient.request("clipboard.pinned.list", {}, function(response) {
            service._pinnedInFlight = false
            if (response?.ok) {
                service.pinned = response.result?.items ?? []
                service.pinnedRevision += 1
            } else {
                console.warn("[Clipboard] pinned list failed: "
                    + (response?.error?.message || "platform unavailable"))
            }
        })
    }

    function pinEntry(selectionRecord, preview) {
        if (!selectionRecord)
            return
        PlatformClient.request("clipboard.pinned.add",
            { record: String(selectionRecord), preview: String(preview ?? "") },
            function(response) {
            if (response?.ok)
                service.refreshPinned()
            else
                console.warn("[Clipboard] pin failed: "
                    + (response?.error?.message || "platform unavailable"))
        })
    }

    // Unpinning is what frees the pinned payload and its preview file, so this
    // is the call that keeps the state directory from accumulating entries the
    // user has already dropped.
    function unpinById(pinId) {
        if (!pinId)
            return
        PlatformClient.request("clipboard.pinned.remove", { pinId: String(pinId) },
            function(response) {
            if (response?.ok) {
                service.refreshPinned()
                service.thumbnailRevision += 1
            } else {
                console.warn("[Clipboard] unpin failed: "
                    + (response?.error?.message || "platform unavailable"))
            }
        })
    }

    // record -> the id a pin of its content has.
    property var _contentIds: ({})

    // cliphist ids rotate with the history, so a pinned entry is recognised by
    // its content. The preview text alone does not do: full-screen screenshots
    // often share theirs, as do long texts with the same beginning. Only the
    // entries that look like a pin are worth asking the platform about.
    function pinIdFor(entry) {
        if (!entry || !service.pinned.some(item => item.preview === entry.preview
                                                  && item.isImage === entry.isImage))
            return ""
        const contentId = service._contentIds[entry.record]
        if (contentId === undefined)
            service._want("clipboard.pinned.id", entry.record)
        return service.pinned.some(item => item.pinId === contentId) ? contentId : ""
    }

    // ============================================================== lookups
    // What the rows want to know about a record. The platform decodes the whole
    // entry for each answer, so they are asked for one at a time, the rows seen
    // last first. One without an answer must not hold up the others. The rows
    // read this list, so it is changed in place: replacing it would update them
    // all once per answer.
    readonly property var _wanted: []
    property bool _asking: false

    function _want(operation, record) {
        const wanted = { operation: operation, record: String(record) }
        if (service._wanted.some(item => item.operation === wanted.operation
                                         && item.record === wanted.record))
            return
        service._wanted.push(wanted)
        // Asking is a side effect that the bindings of the rows must not have.
        Qt.callLater(service._askNext)
    }

    function _dropWanted(test) {
        for (let i = service._wanted.length - 1; i >= 0; i--)
            if (test(service._wanted[i])) service._wanted.splice(i, 1)
    }

    function _askNext() {
        if (service._asking || !service._wanted.length)
            return
        const wanted = service._wanted[service._wanted.length - 1]
        service._asking = true
        PlatformClient.request(wanted.operation, { record: wanted.record },
            function(response) {
            service._asking = false
            service._dropWanted(item => item === wanted)
            // A transport error means the record was never even decoded, so
            // leave it retryable or every preview would go blank after a
            // restart.
            const code = String(response?.error?.code || "")
            if (code === "disconnected" || code === "queue-overflow") {
                service._dropWanted(() => true)
                return
            }
            if (code !== "timeout") {
                if (wanted.operation === "clipboard.thumb")
                    service._setThumbnail(wanted.record, response?.result?.path ?? "")
                else
                    service._setContentId(wanted.record, response?.result?.pinId ?? "")
            }
            service._askNext()
        })
    }

    function _setContentId(record, contentId) {
        service._contentIds[record] = contentId
        if (service.pinned.some(item => item.pinId === contentId))
            service.pinnedRevision += 1
    }

    // ============================================================== previews
    // record -> file:// URL of the rendered image preview. Failures are
    // remembered too, so a row that decoded once never spawns a decoder again
    // on every refresh.
    property var thumbnails: ({})
    property int thumbnailRevision: 0
    property var _thumbFailed: ({})

    function thumbnailSourceFor(entry) {
        if (!entry || !entry.isImage || !entry.record)
            return ""
        const cached = service.thumbnails[entry.record]
        if (cached !== undefined)
            return cached
        if (!service._thumbFailed[entry.record])
            service._want("clipboard.thumb", entry.record)
        return ""
    }

    function _setThumbnail(record, path) {
        if (!path) {
            // Remembered so a non-image row never re-spawns a decoder.
            service._thumbFailed[record] = true
            return
        }
        const next = Object.assign({}, service.thumbnails)
        next[record] = "file://" + path
        service.thumbnails = next
        service.thumbnailRevision += 1
    }

    // The platform already deleted the file; this drops its cached URL so the
    // delegate stops pointing at something that no longer exists.
    function _forgetThumbnail(record) {
        delete service._thumbFailed[record]
        if (service.thumbnails[record] === undefined)
            return
        const next = Object.assign({}, service.thumbnails)
        delete next[record]
        service.thumbnails = next
        service.thumbnailRevision += 1
    }

    // done(ok) is the only reliable "content is in place" edge: the platform
    // replies after wl-copy has actually exited, so callers can chain work that
    // must not run against a half-written clipboard.
    function copy(selectionRecord, done) {
        if (!selectionRecord) {
            if (done)
                done(false)
            return
        }
        PlatformClient.request("clipboard.history.copy",
            { record: String(selectionRecord) }, function(response) {
            const ok = !!response?.ok
            if (!ok)
                console.warn("[Clipboard] failed to copy history entry: "
                    + (response?.error?.message || "platform unavailable"))
            if (done)
                done(ok)
        })
    }

    function copyPinned(pinId, done) {
        if (!pinId) {
            if (done)
                done(false)
            return
        }
        PlatformClient.request("clipboard.pinned.copy", { pinId: String(pinId) },
            function(response) {
            const ok = !!response?.ok
            if (!ok)
                console.warn("[Clipboard] pinned copy failed: "
                    + (response?.error?.message || "platform unavailable"))
            if (done)
                done(ok)
        })
    }

    // One entry point for "put this on the clipboard", whichever store the row
    // came from, so the paste controller never has to know about pins.
    function copyEntry(item, done) {
        if (!item) {
            if (done)
                done(false)
            return
        }
        if (item.pinId)
            copyPinned(item.pinId, done)
        else
            copy(item.selectionRecord, done)
    }

    function deleteEntry(selectionRecord) {
        if (!selectionRecord)
            return
        PlatformClient.request("clipboard.history.delete",
            { record: String(selectionRecord) }, function(response) {
            if (response?.ok) {
                // The platform removed the preview file with the entry; drop
                // its cached URL so nothing points at a missing path.
                service._forgetThumbnail(selectionRecord)
                service.refresh()
            } else {
                console.warn("[Clipboard] failed to delete entry: "
                    + (response?.error?.message || "platform unavailable"))
            }
        })
    }

    function clearAll() {
        PlatformClient.request("clipboard.history.clear", {}, function(response) {
            if (response?.ok) {
                service.entries = []
                service.historyTruncated = false
                service.revision += 1
                // Every preview went with the history it described.
                service.thumbnails = ({})
                service._thumbFailed = ({})
                service._contentIds = ({})
                service.thumbnailRevision += 1
                service.refresh()
            } else {
                console.warn("[Clipboard] failed to clear history: "
                    + (response?.error?.message || "platform unavailable"))
            }
        })
    }

    function openShortcutSettings() {
        PlatformClient.request("settings.open", { module: "kcm_keys" },
            function(response) {
                if (!response?.ok)
                    console.warn("[Clipboard] shortcut settings unavailable: "
                        + (response?.error?.message || "platform unavailable"))
            })
    }

    function _readList(output) {
        const parsed = ClipboardHistory.parseHistory(output, service.maxItems > 0 ? service.maxItems : 200)
        historyTruncated = parsed.truncated
        entries = parsed.entries
        revision += 1
        service._pruneThumbnails()
    }

    // Thumbnail bookkeeping is keyed by record, and records die with history
    // rotation. Rebuilding the maps against the live entry list keeps them
    // bounded; a stale in-flight reply for a dead record is simply pruned
    // again on the next refresh. Pinned rows render item.thumbnailPath from
    // the pinned list itself, so they never need an entry in these maps.
    function _pruneThumbnails() {
        const live = {}
        for (let i = 0; i < entries.length; i++)
            live[entries[i].record] = true
        let evicted = false
        const nextThumbs = {}
        for (const record in service.thumbnails) {
            if (live[record])
                nextThumbs[record] = service.thumbnails[record]
            else
                evicted = true
        }
        if (evicted) {
            service.thumbnails = nextThumbs
            service.thumbnailRevision += 1
        }
        for (const record in service._thumbFailed)
            if (!live[record]) delete service._thumbFailed[record]
        for (const record in service._contentIds)
            if (!live[record]) delete service._contentIds[record]
        service._dropWanted(item => !live[item.record])
    }

    property Connections platformTransport: Connections {
        target: PlatformClient
        function onTransportChanged(connected) {
            if (connected) {
                service._syncWatchImages()
                service.refresh()
                service.refreshPinned()
            } else {
                // Outstanding callbacks are failed by the client; reset the
                // guards too so the panel can never be stuck "refreshing".
                service._listProcess = null
                service._pinnedInFlight = false
                service._asking = false
            }
        }
    }

    Component.onCompleted: {
        load()
        refresh()
        refreshPinned()
    }

}
