pragma Singleton
import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.weather
import "../../../Kos/Ui"
import "../../../shared/qml/i18n"
import "ActivityAppRows.mjs" as ActivityAppRows

// Host-provided read-only data snapshots (R1), palette/appearance context, and
// reverse action dispatcher (R11) for package-backed desktop widgets.
//
// Widgets run in-process under a user-audited trust model (no runtime sandbox
// or per-capability permission gate). This singleton is exposed to every live
// widget instance through a read-only `host` proxy so any installed package can
// read live snapshots (`host.clock`, `host.media`, `host.weather`,
// `host.system`, `host.activity`, `host.pim`) and call `host.invokeAction(...)`
// without writing a per-package *WidgetDataService.qml or importing private
// Shell singletons.
QtObject {
    id: host

    // ── SDK version & capability probing ───────────────────────────────────

    readonly property int sdkVersion: 1
    readonly property int apiRevision: 1
    readonly property string locale: String(I18n.language || "en")
    readonly property var availableSources: ["clock", "media", "weather", "system", "activity", "pim", "pointer"]
    readonly property var supportedActions: [
        "media.previous",
        "media.toggle-play-pause",
        "media.next",
        "media.seek",
        "media.raise-player",
        "app.open-weather",
        "app.open-calendar"
    ]

    function hasAction(actionName) {
        return supportedActions.indexOf(String(actionName ?? "")) >= 0
    }

    // ── Shared reactive ticks & revisions ─────────────────────────────────

    property date now: new Date()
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
        onTriggered: host.now = new Date()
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
        const todayKey = ActivityUsageService.dayKey(host.now.getTime())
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
            icon: ActivityAppRows.usableIconSource(icon,
                themeName => Quickshell.hasThemeIcon(themeName)),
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
        }
        return { ok: false, code: "unknown-action", message: "Unsupported host action: " + name }
    }

    function _findWindowForPlayer(player) {
        const dbusBase = String(player?.dbusName ?? "")
            .replace("org.mpris.MediaPlayer2.", "")
            .replace(/\.instance\d+$/i, "")
            .trim()
        const desktopEntry = String(player?.desktopEntry ?? "").trim()
        const identity = String(player?.identity ?? "").trim()
        const candidates = []
        for (const raw of [desktopEntry, dbusBase, dbusBase.split(".")[0], identity]) {
            const v = String(raw || "").trim()
            if (v && candidates.indexOf(v) < 0)
                candidates.push(v)
        }

        // 1. Exact AppIdentityService match against KWin windows
        for (let i = 0; i < candidates.length; i++) {
            const wins = WindowService.windowsForApp(candidates[i])
            if (wins && wins.length > 0)
                return wins[0]
        }

        // 2. Fuzzy match across WindowService.records (appId / wmClass / desktopId / title)
        //    Handles Electron/Qt players whose MPRIS desktopEntry or dbusName
        //    differs slightly from KWin's resourceClass (e.g. YesPlayMusic, SPlayer, KMusic).
        const records = WindowService.records || []
        const tokens = candidates.map(c => c.toLowerCase().replace(/[^a-z0-9]/g, "")).filter(t => t.length >= 3)
        const trackTitle = String(player?.trackTitle ?? "").trim().toLowerCase()
        for (let r = 0; r < records.length; r++) {
            const rec = records[r]
            const haystack = [
                rec?.appId,
                rec?.identity?.desktopId,
                rec?.identity?.canonicalId,
                rec?.identity?.wmClass,
                rec?.identity?.name,
                rec?.title
            ].map(s => String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "")).join(" ")
            for (let t = 0; t < tokens.length; t++) {
                if (haystack.indexOf(tokens[t]) >= 0)
                    return rec
            }
            if (trackTitle.length >= 3 && String(rec?.title ?? "").toLowerCase().indexOf(trackTitle) >= 0)
                return rec
        }
        return null
    }

    function _raiseActiveMediaPlayer() {
        const player = MediaService.activePlayer
        if (!player) {
            if (AppActionService.launchById("listenfree", []))
                return { ok: true, code: "ok", message: "" }
            return { ok: false, code: "unavailable", message: "No active media player" }
        }
        // On Wayland, KWin ignores self-initiated MPRIS Raise() without an XDG
        // activation token. Always prefer compositor-backed WindowService.activateWindow
        // first when a window exists; fall back to player.raise() for tray-hidden apps.
        const win = _findWindowForPlayer(player)
        if (win) {
            WindowService.activateWindow(win.windowId)
            if (player.canRaise)
                player.raise()
            return { ok: true, code: "ok", message: "" }
        }
        if (player.canRaise) {
            player.raise()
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
}
