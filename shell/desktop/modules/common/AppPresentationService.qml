pragma Singleton
import QtQuick
import Quickshell

// Shared application-presentation contract. It deliberately has no Dock or
// Launcher import, so every shell surface can use the same descriptor:
// descriptor(entry, rawId) -> desktopId, displayName, iconSource, defaults.
// Descriptors and identity results carry strings only. Anything that must
// execute an entry calls entryFor(id) to resolve a live DesktopEntry at the
// point of use, because DesktopEntries destroys and replaces entries on every
// catalogue rescan.
QtObject {
    id: service

    property var _iconCache: ({})
    // Negative cache entries expire quickly so icons installed while the shell
    // is running are discovered without restarting Quickshell. Positive hits
    // stay cached in _iconCache until the active icon theme changes.
    property var _negativeIconCache: ({})
    readonly property int negativeCacheTtlMs: 15000
    readonly property int negativeRefreshMaxRetries: 8
    property int _negativeRefreshAttempts: 0
    property var overrides: ({})
    property int revision: 0
    // Installed desktop entries can change independently of user overrides.
    // Consumers bind to this revision instead of each enumerating
    // DesktopEntries, which keeps the shell's app catalogue consistent.
    property int catalogRevision: 0

    function setOverrides(next) {
        const value = next || ({})
        if (JSON.stringify(value) === JSON.stringify(overrides)) return false
        overrides = value
        revision++
        return true
    }

    function invalidateThemeIcons() {
        // Theme icon names resolve to paths from the currently active KDE
        // icon theme. Keep custom file/resource URLs untouched logically, but
        // clear the common cache so the next descriptor obtains the new path.
        _iconCache = ({})
        clearNegativeIconCache()
        revision++
    }

    function clearNegativeIconCache() {
        const hadEntries = Object.keys(_negativeIconCache).length > 0
        _negativeIconCache = ({})
        _negativeRefreshAttempts = 0
        _negativeRefreshTimer.stop()
        return hadEntries
    }

    function overrideFor(desktopId, rawId) {
        const direct = overrides[desktopId] ?? overrides[rawId] ?? null
        if (direct) return direct
        const a = normalize(desktopId), b = normalize(rawId)
        for (const key in overrides) {
            const normalized = normalize(key)
            if (normalized && (normalized === a || normalized === b)) return overrides[key]
        }
        return ({})
    }

    function descriptor(entry, rawId) {
        const raw = String(rawId ?? entry?.id ?? "")
        const desktopId = /\.desktop$/i.test(String(entry?.id ?? raw))
            ? String(entry?.id ?? raw) : String(entry?.id ?? raw) + ".desktop"
        const override = overrideFor(desktopId, raw)
        const defaultName = entry?.name ?? raw
        // Never leak an unresolved icon name into Image.source: Qt treats a
        // bare name as a relative qrc URL and emits a Cannot open warning.
        const defaultIcon = LayeredIconThemeService.defaultSource(entry?.icon ?? "", desktopId)
            || iconSource(entry?.icon ?? "") || genericIconSource()
        return { desktopId: desktopId, rawAppId: raw,
            defaultName: defaultName, defaultIcon: defaultIcon,
            displayName: override.name || defaultName,
            iconSource: iconSource(override.icon || defaultIcon) || defaultIcon,
            override: override }
    }

    // A live DesktopEntry, resolved by id at the moment of use.
    //
    // Never store an entry in a descriptor, an identity result or a model item.
    // DesktopEntries replaces and destroys entries on every catalogue rescan,
    // and QML's lifecycle tracking does not follow a QObject* that is wrapped
    // inside a QVariantMap, so a stored entry silently becomes a dangling
    // pointer that crashes incubation or teardown.
    //
    // Window app ids are not always desktop ids, so the same three tiers the
    // identity resolver uses are applied: exact ids, then Quickshell's
    // heuristic lookup preferring an entry that carries an icon (otherwise a
    // handler .desktop such as cc-switch-handler.desktop shadows the real
    // application entry), then a normalized full-catalogue comparison.
    function entryFor(idOrRaw) {
        const raw = String(idOrRaw ?? "").trim()
        if (!raw)
            return null
        const candidates = [raw, raw.replace(/\.desktop$/i, ""),
                            /\.desktop$/i.test(raw) ? raw : raw + ".desktop"]
        for (let i = 0; i < candidates.length; i++) {
            try {
                const entry = DesktopEntries.byId(candidates[i])
                if (entry)
                    return entry
            } catch (e) {}
        }
        let withoutIcon = null
        for (let i = 0; i < candidates.length; i++) {
            try {
                const entry = DesktopEntries.heuristicLookup(candidates[i])
                if (entry) {
                    if (iconSource(entry.icon ?? ""))
                        return entry
                    if (!withoutIcon)
                        withoutIcon = entry
                }
            } catch (e) {}
        }
        const wanted = normalize(raw)
        const entries = DesktopEntries.applications?.values ?? []
        for (let i = 0; i < entries.length; i++) {
            const entry = entries[i]
            if (!entry)
                continue
            if (normalize(entry.id) === wanted
                    || normalize(entry.startupClass) === wanted)
                return entry
        }
        return withoutIcon
    }

    // The single installed-app catalogue used by launcher/search surfaces.
    // This intentionally returns presentation descriptors rather than raw
    // DesktopEntry objects, so a custom name/icon is identical everywhere.
    function catalog() {
        const entries = DesktopEntries.applications?.values ?? []
        const apps = []
        for (let i = 0; i < entries.length; i++) {
            const entry = entries[i]
            if (!entry || entry.noDisplay)
                continue
            const rawId = entry.id ?? ""
            if (rawId)
                apps.push(descriptor(entry, rawId))
        }
        apps.sort((left, right) =>
            left.displayName.localeCompare(right.displayName))
        return apps
    }

    function _resolveRawIcon(requestedValue) {
        // 项目自有应用（kos-calendar 等）的图标是我们自己的素材，直接走
        // BundledIcons，不受别人的图标主题影响；其余应用的图标由各自
        // .desktop 提供，物理上无法统一，仍走主题解析。
        const bundled = BundledIcons.appIconSource(requestedValue)
        if (bundled.length > 0)
            return bundled
        // FairyWren's hwloc SVG contains path data that QtSvg rejects and the
        // Papirus variant can request an unbounded render buffer. lstopo is a
        // topology viewer, so a standard CPU icon is an accurate safe alias.
        const value = requestedValue.toLowerCase() === "hwloc"
            ? "preferences-devices-cpu" : requestedValue
        // Keep shell surfaces on Quickshell's icon provider. The Dock's KWin
        // animation bridge converts provider URLs that wrap local custom
        // images at its process boundary; changing the global source to a raw
        // file URL makes the rendered Dock artwork lose provider-side sizing.
        let resolved = SystemIconResolver.themeIconSource(value)
        if (!resolved && value.startsWith("/"))
            resolved = "file://" + value
        // Qt resource URLs are also already-renderable image sources, even
        // though they do not have a URI scheme beginning with a letter.
        if (!resolved && (value.startsWith(":/")
                          || /^[a-z][a-z0-9+.-]*:/i.test(value)))
            resolved = value
        return resolved
    }

    function _probeNegativeCache() {
        const now = Date.now()
        const keys = Object.keys(_negativeIconCache)
        if (!keys.length) {
            _negativeRefreshAttempts = 0
            return
        }
        let promoted = false
        let remaining = 0
        for (let i = 0; i < keys.length; i++) {
            const key = keys[i]
            if (_iconCache[key] !== undefined && _iconCache[key] !== "") {
                delete _negativeIconCache[key]
                continue
            }
            if (_negativeIconCache[key] > now) {
                remaining++
                continue
            }
            const resolved = _resolveRawIcon(key)
            if (resolved) {
                _iconCache[key] = resolved
                delete _negativeIconCache[key]
                promoted = true
            } else {
                _negativeIconCache[key] = now + negativeCacheTtlMs
                remaining++
            }
        }
        if (promoted) {
            _negativeRefreshAttempts = 0
            // Notify consumers (AppIdentityService, Dock, Launcher) so any
            // window already displaying the placeholder icon re-resolves.
            service.revision++
        } else {
            _negativeRefreshAttempts++
        }
        if (remaining > 0 && _negativeRefreshAttempts < negativeRefreshMaxRetries)
            _negativeRefreshTimer.restart()
    }

    function iconSource(candidate) {
        const requestedValue = String(candidate ?? "").trim()
        if (!requestedValue)
            return ""
        const cached = _iconCache[requestedValue]
        if (cached !== undefined && cached !== "")
            return cached
        const now = Date.now()
        const negativeExpiry = _negativeIconCache[requestedValue]
        if (negativeExpiry !== undefined && negativeExpiry > now)
            return ""
        const resolved = _resolveRawIcon(requestedValue)
        if (resolved) {
            _iconCache[requestedValue] = resolved
            if (negativeExpiry !== undefined)
                delete _negativeIconCache[requestedValue]
            return resolved
        }
        _negativeIconCache[requestedValue] = now + negativeCacheTtlMs
        _negativeRefreshAttempts = 0
        if (!_negativeRefreshTimer.running)
            _negativeRefreshTimer.restart()
        return ""
    }

    function genericIconSource() {
        // 主题优先：application-x-executable 是标准 freedesktop MIME 名，图标
        // 主题一般都带着，个别主题没有就试 system-run；两者都缺才用自带的线条
        // 图案，免得留下空白图标。
        return SystemIconResolver.sourceFromCandidates(
            ["application-x-executable", "system-run"], "application-x-executable")
            || BundledIcons.source("application.fallback")
    }

    function normalize(value) {
        return String(value ?? "").replace(/<\d+>$/, "")
            .replace(/\.desktop$/i, "").toLowerCase()
            .replace(/[-_\s.]/g, "")
    }

    // QtObject has no default child property: keep this connection named so
    // the singleton loads on all Quickshell/QML versions.
    property Timer _negativeRefreshTimer: Timer {
        interval: service.negativeCacheTtlMs
        repeat: false
        onTriggered: service._probeNegativeCache()
    }

    property Connections _desktopEntriesConnections: Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            // Keep positive icon cache entries untouched to avoid redundant
            // icon lookups and Dock flicker, but discard negative entries so
            // newly installed icons resolve immediately on the next lookup.
            service.clearNegativeIconCache()
            service.catalogRevision++
        }
    }

    property Connections _layeredThemeConnections: Connections {
        target: LayeredIconThemeService
        function onRevisionChanged() { service.invalidateThemeIcons() }
    }

    property Connections _iconThemeConnections: Connections {
        target: IconThemeReloadService
        function onRevisionChanged() {
            service.invalidateThemeIcons()
        }
    }
}
