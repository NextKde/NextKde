pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.desktop.modules.platform

// Presentation adapter for the platform-owned clipboard history. cliphist is
// supervised by kos-platform, while QuickSearch only keeps the parsed model.
QtObject {
    id: service

    readonly property string configDir: Quickshell.stateDir + "/clipboard"
    readonly property string configPath: configDir + "/config.json"
    property bool watchImages: true
    property bool previewPaneEnabled: true
    property int maxItems: 200
    // Kill switch for the click-to-paste half: with it off every activation
    // degrades to plain "copy", which isolates a broken paste to either the
    // clipboard write or the key injection.
    property bool pasteEnabled: true

    property var entries: []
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

    function setPreviewPaneEnabled(enabled) {
        if (service.previewPaneEnabled === enabled)
            return
        service.previewPaneEnabled = enabled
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
            previewPaneEnabled: service.previewPaneEnabled,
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
                    if (typeof saved.previewPaneEnabled === "boolean")
                        service.previewPaneEnabled = saved.previewPaneEnabled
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
                service._forgetPreview("pin:" + String(pinId))
                service.refreshPinned()
                service.thumbnailRevision += 1
            } else {
                console.warn("[Clipboard] unpin failed: "
                    + (response?.error?.message || "platform unavailable"))
            }
        })
    }

    // cliphist ids rotate with the history, so a pinned entry is matched by
    // what the user actually sees: the preview text and its type.
    function pinIdFor(entry) {
        if (!entry)
            return ""
        for (let i = 0; i < service.pinned.length; i++) {
            const item = service.pinned[i]
            if (item.preview === entry.preview && item.isImage === entry.isImage)
                return item.pinId
        }
        return ""
    }

    // ============================================================== previews
    // record -> file:// URL of the rendered image preview. Failures are
    // remembered too, so a row that decoded once never spawns a decoder again
    // on every refresh.
    property var thumbnails: ({})
    property int thumbnailRevision: 0
    property var _thumbFailed: ({})
    property var _thumbPending: ({})

    function thumbnailSourceFor(entry) {
        if (!entry || !entry.isImage || !entry.record)
            return ""
        const cached = service.thumbnails[entry.record]
        if (cached !== undefined)
            return cached
        if (service._thumbFailed[entry.record]
            || service._thumbPending[entry.record])
            return ""
        // Requesting is a side effect, and the result-list binding reads both
        // bookkeeping maps, so writing _thumbPending inline makes that binding
        // invalidate itself — QML reports it as a binding loop and rebuilds
        // every row once per image. Deferring to the next event-loop turn keeps
        // the binding pure; the guard is re-checked there because several rows
        // can be evaluated before the first deferred call runs.
        Qt.callLater(service._requestThumbnail, String(entry.record))
        return ""
    }

    function _requestThumbnail(record) {
        if (service._thumbFailed[record] || service._thumbPending[record])
            return
        service._thumbPending[record] = true
        PlatformClient.request("clipboard.thumb", { record: String(record) },
            function(response) {
            delete service._thumbPending[record]

            const path = response?.ok ? (response.result?.path ?? "") : ""
            if (path) {
                const next = Object.assign({}, service.thumbnails)
                next[record] = "file://" + path
                service.thumbnails = next
                service.thumbnailRevision += 1
            } else {
                // Remembered so a non-image row never re-spawns a decoder —
                // but only for a genuine daemon-side failure. A transport
                // error means the record was never even decoded, so leave it
                // retryable or every preview would go blank after a restart.
                const code = String(response?.error?.code || "")
                if (code !== "disconnected" && code !== "timeout"
                        && code !== "queue-overflow")
                    service._thumbFailed[record] = true
            }
        })
    }

    // The platform already deleted the file; this drops its cached URL so the
    // delegate stops pointing at something that no longer exists.
    function _forgetThumbnail(record) {
        delete service._thumbFailed[record]
        service._forgetPreview("rec:" + String(record))
        if (service.thumbnails[record] === undefined)
            return
        const next = Object.assign({}, service.thumbnails)
        delete next[record]
        service.thumbnails = next
        service.thumbnailRevision += 1
    }

    // ==================================================== high-res previews
    // On-demand preview cache for the focused item in the split-pane inspector.
    // Keyed by "pin:<pinId>" for pinned items and "rec:<record>" for history
    // records so high-res decodes stay bounded to what the user actually inspects.
    property var previews: ({})
    property int previewRevision: 0
    property var _previewFailed: ({})
    property var _previewPending: ({})

    function previewKeyFor(item) {
        if (!item)
            return ""
        if (item.pinId)
            return "pin:" + String(item.pinId)
        if (item.selectionRecord)
            return "rec:" + String(item.selectionRecord)
        return ""
    }

    function previewFor(item) {
        const key = service.previewKeyFor(item)
        if (!key)
            return null
        const cached = service.previews[key]
        if (cached !== undefined)
            return cached
        if (service._previewFailed[key] || service._previewPending[key])
            return null
        Qt.callLater(service._requestPreview, key,
            String(item.pinId || ""), String(item.selectionRecord || ""))
        return null
    }

    function previewFailedFor(item) {
        const key = service.previewKeyFor(item)
        return key !== "" && !!service._previewFailed[key]
    }

    function _requestPreview(key, pinId, record) {
        if (service._previewFailed[key] || service._previewPending[key])
            return
        service._previewPending[key] = true
        const payload = pinId ? { pinId: pinId } : { record: record }
        PlatformClient.request("clipboard.preview", payload, function(response) {
            delete service._previewPending[key]
            if (response?.ok && response.result) {
                const res = response.result
                const path = String(res.path || "")
                const entry = {
                    kind: String(res.kind || ""),
                    source: path ? ("file://" + path) : "",
                    text: typeof res.text === "string" ? res.text : "",
                    width: Number(res.width || 0),
                    height: Number(res.height || 0),
                    bytes: Number(res.bytes || 0),
                    truncated: !!res.truncated,
                }
                const next = Object.assign({}, service.previews)
                next[key] = entry
                service.previews = next
                service.previewRevision += 1
            } else {
                const code = String(response?.error?.code || "")
                if (code !== "disconnected" && code !== "timeout"
                        && code !== "queue-overflow") {
                    service._previewFailed[key] = true
                    service.previewRevision += 1
                }
            }
        })
    }

    function _forgetPreview(key) {
        delete service._previewFailed[key]
        delete service._previewPending[key]
        if (service.previews[key] === undefined)
            return
        const next = Object.assign({}, service.previews)
        delete next[key]
        service.previews = next
        service.previewRevision += 1
    }

    function parseImageMeta(previewText) {
        const match = /^\[\[ binary data (.+?) (png|jpe?g|gif|bmp|tiff?|webp) (\d+)x(\d+) \]\]$/i
            .exec(String(previewText || "").trim())
        if (!match)
            return null
        return {
            sizeText: match[1].trim(),
            format: match[2].toUpperCase(),
            width: Number(match[3]),
            height: Number(match[4]),
        }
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
                service.revision += 1
                // Every preview went with the history it described.
                service.thumbnails = ({})
                service._thumbFailed = ({})
                service._thumbPending = ({})
                service.thumbnailRevision += 1
                const nextPreviews = {}
                for (const key in service.previews) {
                    if (key.startsWith("pin:"))
                        nextPreviews[key] = service.previews[key]
                }
                service.previews = nextPreviews
                for (const key in service._previewFailed)
                    if (!key.startsWith("pin:")) delete service._previewFailed[key]
                for (const key in service._previewPending)
                    if (!key.startsWith("pin:")) delete service._previewPending[key]
                service.previewRevision += 1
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
        const parsed = []
        const lines = output.split("\n")
        const limit = service.maxItems > 0 ? service.maxItems : 200
        for (let i = 0; i < lines.length && parsed.length < limit; i++) {
            const tab = lines[i].indexOf("\t")
            if (tab <= 0)
                continue
            const entryId = lines[i].slice(0, tab)
            const preview = lines[i].slice(tab + 1).trim()
            if (preview) {
                // cliphist formats decoded image previews as
                // "[[ binary data 123 KiB png 1920x1080 ]]". Do not infer an
                // image from a text filename such as "screenshot.png".
                const isImage = /^\[\[ binary data .+ (png|jpe?g|gif|bmp|tiff?|webp) \d+x\d+ \]\]$/i.test(preview)
                parsed.push({
                    id: entryId,
                    preview: preview,
                    record: lines[i],
                    isImage: isImage,
                })
            }
        }
        entries = parsed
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
        for (const record in service._thumbPending)
            if (!live[record]) delete service._thumbPending[record]

        let previewEvicted = false
        const nextPreviews = {}
        for (const key in service.previews) {
            if (key.startsWith("pin:") || live[key.slice(4)])
                nextPreviews[key] = service.previews[key]
            else
                previewEvicted = true
        }
        if (previewEvicted) {
            service.previews = nextPreviews
            service.previewRevision += 1
        }
        for (const key in service._previewFailed)
            if (!key.startsWith("pin:") && !live[key.slice(4)]) delete service._previewFailed[key]
        for (const key in service._previewPending)
            if (!key.startsWith("pin:") && !live[key.slice(4)]) delete service._previewPending[key]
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
            }
        }
    }

    Component.onCompleted: {
        load()
        refresh()
        refreshPinned()
    }

}
