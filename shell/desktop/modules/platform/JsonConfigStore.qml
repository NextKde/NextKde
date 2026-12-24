pragma Singleton

import QtQuick
import Quickshell

// Shared persistence for the shell's small JSON state files.
//
// Every *ConfigService used to spawn a shell for mkdir/write/rename.
// The platform daemon now owns those paths through the bounded state.read /
// state.write ops: a canonicalized path confined to the
// $XDG_STATE_HOME/quickshell root, a 1 MiB payload cap, and an atomic
// QSaveFile commit, so a crash still cannot leave a half-written config.
//
// Callers keep passing their existing absolute paths (Quickshell.stateDir +
// "/<component>/<file>"); the payload carries the root-relative form because
// that is what the contract documents, and the daemon resolves both to the
// same file — so configs written by the old shell writers are read back
// without any migration.
QtObject {
    id: store

    // $XDG_STATE_HOME/quickshell — the daemon's state root. Quickshell.stateDir
    // resolves to <root>/<shell id>, so the root is its parent directory.
    readonly property string stateRoot: {
        const dir = String(Quickshell.stateDir).replace(/\/+$/, "")
        return dir.slice(0, dir.lastIndexOf("/"))
    }

    // The daemon accepts a root-relative dir or an absolute path under the
    // root; prefer the relative form so the payload stays small and mirrors
    // the documented contract.
    function _relativeDir(dir) {
        const path = String(dir).replace(/\/+$/, "")
        const prefix = stateRoot + "/"
        return path.indexOf(prefix) === 0 ? path.slice(prefix.length) : path
    }

    // Saved files this shell has not been able to load. Callers go on with
    // defaults, so writing them back would replace the user's settings.
    // Maps for the reason given in JsonlClientCore.mjs; keys are paths.
    // _unread: no answer from the daemon yet, path -> { dir, file, onDone }.
    property var _unread: new Map()
    // _damaged: not valid JSON, path -> the text as it was read.
    property var _damaged: new Map()
    readonly property var _transportErrors: ["disconnected", "timeout", "queue-overflow"]

    property Timer _retryTimer: Timer {
        interval: 2000
        onTriggered: {
            for (const entry of Array.from(store._unread.values()))
                store._read(entry, true)
        }
    }

    // onDone(data, exists, failed): a missing file is reported as exists=false
    // with an empty data string — "no persisted state yet", same as the first
    // run. A failure lands here too (failed=true, with a console.warn), so
    // callers keep a single "fall back to defaults" path. If the daemon did
    // not answer at all the read is repeated until it does, and onDone is
    // called again with the saved settings.
    function read(dir, file, onDone) {
        _read({ dir: _relativeDir(dir), file: String(file), onDone: onDone }, false)
    }

    function _read(entry, repeated) {
        const path = entry.dir + "/" + entry.file
        PlatformClient.request("state.read", { dir: entry.dir, file: entry.file },
            function(response) {
                if (!response?.ok) {
                    if (store._transportErrors.indexOf(response?.error?.code) >= 0) {
                        store._unread.set(path, entry)
                        store._retryTimer.restart()
                    } else {
                        store._unread.delete(path)
                    }
                    if (repeated)
                        return
                    console.warn("[JsonConfigStore] read failed: "
                        + (response?.error?.message || "platform unavailable"))
                    entry.onDone("", false, true)
                    return
                }
                store._unread.delete(path)
                const result = response.result || ({})
                const data = result.exists ? String(result.data ?? "") : ""
                store._noteDamage(path, data)
                entry.onDone(data, result.exists === true, false)
            })
    }

    function _noteDamage(path, data) {
        _damaged.delete(path)
        if (!data)
            return
        try {
            JSON.parse(data)
        } catch (error) {
            _damaged.set(path, data)
        }
    }

    // onDone(ok): optional. Failures are already warned here, so most writers
    // do not need it; it exists for callers that must chain a second op on a
    // committed file (see LockScreenFeedService).
    function write(dir, file, data, onDone) {
        const path = _relativeDir(dir) + "/" + file
        if (_unread.has(path)) {
            console.warn("[JsonConfigStore] not writing " + path
                + ": the saved settings have not been read yet")
            if (onDone)
                Qt.callLater(onDone, false)
            return
        }
        // The daemon handles requests in order, so the copy is complete
        // before the damaged file is replaced.
        if (_damaged.has(path)) {
            console.warn("[JsonConfigStore] " + path
                + " is not valid JSON; keeping it as " + file + ".damaged")
            _send(dir, file + ".damaged", _damaged.get(path), function(ok) {
                if (ok)
                    store._damaged.delete(path)
            })
        }
        _send(dir, file, data, onDone)
    }

    function _send(dir, file, data, onDone) {
        PlatformClient.request("state.write",
            { dir: _relativeDir(dir), file: String(file), data: String(data) },
            function(response) {
                const ok = !!response?.ok
                if (!ok)
                    console.warn("[JsonConfigStore] write failed: "
                        + (response?.error?.message || "platform unavailable"))
                if (onDone)
                    onDone(ok)
            })
    }

    function readPath(path, onDone) {
        const split = String(path).lastIndexOf("/")
        read(String(path).slice(0, split), String(path).slice(split + 1), onDone)
    }

    function writePath(path, data, onDone) {
        const split = String(path).lastIndexOf("/")
        write(String(path).slice(0, split), String(path).slice(split + 1),
              data, onDone)
    }
}
