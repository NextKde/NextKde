pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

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

    // Accessing the singleton from shell.qml instantiates the FileView. Keep
    // this function explicit so the startup dependency is obvious there.
    function initialize() {}

    property FileView _kdeGlobals: FileView {
        id: kdeGlobals
        path: service.configPath
        watchChanges: true
        preload: true
        // Delay the read until KConfig's atomic write has settled.
        onFileChanged: configSettleDelay.restart()
        onLoaded: service.applyConfig(text())
    }

    property Timer _configSettleDelay: Timer {
        id: configSettleDelay
        interval: 350
        repeat: false
        onTriggered: kdeGlobals.reload()
    }

    // FileView's inotify watch silently breaks when KConfig atomically
    // replaces kdeglobals (rename over the watched inode). Once the inode is
    // gone the watch never fires again, so a theme applied by the daemon
    // (kwriteconfig6) or any atomic rewrite would never reach onFileChanged.
    // Poll reload() as a robust fallback: it re-reads from disk on a fixed
    // cadence and applyConfig() only refreshes consumers when the theme
    // actually changed, so the extra reads are harmless when nothing moved.
    property Timer _pollTimer: Timer {
        id: pollTimer
        interval: 2000
        repeat: true
        running: true
        onTriggered: kdeGlobals.reload()
    }

    property Timer _refreshDelay: Timer {
        id: refreshDelay
        // One refresh is enough, and it must stay this way: a second "settling"
        // refresh here used to exist and made the Dock repaint twice per theme
        // change, visibly flickering. The daemon sends the KIconLoader
        // iconChanged broadcast twice (see PlatformServer::notifyIconThemeChanged),
        // so by the time this fires the icon theme in this process is already the
        // applied one. The 350 ms settle above plus this 650 ms delay puts the
        // repaint after that second broadcast. A targeted revision avoids a
        // shell-wide soft reload, which can retain stale Dock delegates while
        // their windows are remapped.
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
