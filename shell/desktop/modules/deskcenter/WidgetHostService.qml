pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.notifications
import qs.desktop.modules.weather
import "../../../Kos/Ui"
import "../../../shared/qml/i18n"
import "ActivityAppRows.mjs" as ActivityAppRows
import "DesktopGroups.mjs" as DesktopGroups

// Host-provided read-only data snapshots (R1), palette/appearance context, and
// reverse action dispatcher (R11) for package-backed desktop widgets.
//
// Widgets run in-process under a user-audited trust model (no runtime sandbox
// or per-capability permission gate). This singleton is exposed to every live
// widget instance through a read-only `host` proxy so any installed package can
// read live snapshots (`host.clock`, `host.media`, `host.weather`,
// `host.system`, `host.activity`, `host.pim`, `host.desktop`) and call
// `host.invokeAction(...)` without writing a per-package *WidgetDataService.qml
// or importing private Shell singletons.
QtObject {
    id: host

    // ── SDK version & capability probing ───────────────────────────────────

    readonly property int sdkVersion: 1
    readonly property int apiRevision: 3
    readonly property string locale: String(I18n.language || "en")
    readonly property bool sessionLocked: ScreenLifecycle.sessionLocked
    readonly property bool systemSoundEnabled: NotificationPolicyService.ready && NotificationPolicyService.soundEnabled
    readonly property bool systemDoNotDisturb: NotificationPolicyService.ready && NotificationPolicyService.doNotDisturbEnabled
    readonly property var availableSources: ["clock", "media", "weather", "system", "activity", "pim", "pointer", "desktop"]
    readonly property var supportedActions: [
        "media.previous",
        "media.toggle-play-pause",
        "media.next",
        "media.seek",
        "media.raise-player",
        "app.open-weather",
        "app.open-calendar",
        "dock.show-callout",
        "dock.dismiss-callout",
        "dock.show-overlay",
        "dock.dismiss-overlay",
        "dock.open-settings",
        "shell.play-sound",
        "shell.notify",
        "shell.open-file",
        "desktop.open-entry",
        "desktop.rename-entry",
        "desktop.show-entry-menu",
        "desktop.set-category"
    ]

    signal dockCalloutRequested(var payload)
    signal dockCalloutDismissRequested(string cardId)
    signal dockCalloutActionTriggered(string cardId, string actionId)
    signal dockOverlayRequested(var payload)
    signal dockOverlayDismissRequested(string cardId)
    signal dockSettingsRequested(var payload)
    signal desktopEntryMenuRequested(string output, string path, real sceneX, real sceneY)
    signal desktopRenameRequested(string output, string path, string name)

    function triggerCalloutAction(cardId, actionId) {
        dockCalloutActionTriggered(String(cardId ?? ""), String(actionId ?? ""))
    }

    readonly property string _alertSoundPath:
        decodeURIComponent(String(Qt.resolvedUrl("sounds/alert.wav")).replace(/^file:\/\//, ""))
    readonly property string _breakEndSoundPath:
        decodeURIComponent(String(Qt.resolvedUrl("sounds/break-end.wav")).replace(/^file:\/\//, ""))

    property double _lastSoundPlayMs: 0
    property string _activeSoundPath: ""
    property string _pendingSoundPath: ""
    property bool _pendingSoundIgnoreDnd: false
    property bool _soundIgnoreDnd: false
    property Process _soundProc: Process {
        onExited: {
            host._soundDeadlineTimer.stop()
            host._soundIgnoreDnd = false
            host._activeSoundPath = ""
            const nextPath = host._pendingSoundPath
            const nextIgnoreDnd = host._pendingSoundIgnoreDnd
            host._pendingSoundPath = ""
            host._pendingSoundIgnoreDnd = false
            if (nextPath.length > 0) {
                Qt.callLater(() => {
                    if (!host._soundProc.running)
                        host._launchSoundProcess(nextPath, nextIgnoreDnd)
                })
            }
        }
    }
    property Timer _soundDeadlineTimer: Timer {
        interval: 5500
        onTriggered: {
            if (host._soundProc.running)
                host._soundProc.running = false
        }
    }
    property Connections _soundDndConn: Connections {
        target: NotificationPolicyService
        function onDoNotDisturbEnabledChanged() {
            if (NotificationPolicyService.doNotDisturbEnabled && host._soundProc.running && !host._soundIgnoreDnd) {
                host._pendingSoundPath = ""
                host._pendingSoundIgnoreDnd = false
                host._soundProc.running = false
            }
        }
    }

    function _launchSoundProcess(soundPath, ignoreDnd) {
        _activeSoundPath = soundPath
        _soundIgnoreDnd = Boolean(ignoreDnd)
        _soundProc.command = [
            "sh", "-c",
            "if command -v pw-play >/dev/null 2>&1; then exec pw-play \"$1\"; "
            + "elif command -v paplay >/dev/null 2>&1; then exec paplay \"$1\"; "
            + "elif command -v aplay >/dev/null 2>&1; then exec aplay -q \"$1\"; "
            + "else exit 127; fi",
            "kos-widget-sound",
            soundPath
        ]
        _soundProc.running = true
        _soundDeadlineTimer.restart()
    }

    property var _notifyQueue: []
    property Process _notifyProc: Process {
        onExited: host._drainNotifyQueue()
    }

    function _drainNotifyQueue() {
        if (_notifyProc.running || _notifyQueue.length === 0) return
        const job = _notifyQueue.shift()
        const cmd = ["notify-send", "-a", job.appName, "-u", job.urgency]
        if (job.category.length > 0) {
            cmd.push("-c")
            cmd.push(job.category)
        }
        cmd.push("--")
        cmd.push(job.title)
        cmd.push(job.body)
        _notifyProc.command = cmd
        _notifyProc.running = true
    }

    function hasAction(actionName) {
        return supportedActions.indexOf(String(actionName ?? "")) >= 0
    }

    // ── Shared reactive ticks & revisions ─────────────────────────────────

    property date now: new Date()
    property string _todayKey: ActivityUsageService.dayKey(Date.now())
    property int mediaArtworkRevision: 0
    property int _mediaPositionRevision: 0

    readonly property url _activeMediaArtworkUrl: {
        const metaRev = MediaService.metadataRevision
        return MediaService.activePlayer?.trackArtUrl ?? ""
    }

    // Shared asynchronous palette extractor for the active MPRIS track cover.
    // transitionDuration is 0 here so snapshots emit settled hex colors once
    // per track change while card shells handle smooth ColorAnimation.
    property ArtworkColorSource _mediaArtworkColors: ArtworkColorSource {
        source: host._activeMediaArtworkUrl
        transitionDuration: 0
        onReadyChanged: host.mediaArtworkRevision++
        onPrimaryChanged: host.mediaArtworkRevision++
        onSecondaryChanged: host.mediaArtworkRevision++
    }

    property Timer _clockTimer: Timer {
        interval: 1000
        repeat: true
        running: true
        onTriggered: {
            const nextNow = new Date()
            host.now = nextNow
            const nextDay = ActivityUsageService.dayKey(nextNow.getTime())
            if (nextDay !== host._todayKey)
                host._todayKey = nextDay
        }
    }

    property Timer _mediaPositionTimer: Timer {
        interval: 1000
        repeat: true
        running: Boolean(MediaService.activePlayer && MediaService.activePlayer.isPlaying)
        onTriggered: {
            if (MediaService.activePlayer && MediaService.activePlayer.positionSupported)
                MediaService.activePlayer.positionChanged()
            host._mediaPositionRevision++
        }
    }

    // ── Appearance context (including Material dynamic palette) ───────────
    // Every widget receives this object via `appearance` (in both live desktop
    // instances and gallery previews). Material widgets select an outer shape
    // via `surfaceShape` (host-owned background color, opacity and blur) and
    // read `appearance.palette` to color foreground elements consistently.

    readonly property var widgetAppearance: {
        const colorRev = AppearanceTokens.colorRevision
        const c = AppearanceTokens.colors
        return {
            isDark: AppearanceTokens.isDarkTheme,
            textScale: AppearanceTokens.typography.textScale,
            foreground: AppearanceTokens.surface.widgetForeground,
            transparent: AppearanceConfigService.widgetStyle === "glass"
                && !AppearanceTokens.surface.paintInQml,
            style: AppearanceTokens.isMaterial ? "material" : "macos",
            locale: host.locale,
            palette: {
                primary: String(c.primary),
                onPrimary: String(c.primaryForeground),
                primaryContainer: String(c.primaryContainer),
                onPrimaryContainer: String(c.primaryContainerForeground),
                secondary: String(c.secondary),
                onSecondary: String(c.secondaryForeground),
                secondaryContainer: String(c.secondaryContainer),
                onSecondaryContainer: String(c.secondaryContainerForeground),
                tertiary: String(c.tertiary),
                tertiaryContainer: String(c.tertiaryContainer),
                onTertiaryContainer: String(c.tertiaryContainerForeground),
                background: String(c.background),
                surface: String(c.surface),
                surfaceContainerLow: String(c.surfaceContainerLow),
                surfaceContainer: String(c.surfaceContainer),
                surfaceContainerHigh: String(c.surfaceContainerHigh),
                surfaceContainerHighest: String(c.surfaceContainerHighest),
                layer0: String(c.layer0),
                layer1: String(c.layer1),
                layer2: String(c.layer2),
                layer3: String(c.layer3),
                layer4: String(c.layer4),
                onSurface: String(c.surfaceForeground),
                onSurfaceVariant: String(c.surfaceVariantForeground),
                outline: String(c.outline),
                outlineVariant: String(c.outlineVariant),
                error: String(c.error),
                scrim: String(c.scrim)
            }
        }
    }

    // ── R1: Reactive read-only data snapshots ─────────────────────────────
    // Every snapshot is a plain serializable object with an explicit `status`
    // ("ready" | "idle" | "loading" | "unavailable").

    readonly property var clock: clockSnapshot()
    readonly property var media: mediaNowPlayingSnapshot()
    readonly property var weather: weatherCurrentSnapshot()
    readonly property var system: systemMetricsSnapshot()
    readonly property var activity: activityUsageSnapshot()
    readonly property var pim: pimSnapshot()
    readonly property var pointer: ({
        available: WindowService.globalPointerValid,
        x: WindowService.globalPointerX,
        y: WindowService.globalPointerY
    })

    function clockSnapshot() {
        const d = host.now
        return {
            status: "ready",
            timestampMs: d.getTime(),
            isoDate: Qt.formatDate(d, "yyyy-MM-dd"),
            time24h: Qt.formatTime(d, "HH:mm"),
            time12h: Qt.formatTime(d, "h:mm AP"),
            hours: d.getHours(),
            minutes: d.getMinutes(),
            seconds: d.getSeconds(),
            weekday: d.getDay()
        }
    }

    function mediaNowPlayingSnapshot() {
        const metaRev = MediaService.metadataRevision
        const artRev = host.mediaArtworkRevision
        const posRev = host._mediaPositionRevision
        const player = MediaService.activePlayer
        if (!player) {
            return {
                status: "idle",
                hasPlayer: false,
                playing: false,
                loading: false,
                title: "",
                artist: "",
                album: "",
                artworkUrl: "",
                artworkColors: { ready: false, primary: "", secondary: "" },
                positionSeconds: 0,
                lengthSeconds: 0,
                canPrevious: false,
                canTogglePlayPause: false,
                canNext: false,
                canSeek: false,
                canRaise: false,
                lyric: ""
            }
        }
        const lengthSeconds = (player.lengthSupported && player.length > 0)
            ? Math.floor(player.length) : 0
        const positionSeconds = Math.max(0, Math.floor(player.position ?? 0))
        const artUrl = String(player.trackArtUrl ?? "")
        const colorsReady = artUrl.length > 0 && Boolean(host._mediaArtworkColors.ready)
        return {
            status: "ready",
            hasPlayer: true,
            playing: Boolean(player.isPlaying),
            loading: Boolean(MediaService.loading),
            title: String(player.trackTitle ?? ""),
            artist: String(player.trackArtist ?? ""),
            album: String(player.trackAlbum ?? ""),
            artworkUrl: artUrl,
            artworkColors: {
                ready: colorsReady,
                primary: colorsReady ? String(host._mediaArtworkColors.primary) : "",
                secondary: colorsReady ? String(host._mediaArtworkColors.secondary) : ""
            },
            positionSeconds: positionSeconds,
            lengthSeconds: lengthSeconds,
            canPrevious: Boolean(player.canGoPrevious),
            canTogglePlayPause: Boolean(player.canTogglePlaying),
            canNext: Boolean(player.canGoNext),
            canSeek: Boolean(player.canSeek && player.positionSupported),
            canRaise: Boolean(player.canRaise || player.desktopEntry),
            lyric: String(MediaService.currentLyric ?? "")
        }
    }

    function weatherCurrentSnapshot() {
        const status = WeatherService.ready ? "ready"
            : (WeatherService.status === "loading" ? "loading" : "unavailable")
        const forecast = Array.isArray(WeatherService.forecastDays)
            ? WeatherService.forecastDays.slice(0, 7).map((day, idx) => ({
                date: String(day?.date ?? ""),
                label: String(WeatherService.forecastLabel
                    ? WeatherService.forecastLabel(day?.date, idx) : ""),
                code: Number(day?.code ?? -1),
                symbol: String(WeatherService.conditionSymbol
                    ? WeatherService.conditionSymbol(day?.code ?? -1, true) : ""),
                high: day?.high ?? null,
                low: day?.low ?? null
            }))
            : []
        return {
            status: status,
            available: Boolean(WeatherService.available),
            loading: Boolean(WeatherService.loading),
            locationId: String(WeatherService.location?.id ?? ""),
            locationName: String(WeatherService.location?.name ?? ""),
            temperature: WeatherService.current?.temperature ?? null,
            temperatureText: String(WeatherService.temperature ?? ""),
            weatherCode: Number(WeatherService.weatherCode ?? -1),
            isDay: WeatherService.isDay !== false,
            conditionSymbol: String(WeatherService.conditionSymbol
                ? WeatherService.conditionSymbol(WeatherService.weatherCode, WeatherService.isDay) : ""),
            conditionText: String(WeatherService.conditionText
                ? WeatherService.conditionText(WeatherService.weatherCode) : ""),
            humidity: String(WeatherService.humidity ?? ""),
            windSpeed: String(WeatherService.windSpeed ?? ""),
            units: String(WeatherService.units ?? "metric"),
            apparentTemperature: String(WeatherService.apparentTemperature ?? ""),
            sunriseTime: String(WeatherService.sunriseTime ?? ""),
            sunsetTime: String(WeatherService.sunsetTime ?? ""),
            errorMessage: String(WeatherService.errorMessage ?? ""),
            sourceMessage: String(WeatherService.sourceMessage ?? ""),
            daily: Array.isArray(WeatherService.daily) ? WeatherService.daily.slice(0, 7) : [],
            forecastDays: forecast
        }
    }

    function systemMetricsSnapshot() {
        return {
            status: MetricsService.ready ? "ready" : "unavailable",
            cpuUsage: Number(MetricsService.cpuUsage ?? 0),
            cpuFrequencyMhz: Number(MetricsService.cpuFrequencyMhz ?? 0),
            memoryUsedBytes: Number(MetricsService.memoryUsedBytes ?? 0),
            memoryTotalBytes: Number(MetricsService.memoryTotalBytes ?? 0),
            diskUsedBytes: Number(MetricsService.diskUsedBytes ?? 0),
            diskTotalBytes: Number(MetricsService.diskTotalBytes ?? 0),
            temperatureMilliC: Number(MetricsService.currentMilliC ?? -1),
            temperatureMaxMilliC: Number(MetricsService.maximum5MinuteMilliC ?? -1),
            cpuHistory: Array.isArray(MetricsService.cpuHistoryValues)
                ? MetricsService.cpuHistoryValues.slice() : [],
            memoryHistory: Array.isArray(MetricsService.memoryHistoryValues)
                ? MetricsService.memoryHistoryValues.slice() : [],
            frequencyHistory: Array.isArray(MetricsService.frequencyHistoryValues)
                ? MetricsService.frequencyHistoryValues.slice() : []
        }
    }

    function activityUsageSnapshot() {
        const todayKey = host._todayKey
        const apps = []
        const rows = ActivityUsageService.todayApps()
        for (let i = 0; i < rows.length && apps.length < 12; ++i) {
            const row = host.activityAppRow(rows[i])
            if (row)
                apps.push(row)
        }
        return {
            status: ActivityUsageService.ready ? "ready" : "unavailable",
            todayKey: todayKey,
            todayUptimeSeconds: Number(ActivityUsageService.uptimeByDay?.[todayKey] ?? 0),
            recentUptimeDays: ActivityUsageService.recentUptimeDays(60),
            todayApps: apps
        }
    }

    // The data service keeps today's app ledger until the day rolls over, so a
    // row (and the icon source captured while the app was foreground) outlives
    // the application it belongs to. Resolve every row against the live
    // catalogue instead of trusting that snapshot: a row must leave the widget
    // as soon as its desktop entry disappears, and a retired theme icon must
    // never reach the icon provider, whose missing-image reply is a black/purple
    // checkerboard rather than an image error.
    function activityAppRow(item) {
        const id = String(item?.id ?? "").trim()
        if (!id)
            return null
        // Reading these revisions makes `host.activity` re-evaluate when the
        // installed-app catalogue, an icon override or the icon theme changes.
        const catalogRevision = AppPresentationService.catalogRevision
        const presentationRevision = AppPresentationService.revision
        const iconThemeRevision = IconThemeReloadService.revision
        const entry = AppPresentationService.entryFor(id)
        // The catalogue model exists before its synchronous first scan. Its
        // length is not a readiness signal: an empty scan is still loaded.
        const catalogLoaded = ActivityAppRows.catalogIsLoaded(
            DesktopEntries.applications)
        if (!ActivityAppRows.shouldKeepRow(!!entry, catalogLoaded))
            return null
        let name = String(item?.name || id)
        let icon = String(item?.icon ?? "")
        if (entry) {
            const presentation = AppPresentationService.descriptor(entry, id)
            name = presentation.displayName || name
            icon = presentation.iconSource
        }
        return {
            id: id,
            name: name,
            // Probe resolution exactly like the icon provider
            // (QIcon::fromTheme). hasThemeIcon rejects theme fallback names
            // such as helium-browser -> helium that the provider renders.
            icon: ActivityAppRows.usableIconSource(icon,
                themeName => SystemIconResolver.canResolveThemeIcon(themeName)),
            seconds: Number(item?.seconds ?? 0)
        }
    }

    function pimSnapshot() {
        const rev = PimWidgetService.revision
        const state = String(PimWidgetService.state || "unavailable")
        const status = PimWidgetService.ready ? "ready"
            : (state === "loading" ? "loading" : "unavailable")
        return {
            status: status,
            available: Boolean(PimWidgetService.available),
            ready: Boolean(PimWidgetService.ready),
            cached: Boolean(PimWidgetService.cached),
            today: String(PimWidgetService.today ?? ""),
            errorMessage: String(PimWidgetService.errorMessage ?? ""),
            todayEvents: PimWidgetService.eventsForToday(20),
            pendingTodos: PimWidgetService.pendingTodos(50)
        }
    }

    // ── Desktop files snapshot (apiRevision 3) ────────────────────────────
    // The grouped desktop view is an official widget package, so the desktop
    // file model crosses the same host boundary as the other R1 sources. The
    // snapshot is scoped to one output because widgets are authored per
    // output; entries mirror the live data-service fields and the desktop
    // display preferences.
    function desktopFolderCustomizations() {
        try {
            const parsed = JSON.parse(DesktopFilesService.layout.folderCustomJson)
            return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : ({})
        } catch (_) { return ({}) }
    }

    function desktopSnapshot(output) {
        const layout = DesktopFilesService.layout
        const showExtensions = layout.showExtensions !== false
        const iconSize = Number(layout.iconSize) || 56
        const selectedCategory = String(layout.groupSelectedCategory || "shortcuts")
        const folderCustomizations = desktopFolderCustomizations()
        const rawEntries = DesktopFilesService.entriesForOutput(output)
        const entries = []
        for (let i = 0; i < rawEntries.length; ++i) {
            const entry = rawEntries[i]
            if (!entry || !entry.path) continue
            entries.push({
                path: String(entry.path),
                name: String(entry.name ?? ""),
                title: String(entry.title ?? ""),
                kind: String(entry.kind ?? "file"),
                mimeType: String(entry.mimeType ?? ""),
                icon: String(entry.icon ?? ""),
                modifiedAt: Number(entry.modifiedAt) || 0,
                output: String(entry.output ?? "")
            })
        }
        return {
            status: DesktopFilesService.ready ? "ready" : "loading",
            output: String(output ?? ""),
            showExtensions: showExtensions,
            iconSize: iconSize,
            selectedCategory: selectedCategory,
            folderCustomizations: folderCustomizations,
            entries: entries
        }
    }

    function _desktopEntry(path, output) {
        const target = String(path ?? "")
        if (!target) return null
        const entries = output
            ? DesktopFilesService.entriesForOutput(output)
            : (DesktopFilesService.entries ?? [])
        for (let i = 0; i < entries.length; ++i) {
            if (String(entries[i]?.path ?? "") === target)
                return entries[i]
        }
        return null
    }

    function _desktopOutputFor(payload) {
        const explicit = String(payload?.output ?? "").trim()
        if (explicit.length > 0) return explicit
        return String(ScreenLifecycle.activeScreen?.name ?? "")
    }

    // ── R11: Reverse action channel (Widget -> Host) ──────────────────────
    // Synchronous structured result:
    //   { ok: bool, code: string, message: string }
    // Codes:
    //   "ok"                — dispatched to host service
    //   "unknown-action"    — action name not in the host enum
    //   "unavailable"       — target player/service/app is currently absent
    //   "invalid-argument"  — payload failed host validation
    function invokeAction(actionName, payload) {
        const name = String(actionName ?? "")
        switch (name) {
        case "media.previous":
            if (!MediaService.activePlayer || !MediaService.activePlayer.canGoPrevious)
                return { ok: false, code: "unavailable", message: "No controllable player for previous track" }
            MediaService.previous()
            return { ok: true, code: "ok", message: "" }

        case "media.toggle-play-pause":
            if (!MediaService.activePlayer || !MediaService.activePlayer.canTogglePlaying)
                return { ok: false, code: "unavailable", message: "No controllable player for play/pause" }
            MediaService.togglePlayPause()
            return { ok: true, code: "ok", message: "" }

        case "media.next":
            if (!MediaService.activePlayer || !MediaService.activePlayer.canGoNext)
                return { ok: false, code: "unavailable", message: "No controllable player for next track" }
            MediaService.next()
            return { ok: true, code: "ok", message: "" }

        case "media.seek": {
            const player = MediaService.activePlayer
            if (!player || !player.canSeek || !player.positionSupported
                    || !player.lengthSupported || !(player.length > 0))
                return { ok: false, code: "unavailable", message: "Active player does not support seeking" }
            const pos = Number(payload?.positionSeconds)
            if (!Number.isFinite(pos) || pos < 0)
                return { ok: false, code: "invalid-argument", message: "positionSeconds must be a non-negative number" }
            player.position = Math.max(0, Math.min(player.length, pos))
            player.positionChanged()
            host._mediaPositionRevision++
            return { ok: true, code: "ok", message: "" }
        }

        case "media.raise-player":
            return _raiseActiveMediaPlayer()

        case "app.open-weather": {
            const opts = _sanitizeOpenWeatherPayload(payload)
            if (opts === null)
                return { ok: false, code: "invalid-argument", message: "Invalid weather open payload" }
            IndependentAppWidgetService.open("weather", opts)
            return { ok: true, code: "ok", message: "" }
        }

        case "app.open-calendar": {
            const opts = _sanitizeOpenCalendarPayload(payload)
            if (opts === null)
                return { ok: false, code: "invalid-argument", message: "Invalid calendar open payload" }
            IndependentAppWidgetService.open("calendar", opts)
            return { ok: true, code: "ok", message: "" }
        }

        case "dock.show-callout": {
            const callout = _sanitizeDockCalloutPayload(payload)
            if (callout === null)
                return { ok: false, code: "invalid-argument", message: "Invalid callout payload" }
            dockCalloutRequested(callout)
            return { ok: true, code: "ok", message: "" }
        }

        case "dock.dismiss-callout": {
            const cardId = String(payload?.cardId ?? "").trim()
            if (cardId.length === 0)
                return { ok: false, code: "invalid-argument", message: "Missing cardId" }
            dockCalloutDismissRequested(cardId)
            return { ok: true, code: "ok", message: "" }
        }

        case "dock.show-overlay": {
            const overlay = _sanitizeDockOverlayPayload(payload)
            if (overlay === null)
                return { ok: false, code: "invalid-argument", message: "Invalid overlay payload" }
            dockOverlayRequested(overlay)
            return { ok: true, code: "ok", message: "" }
        }

        case "dock.dismiss-overlay": {
            const cardId = String(payload?.cardId ?? "").trim()
            if (cardId.length === 0)
                return { ok: false, code: "invalid-argument", message: "Missing cardId" }
            dockOverlayDismissRequested(cardId)
            return { ok: true, code: "ok", message: "" }
        }

        case "dock.open-settings": {
            const req = _sanitizeDockSettingsPayload(payload)
            if (req === null)
                return { ok: false, code: "invalid-argument", message: "Invalid dock settings payload" }
            dockSettingsRequested(req)
            return { ok: true, code: "ok", message: "" }
        }

        case "shell.play-sound": {
            const req = _sanitizePlaySoundPayload(payload)
            if (req === null)
                return { ok: false, code: "invalid-argument", message: "Invalid play-sound payload" }
            if (!req.ignoreDnd
                    && typeof NotificationPolicyService !== "undefined"
                    && NotificationPolicyService.doNotDisturbEnabled)
                return { ok: false, code: "unavailable", message: "Sound suppressed by Do Not Disturb" }
            const soundPath = (req.tone === "break-end" || req.tone === "complete")
                ? _breakEndSoundPath : _alertSoundPath
            const highPriority = req.ignoreDnd || req.tone === "break-end" || req.tone === "complete"
            const nowMs = Date.now()
            if (!highPriority && (nowMs - _lastSoundPlayMs) < 600)
                return { ok: false, code: "unavailable", message: "Sound throttled" }
            if (_soundProc.running) {
                if (!req.ignoreDnd && _activeSoundPath === soundPath && (nowMs - _lastSoundPlayMs) < 600)
                    return { ok: true, code: "ok", message: "" }
                if (highPriority) {
                    _pendingSoundPath = soundPath
                    _pendingSoundIgnoreDnd = req.ignoreDnd
                    _soundProc.running = false
                    _lastSoundPlayMs = nowMs
                    return { ok: true, code: "ok", message: "" }
                }
                return { ok: false, code: "unavailable", message: "Sound playback busy" }
            }
            _lastSoundPlayMs = nowMs
            _launchSoundProcess(soundPath, req.ignoreDnd)
            return { ok: true, code: "ok", message: "" }
        }

        case "shell.notify": {
            const n = _sanitizeNotifyPayload(payload)
            if (n === null)
                return { ok: false, code: "invalid-argument", message: "Invalid notification payload" }
            if (n.urgency !== "critical"
                    && typeof NotificationPolicyService !== "undefined"
                    && NotificationPolicyService.doNotDisturbEnabled)
                return { ok: false, code: "unavailable", message: "Suppressed by Do Not Disturb" }
            _notifyQueue.push(n)
            _drainNotifyQueue()
            return { ok: true, code: "ok", message: "" }
        }

        case "shell.open-file": {
            if (!payload || typeof payload !== "object" || Array.isArray(payload))
                return { ok: false, code: "invalid-argument", message: "Invalid file payload" }
            const cardId = String(payload.cardId ?? "").trim()
            const fileName = String(payload.fileName ?? "").trim()
            const defContent = payload.defaultContent !== undefined && payload.defaultContent !== null
                ? String(payload.defaultContent) : ""
            if (!WidgetUserDataService.openInEditor(cardId, fileName, defContent))
                return { ok: false, code: "invalid-argument", message: "Invalid widget data file path" }
            return { ok: true, code: "ok", message: "" }
        }

        case "desktop.open-entry": {
            if (!payload || typeof payload !== "object" || Array.isArray(payload))
                return { ok: false, code: "invalid-argument", message: "Invalid desktop entry payload" }
            const output = _desktopOutputFor(payload)
            const entry = _desktopEntry(payload.path, output)
            if (!entry)
                return { ok: false, code: "unavailable", message: "Desktop entry not found" }
            DesktopFilesService.openEntry(entry)
            return { ok: true, code: "ok", message: "" }
        }

        case "desktop.rename-entry": {
            if (!payload || typeof payload !== "object" || Array.isArray(payload))
                return { ok: false, code: "invalid-argument", message: "Invalid desktop rename payload" }
            const output = _desktopOutputFor(payload)
            const entry = _desktopEntry(payload.path, output)
            if (!entry)
                return { ok: false, code: "unavailable", message: "Desktop entry not found" }
            const name = String(payload.name ?? "").trim()
            if (!DesktopFilesService.validName(name))
                return { ok: false, code: "invalid-argument", message: "Name cannot be empty and cannot contain /" }
            if (name !== String(entry.name ?? "")) {
                const directory = String(DesktopFilesService.directory ?? "")
                const target = directory + "/" + name
                const entries = DesktopFilesService.entriesForOutput(output)
                for (let i = 0; i < entries.length; ++i) {
                    if (String(entries[i]?.path ?? "") === target)
                        return { ok: false, code: "invalid-argument", message: "That name is already in use" }
                }
            }
            host.desktopRenameRequested(output, String(entry.path), name)
            return { ok: true, code: "ok", message: "" }
        }

        case "desktop.show-entry-menu": {
            if (!payload || typeof payload !== "object" || Array.isArray(payload))
                return { ok: false, code: "invalid-argument", message: "Invalid desktop menu payload" }
            const output = _desktopOutputFor(payload)
            const entry = _desktopEntry(payload.path, output)
            if (!entry)
                return { ok: false, code: "unavailable", message: "Desktop entry not found" }
            const sceneX = Number(payload.x)
            const sceneY = Number(payload.y)
            if (!Number.isFinite(sceneX) || !Number.isFinite(sceneY))
                return { ok: false, code: "invalid-argument", message: "Invalid menu position" }
            host.desktopEntryMenuRequested(output,
                String(entry.path), sceneX, sceneY)
            return { ok: true, code: "ok", message: "" }
        }

        case "desktop.set-category": {
            if (!payload || typeof payload !== "object" || Array.isArray(payload))
                return { ok: false, code: "invalid-argument", message: "Invalid category payload" }
            const category = String(payload.category ?? "")
            if (DesktopGroups.CATEGORY_ORDER.indexOf(category) < 0)
                return { ok: false, code: "invalid-argument", message: "Unknown desktop category" }
            DesktopFilesService.setGroupSelectedCategory(category)
            return { ok: true, code: "ok", message: "" }
        }
        }
        return { ok: false, code: "unknown-action", message: "Unsupported host action: " + name }
    }

    function _raiseActiveMediaPlayer() {
        const player = MediaService.activePlayer
        if (!player) {
            if (AppActionService.launchById("listenfree", []))
                return { ok: true, code: "ok", message: "" }
            return { ok: false, code: "unavailable", message: "No active media player" }
        }
        if (player.canRaise) {
            player.raise()
            return { ok: true, code: "ok", message: "" }
        }
        const windows = player.desktopEntry
            ? WindowService.windowsForApp(player.desktopEntry) : []
        if (windows.length > 0) {
            WindowService.activateWindow(windows[0].windowId)
            return { ok: true, code: "ok", message: "" }
        }
        if (player.desktopEntry && AppActionService.launchById(player.desktopEntry, [])) {
            return { ok: true, code: "ok", message: "" }
        }
        return { ok: false, code: "unavailable", message: "Active player window cannot be raised" }
    }

    function _sanitizeOpenWeatherPayload(payload) {
        if (payload === undefined || payload === null) return ({})
        if (typeof payload !== "object" || Array.isArray(payload)) return null
        const out = ({})
        if (payload.location !== undefined) {
            if (typeof payload.location !== "string" || payload.location.length > 128) return null
            out.location = payload.location
        }
        return out
    }

    function _sanitizeOpenCalendarPayload(payload) {
        if (payload === undefined || payload === null) return ({})
        if (typeof payload !== "object" || Array.isArray(payload)) return null
        const out = ({})
        if (payload.view !== undefined) {
            if (["day", "week", "month", "year", "todo", "today", "reminders"].indexOf(payload.view) < 0)
                return null
            out.view = payload.view
        }
        if (payload.item !== undefined) {
            if (typeof payload.item !== "string" || payload.item.length > 128) return null
            out.item = payload.item
        }
        return out
    }

    function _sanitizeDockCalloutPayload(payload) {
        if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null
        const cardId = String(payload.cardId ?? "").trim()
        if (!WidgetUserDataService.isValidCardId(cardId)) return null
        const title = String(payload.title ?? "").trim().slice(0, 80)
        const message = String(payload.message ?? "").trim().slice(0, 260)
        if (title.length === 0 && message.length === 0) return null
        const tone = ["neutral", "accent", "positive", "warning", "easter"].indexOf(String(payload.tone ?? "")) >= 0
            ? String(payload.tone) : "accent"
        const style = payload.style === "speech" ? "speech" : "alert"
        const rawTail = Number(payload.tailRatio)
        const tailRatio = Number.isFinite(rawTail) ? Math.max(0.12, Math.min(0.88, rawTail)) : 0.24
        const rawDur = Number(payload.durationMs)
        const durationMs = Number.isFinite(rawDur) && rawDur > 0
            ? Math.max(1500, Math.min(60000, Math.round(rawDur))) : 6000
        const actions = []
        if (Array.isArray(payload.actions)) {
            for (let i = 0; i < payload.actions.length && actions.length < 3; ++i) {
                const a = payload.actions[i]
                if (!a || typeof a !== "object") continue
                const id = String(a.id ?? "").trim().slice(0, 48)
                const label = String(a.label ?? "").trim().slice(0, 32)
                if (id.length === 0 || label.length === 0) continue
                const aTone = ["neutral", "accent", "positive", "warning"].indexOf(String(a.tone ?? "")) >= 0
                    ? String(a.tone) : "neutral"
                actions.push({ id: id, label: label, tone: aTone, keepOpen: Boolean(a.keepOpen) })
            }
        }
        return {
            cardId: cardId,
            style: style,
            tailRatio: tailRatio,
            title: title,
            message: message,
            category: String(payload.category ?? "").trim().slice(0, 32),
            badgeText: String(payload.badgeText ?? "").trim().slice(0, 24),
            tone: tone,
            durationMs: durationMs,
            sticky: Boolean(payload.sticky),
            forceShow: Boolean(payload.forceShow),
            actions: actions
        }
    }

    function _sanitizeDockOverlayPayload(payload) {
        if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null
        const cardId = String(payload.cardId ?? "").trim()
        if (!WidgetUserDataService.isValidCardId(cardId)) return null
        const validPhases = ["breakDue", "shortBreak", "longBreak", "done", "preview"]
        const phase = validPhases.indexOf(String(payload.phase ?? "")) >= 0
            ? String(payload.phase) : "breakDue"
        const tone = ["neutral", "accent", "positive", "warning"].indexOf(String(payload.tone ?? "")) >= 0
            ? String(payload.tone) : "positive"
        const rawTotal = Number(payload.totalMs)
        const totalMs = Number.isFinite(rawTotal) && rawTotal > 0
            ? Math.max(1000, Math.min(7200000, Math.round(rawTotal))) : 20000
        const rawEnd = Number(payload.endMs)
        const endMs = Number.isFinite(rawEnd) && rawEnd > 0 ? rawEnd : 0
        const rawRem = Number(payload.remainingSec)
        const remainingSec = Number.isFinite(rawRem) && rawRem >= 0 ? Math.round(rawRem) : 0
        const rawAutoClose = Number(payload.autoCloseMs)
        const autoCloseMs = Number.isFinite(rawAutoClose) && rawAutoClose > 0
            ? Math.max(400, Math.min(15000, Math.round(rawAutoClose))) : 0
        const actions = []
        if (Array.isArray(payload.actions)) {
            for (let i = 0; i < payload.actions.length && actions.length < 3; ++i) {
                const a = payload.actions[i]
                if (!a || typeof a !== "object") continue
                const id = String(a.id ?? "").trim().slice(0, 48)
                const label = String(a.label ?? "").trim().slice(0, 32)
                if (id.length === 0 || label.length === 0) continue
                const aTone = ["neutral", "accent", "positive", "warning"].indexOf(String(a.tone ?? "")) >= 0
                    ? String(a.tone) : "neutral"
                actions.push({ id: id, label: label, tone: aTone, keepOpen: Boolean(a.keepOpen) })
            }
        }
        return {
            cardId: cardId,
            phase: phase,
            isLong: Boolean(payload.isLong),
            endMs: endMs,
            totalMs: totalMs,
            remainingSec: remainingSec,
            badgeText: String(payload.badgeText ?? "").trim().slice(0, 32),
            title: String(payload.title ?? "").trim().slice(0, 100),
            message: String(payload.message ?? "").trim().slice(0, 300),
            tone: tone,
            roundCompleted: Math.max(0, Math.min(12, Math.round(Number(payload.roundCompleted ?? 0) || 0))),
            roundTotal: Math.max(0, Math.min(12, Math.round(Number(payload.roundTotal ?? 0) || 0))),
            autoCloseMs: autoCloseMs,
            showNextTipButton: payload.showNextTipButton !== false,
            actions: actions
        }
    }

    function _sanitizeDockSettingsPayload(payload) {
        if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null
        const cardId = String(payload.cardId ?? "").trim()
        const instanceId = String(payload.instanceId ?? "").trim()
        const settingsEntry = String(payload.settingsEntry ?? "").trim()
        if (cardId.length === 0 || instanceId.length === 0 || settingsEntry.length === 0) return null
        return {
            cardId: cardId,
            packageId: String(payload.packageId ?? cardId).trim(),
            instanceId: instanceId,
            settingsEntry: settingsEntry,
            revision: String(payload.revision ?? ""),
            title: String(payload.title ?? cardId).trim().slice(0, 80)
        }
    }

    function _sanitizePlaySoundPayload(payload) {
        if (payload === undefined || payload === null)
            return { tone: "alert", ignoreDnd: false }
        if (typeof payload !== "object" || Array.isArray(payload))
            return null
        const rawTone = String(payload.tone ?? "alert").trim()
        const tone = ["alert", "break-start", "break-end", "complete"].indexOf(rawTone) >= 0
            ? rawTone : "alert"
        return {
            tone: tone,
            ignoreDnd: Boolean(payload.ignoreDnd)
        }
    }

    function _sanitizeNotifyPayload(payload) {
        if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null
        const title = String(payload.title ?? "").trim().slice(0, 120)
        const body = String(payload.body ?? "").trim().slice(0, 400)
        if (title.length === 0 && body.length === 0) return null
        const urgency = ["low", "normal", "critical"].indexOf(String(payload.urgency ?? "")) >= 0
            ? String(payload.urgency) : "normal"
        const appName = String(payload.appName ?? "NextKde").trim().slice(0, 64) || "NextKde"
        const category = String(payload.category ?? "").trim().slice(0, 48)
        return { title: title, body: body, urgency: urgency, appName: appName, category: category }
    }
}
