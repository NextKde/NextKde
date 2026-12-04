pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Kos.SurfaceShape 1.0

// Quickshell resolves themed icons when the shell loads. KDE stores the
// selected theme in kdeglobals. This service watches only that one setting
// and publishes a revision so consumers refresh their icon renderers.
QtObject {
    id: service

    readonly property string configPath: (Quickshell.env("XDG_CONFIG_HOME")
        || (Quickshell.env("HOME") + "/.config")) + "/kdeglobals"
    property string activeTheme: ""
    property bool initialized: false
    // Changes whenever KDE applies a different icon theme. Consumers use this
    // to discard resolved icon paths without restarting all shell windows.
    property int revision: 0
    // image://icon URLs commonly keep the same text across a theme change.
    // Once that happens, bypass Qt Quick's process-wide decoded-pixmap cache
    // for the rest of this shell session so old-theme pixels cannot return.
    // A fresh shell starts with an empty cache and enables reuse again.
    property bool pixmapCacheAllowed: true

    function themeFromConfig(text) {
        const lines = String(text || "").split("\n")
        let inIconsGroup = false
        for (let index = 0; index < lines.length; ++index) {
            const line = lines[index].trim()
            if (line.startsWith("[") && line.endsWith("]")) {
                inIconsGroup = line === "[Icons]"
                continue
            }
            if (inIconsGroup && line.startsWith("Theme="))
                return line.slice("Theme=".length).trim()
        }
        return ""
    }

    function applyConfig(text) {
        const nextTheme = themeFromConfig(text)
        // KConfig may notify while replacing kdeglobals. Do not treat a
        // short-lived incomplete read as a request to resolve an empty theme.
        if (!nextTheme)
            return
        if (!initialized) {
            activeTheme = nextTheme
            initialized = true
            return
        }
        if (nextTheme === activeTheme)
            return
        activeTheme = nextTheme
        refreshDelay.restart()
    }

    // Accessing the singleton at startup instantiates the watcher and reader.
    function initialize() {}

    property FileChangeWatcher _configWatcher: FileChangeWatcher {
        path: service.configPath
        onChanged: configSettleDelay.restart()
    }

    property FileView _kdeGlobals: FileView {
        id: kdeGlobals
        path: service.configPath
        preload: true
        onLoaded: service.applyConfig(text())
    }

    property Timer _configSettleDelay: Timer {
        id: configSettleDelay
        interval: 350
        repeat: false
        onTriggered: kdeGlobals.reload()
    }

    property Timer _refreshDelay: Timer {
        id: refreshDelay
        // Leave time for the daemon's delayed KIconLoader notification before
        // refreshing icon sources. This is a settling delay, not a notification
        // acknowledgement. Refresh once to avoid repainting the Dock twice.
        interval: 650
        repeat: false
        onTriggered: {
            console.info("[IconTheme] changed to " + service.activeTheme
                + "; refreshing icon sources")
            service.pixmapCacheAllowed = false
            service.revision++
        }
    }
}
