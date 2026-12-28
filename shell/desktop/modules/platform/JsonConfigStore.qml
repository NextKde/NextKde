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
    // _unread covers the initial request, transport retries and refused reads.
    property var _unread: new Map()
    // A damaged snapshot owns the writes waiting for its backup to commit.
    property var _damaged: new Map()
    readonly property var _transportErrors: ["disconnected", "timeout", "queue-overflow"]

    property Timer _retryTimer: Timer {
        interval: 2000
        onTriggered: {
            for (const entry of Array.from(store._unread.values())) {
                if (entry.state === "retry")
                    store._read(entry, true)
            }
        }
    }

    // Only a successful exists:false reply establishes that a file is absent.
    // Appearance manages its own retries and write guard (retry: false).
    function read(dir, file, onDone, options) {
        const payload = { dir: _relativeDir(dir), file: String(file), strictUtf8: true }
        const path = payload.dir + "/" + payload.file
        if (options?.retry === false) {
            PlatformClient.request("state.read", payload, function(response) {
                const result = store._readResult(response)
                onDone(result?.data || "", result?.exists === true, !!result)
            })
            return
        }
        // Readers sharing the initial request need the same recovery callback.
        const current = _unread.get(path)
        if (current?.state === "reading") {
            current.readers.push(onDone)
            return
        }
        const entry = { path, payload, readers: [onDone] }
        _unread.set(path, entry)
        _read(entry, false)
    }

    function _readResult(response) {
        const result = response?.result
        if (response?.ok !== true || !result)
            return null
        if (result.exists === false && (result.data === "" || result.data === undefined))
            return result
        return result.exists === true && typeof result.data === "string" ? result : null
    }

    function _read(entry, repeated) {
        entry.state = repeated ? "retrying" : "reading"
        PlatformClient.request("state.read", entry.payload, function(response) {
            const path = entry.path
            if (store._unread.get(path) !== entry) {
                store._finishWrite(entry, false)
                return
            }
            const result = store._readResult(response)
            if (!result) {
                // A permanent refusal must block writes too, without polling
                // an inaccessible or oversized file every two seconds.
                entry.state = "refused"
                if (response?.ok || store._transportErrors.includes(response?.error?.code)) {
                    entry.state = "retry"
                    store._retryTimer.restart()
                }
                store._finishWrite(entry, false)
                if (repeated)
                    return
                console.warn("[JsonConfigStore] read failed: " + path + ": "
                    + (response?.error?.message || "invalid or unavailable state reply"))
            } else {
                store._unread.delete(path)
                store._noteDamage(path, result.data)
                // A save requested while the file was unread cannot include
                // its contents. Only first-run creation can safely proceed.
                store._finishWrite(entry, !result.exists)
            }
            for (const notify of entry.readers) {
                try {
                    notify(result?.data || "", result?.exists === true, !!result)
                } catch (error) {
                    console.warn("[JsonConfigStore] callback failed: " + path + ": " + error)
                }
            }
        })
    }

    function _noteDamage(path, data) {
        _damaged.delete(path)
        if (!data)
            return
        try {
            JSON.parse(data)
        } catch (error) {
            _damaged.set(path, { data })
        }
    }

    // Saves are full snapshots. While a check or backup is in flight keep
    // only the newest one and report superseded requests as uncommitted.
    function _deferWrite(entry, dir, file, data, onDone) {
        const previous = entry.pending
        entry.pending = { dir, file, data, onDone }
        if (previous?.onDone)
            Qt.callLater(function() { previous.onDone(false) })
    }

    function _finishWrite(entry, allowed) {
        const pending = entry.pending
        if (!pending)
            return
        entry.pending = null
        if (allowed)
            _send(pending.dir, pending.file, pending.data, pending.onDone)
        else if (pending.onDone)
            Qt.callLater(function() { pending.onDone(false) })
    }

    function write(dir, file, data, onDone) {
        const path = _relativeDir(dir) + "/" + file
        const unread = _unread.get(path)
        if (unread) {
            if (unread.state === "refused" || unread.pending) {
                _deferWrite(unread, dir, file, data, onDone)
                if (unread.state === "refused")
                    _read(unread, true)
                return
            }
            console.warn("[JsonConfigStore] not writing unread settings: " + path)
            if (onDone)
                Qt.callLater(function() { onDone(false) })
            return
        }
        const damaged = _damaged.get(path)
        if (!damaged) {
            _send(dir, file, data, onDone)
            return
        }
        const backingUp = !!damaged.pending
        _deferWrite(damaged, dir, file, data, onDone)
        if (backingUp)
            return
        console.warn("[JsonConfigStore] backing up invalid JSON: " + path + ".damaged")
        _send(dir, file + ".damaged", damaged.data, function(ok) {
            // A later read may have found a repaired file or a new snapshot.
            const current = ok && !store._unread.has(path) && store._damaged.get(path) === damaged
            if (current)
                store._damaged.delete(path)
            store._finishWrite(damaged, current)
        })
    }

    function _send(dir, file, data, onDone) {
        PlatformClient.request("state.write",
            { dir: _relativeDir(dir), file: String(file), data: String(data) },
            function(response) {
                const ok = response?.ok === true
                if (!ok)
                    console.warn("[JsonConfigStore] write failed: "
                        + (response?.error?.message || "platform unavailable"))
                if (onDone)
                    onDone(ok)
            })
    }

    function readPath(path, onDone, options) {
        const split = String(path).lastIndexOf("/")
        read(String(path).slice(0, split), String(path).slice(split + 1), onDone, options)
    }

    function writePath(path, data, onDone) {
        const split = String(path).lastIndexOf("/")
        write(String(path).slice(0, split), String(path).slice(split + 1),
              data, onDone)
    }
}
