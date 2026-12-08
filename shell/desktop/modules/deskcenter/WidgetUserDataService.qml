pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Scoped per-widget user data file store under `$XDG_CONFIG_HOME/kos/widgets/<cardId>/<fileName>`.
// Provides strict path validation, atomic writes, FileView hot-reload watching,
// and safe desktop-editor opening without shell interpolation.
QtObject {
    id: service

    signal fileUpdated(string cardId, string fileName)

    property int revision: 0

    readonly property int maxFileBytes: 128 * 1024
    readonly property string rootDir: {
        const xdg = String(Quickshell.env("XDG_CONFIG_HOME") || "")
        const home = String(Quickshell.env("HOME") || "")
        const base = xdg.startsWith("/") ? xdg : (home + "/.config")
        return base + "/kos/widgets"
    }

    property var _entries: ({})
    property var _writeQueue: []
    property string _activeWriteKey: ""
    property string _pendingOpenPath: ""

    function isValidCardId(cardId) {
        const s = String(cardId ?? "").trim()
        if (s.length < 5 || s.length > 192 || s.indexOf("..") >= 0 || s.indexOf("/") >= 0 || s.indexOf("\\") >= 0)
            return false
        const parts = s.split(".")
        if (parts.length < 3) return false
        for (let i = 0; i < parts.length; ++i) {
            if (!/^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?$/.test(parts[i]))
                return false
        }
        return true
    }

    function isValidFileName(fileName) {
        const f = String(fileName ?? "").trim()
        if (f.length < 6 || f.length > 96) return false
        if (f.indexOf("/") >= 0 || f.indexOf("\\") >= 0 || f.indexOf("..") >= 0) return false
        return /^[A-Za-z0-9][A-Za-z0-9._-]*\.json$/.test(f)
    }

    function filePath(cardId, fileName) {
        const cid = String(cardId ?? "").trim()
        const fname = String(fileName ?? "").trim()
        if (!isValidCardId(cid) || !isValidFileName(fname))
            return ""
        return rootDir + "/" + cid + "/" + fname
    }

    function _utf8Bytes(text) {
        let bytes = 0
        for (let i = 0; i < text.length; ++i) {
            const c = text.charCodeAt(i)
            if (c < 0x80) bytes += 1
            else if (c < 0x800) bytes += 2
            else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < text.length) {
                const n = text.charCodeAt(i + 1)
                if (n >= 0xDC00 && n <= 0xDFFF) { bytes += 4; ++i }
                else bytes += 3
            } else bytes += 3
        }
        return bytes
    }

    property Component _watcherComp: Component {
        QtObject {
            id: holder
            property string key: ""
            property string cardId: ""
            property string fileName: ""
            property string path: ""
            property string cachedText: ""
            property bool loaded: false
            property bool exists: false

            property FileView view: FileView {
                id: fv
                path: holder.path
                preload: true
                blockLoading: true
                watchChanges: true
                printErrors: false
                onFileChanged: settle.restart()
                onLoaded: {
                    const next = String(fv.text() ?? "")
                    const wasLoaded = holder.loaded
                    holder.loaded = true
                    holder.exists = true
                    if (next !== holder.cachedText) {
                        holder.cachedText = next
                        if (wasLoaded) {
                            service.revision++
                            service.fileUpdated(holder.cardId, holder.fileName)
                        }
                    }
                }
                onLoadFailed: {
                    holder.loaded = true
                    holder.exists = false
                }
            }

            property Timer settle: Timer {
                interval: 220
                repeat: false
                onTriggered: fv.reload()
            }
        }
    }

    function _ensureWatcher(cardId, fileName) {
        const path = filePath(cardId, fileName)
        if (path.length === 0) return null
        const cid = String(cardId).trim()
        const fname = String(fileName).trim()
        const key = cid + "/" + fname
        if (_entries[key])
            return _entries[key]
        const obj = _watcherComp.createObject(service, {
            key: key,
            cardId: cid,
            fileName: fname,
            path: path
        })
        if (!obj) return null
        // blockLoading populates view.text() synchronously when the file already exists.
        try {
            const initial = String(obj.view.text() ?? "")
            if (initial.length > 0) {
                obj.cachedText = initial
                obj.exists = true
            }
        } catch (_) {}
        _entries[key] = obj
        return obj
    }

    function readText(cardId, fileName) {
        const rev = service.revision
        const holder = _ensureWatcher(cardId, fileName)
        if (!holder) return ""
        return holder.cachedText
    }

    function reloadFile(cardId, fileName) {
        const holder = _ensureWatcher(cardId, fileName)
        if (!holder) return ""
        try {
            holder.view.reload()
            const next = String(holder.view.text() ?? "")
            holder.loaded = true
            holder.exists = next.length > 0
            if (next !== holder.cachedText) {
                holder.cachedText = next
                service.revision++
                service.fileUpdated(holder.cardId, holder.fileName)
            }
        } catch (_) {}
        return holder.cachedText
    }

    property Process _writeProc: Process {
        onExited: {
            const key = service._activeWriteKey
            service._activeWriteKey = ""
            if (key.length > 0 && service._entries[key]) {
                try { service._entries[key].view.reload() } catch (_) {}
            }
            service._drainWriteQueue()
        }
    }

    property Process _openProc: Process {}

    function _drainWriteQueue() {
        if (_writeProc.running) return
        if (_writeQueue.length === 0) {
            if (_pendingOpenPath.length > 0) {
                const target = _pendingOpenPath
                _pendingOpenPath = ""
                if (!_openProc.running) {
                    _openProc.command = ["xdg-open", target]
                    _openProc.running = true
                }
            }
            return
        }
        const job = _writeQueue.shift()
        _activeWriteKey = String(job.key ?? "")
        const py = "import os, pathlib, sys; p = pathlib.Path(sys.argv[1]); p.parent.mkdir(parents=True, exist_ok=True); tmp = p.with_name(p.name + '.tmp'); tmp.write_text(sys.argv[2], encoding='utf-8'); os.replace(tmp, p)"
        _writeProc.command = ["python3", "-c", py, job.path, job.content]
        _writeProc.running = true
    }

    function writeText(cardId, fileName, content) {
        const path = filePath(cardId, fileName)
        if (path.length === 0) return false
        const cid = String(cardId).trim()
        const fname = String(fileName).trim()
        const text = String(content ?? "")
        if (_utf8Bytes(text) > maxFileBytes)
            return false

        const holder = _ensureWatcher(cid, fname)
        if (holder) {
            holder.exists = true
            if (holder.cachedText !== text) {
                holder.cachedText = text
                service.revision++
                service.fileUpdated(holder.cardId, holder.fileName)
            }
        }

        // Coalesce pending writes to the same path.
        let replaced = false
        for (let i = 0; i < _writeQueue.length; ++i) {
            if (_writeQueue[i].path === path) {
                _writeQueue[i].content = text
                replaced = true
                break
            }
        }
        if (!replaced)
            _writeQueue.push({ key: cid + "/" + fname, path: path, content: text })
        _drainWriteQueue()
        return true
    }

    function openInEditor(cardId, fileName, defaultContent) {
        const path = filePath(cardId, fileName)
        if (path.length === 0) return false
        const holder = _ensureWatcher(cardId, fileName)
        const needSeed = (!holder || (!holder.exists && holder.cachedText.length === 0))
            && typeof defaultContent === "string" && defaultContent.length > 0
        if (needSeed) {
            _pendingOpenPath = path
            return writeText(cardId, fileName, defaultContent)
        }
        if (_writeProc.running || _writeQueue.length > 0) {
            _pendingOpenPath = path
            return true
        }
        if (!_openProc.running) {
            _openProc.command = ["xdg-open", path]
            _openProc.running = true
        }
        return true
    }
}
