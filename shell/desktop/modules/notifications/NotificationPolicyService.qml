pragma Singleton
import QtQuick
import Quickshell
import qs.desktop.modules.platform
import "../../../shared/qml/i18n"
import "NotificationIdentity.mjs" as NotificationIdentity

// Per-source policy persists independently of session-only notification history.
QtObject {
    id: service
    readonly property string configPath: Quickshell.stateDir + "/notifications/config.json"
    property bool ready: false
    property var sources: []
    property var blockedKeys: []
    property string saveError: ""
    property bool doNotDisturbEnabled: false
    property bool bannersEnabled: true
    // Missing/invalid values in existing profiles stay silent after an upgrade.
    property bool soundEnabled: false
    property string customSoundPath: ""
    property string customSoundName: ""
    property real soundVolume: 0.7
    property bool historyEnabled: true
    property bool showPreview: true

    function _sanitizeSoundPath(raw) {
        if (typeof raw !== "string") return ""
        let trimmed = raw.trim()
        if (trimmed.startsWith("file://"))
            trimmed = trimmed.slice(7)
        if (!trimmed.startsWith("/")) return ""
        if (/(^|\/)\.\.(\/|$)/.test(trimmed)) return ""
        return trimmed
    }

    function setCustomSound(path, name) {
        if (!ready) return false
        const raw = String(path || "").trim()
        const clean = _sanitizeSoundPath(raw)
        if (raw.length > 0 && clean.length === 0) return false
        customSoundPath = clean
        customSoundName = clean.length > 0 ? (String(name || "").trim() || clean.split("/").pop()) : ""
        saveTimer.restart()
        return true
    }

    function setSoundVolume(value) {
        if (!ready) return false
        const n = Number(value)
        if (!Number.isFinite(n)) return false
        soundVolume = Math.round(Math.max(0, Math.min(1, n)) * 100) / 100
        saveTimer.restart()
        return true
    }

    function setPreference(key, value) {
        if (!ready || ["doNotDisturbEnabled", "bannersEnabled", "soundEnabled", "historyEnabled", "showPreview"].indexOf(key) < 0
                || typeof value !== "boolean") return false
        service[key] = value
        saveTimer.restart()
        return true
    }

    function sourceKey(notification) { return NotificationIdentity.sourceKey(notification) }
    function isBlocked(notification) { return isKeyBlocked(sourceKey(notification)) }
    function isKeyBlocked(key) { return blockedKeys.indexOf(key) >= 0 }
    function remember(notification) {
        const key = sourceKey(notification)
        const source = { key: key, desktopEntry: String(notification.desktopEntry || ""),
            appName: String(notification.appName || notification.desktopEntry || I18n.tr("Other")),
            appIcon: String(notification.appIcon || "") }
        const next = sources.slice()
        const index = next.findIndex(value => value.key === key)
        if (index >= 0 && JSON.stringify(next[index]) === JSON.stringify(source)) return
        if (index >= 0) next[index] = source
        else next.push(source)
        sources = next
        saveTimer.restart()
    }
    function setBlocked(key, blocked) {
        if (!ready || !sources.some(source => source.key === key)) return
        const next = blockedKeys.filter(value => value !== key)
        if (blocked) next.push(key)
        blockedKeys = next
        saveTimer.restart()
    }
    property Timer saveTimer: Timer {
        interval: 150
        onTriggered: service.save()
    }
    function save() {
        if (!ready) return
        JsonConfigStore.writePath(configPath, JSON.stringify({version: 1, sources: sources,
            blockedKeys: blockedKeys, doNotDisturbEnabled: doNotDisturbEnabled,
            bannersEnabled: bannersEnabled, soundEnabled: soundEnabled,
            customSoundPath: customSoundPath, customSoundName: customSoundName, soundVolume: soundVolume,
            historyEnabled: historyEnabled,
            showPreview: showPreview}, null, 2), function(ok) {
                service.saveError = ok ? "" : I18n.tr("Failed to save notification settings")
            })
    }
    Component.onCompleted: JsonConfigStore.readPath(configPath, function(data, exists) {
        if (exists && data) {
            try {
                const parsed = JSON.parse(data)
                for (const key of ["doNotDisturbEnabled", "bannersEnabled", "soundEnabled", "historyEnabled", "showPreview"])
                    if (typeof parsed[key] === "boolean") service[key] = parsed[key]
                if (typeof parsed.customSoundPath === "string") {
                    const cleanSound = _sanitizeSoundPath(parsed.customSoundPath)
                    service.customSoundPath = cleanSound
                    if (cleanSound.length > 0) {
                        const rawName = typeof parsed.customSoundName === "string" ? parsed.customSoundName.trim() : ""
                        service.customSoundName = rawName.length > 0 ? rawName : cleanSound.split("/").pop()
                    } else {
                        service.customSoundName = ""
                    }
                }
                if (typeof parsed.soundVolume === "number" && Number.isFinite(parsed.soundVolume))
                    service.soundVolume = Math.round(Math.max(0, Math.min(1, parsed.soundVolume)) * 100) / 100
                if (Array.isArray(parsed.sources)) {
                    const seen = new Set()
                    service.sources = parsed.sources.filter(source => source
                        && typeof source.key === "string"
                        && /^(desktop:|name:).+/.test(source.key)
                        && !seen.has(source.key) && (seen.add(source.key), true))
                        .map(source => ({key: source.key,
                            desktopEntry: String(source.desktopEntry || ""),
                            appName: String(source.appName || source.desktopEntry || I18n.tr("Other")),
                            appIcon: String(source.appIcon || "")}))
                }
                if (Array.isArray(parsed.blockedKeys))
                    service.blockedKeys = [...new Set(parsed.blockedKeys.filter(key =>
                        service.sources.some(source => source.key === key)))]
            } catch (error) {
                console.warn("[Notifications] invalid policy: " + error)
            }
        }
        service.ready = true
    })
}
