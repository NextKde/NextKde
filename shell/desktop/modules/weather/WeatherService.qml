pragma Singleton

import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.platform
import qs.desktop.modules.common

// Keep one shell-facing weather source: core data when the app is absent,
// otherwise the uniquely installed app's validated summary.
QtObject {
    id: service

    property var location: ({})
    property var locations: []
    property var current: null
    property var hourly: []
    property var daily: []
    property var airQuality: null
    property string units: "metric"
    property string status: "idle"
    property string errorMessage: ""
    property date fetchedAt: new Date(0)
    property real staleAt: 0
    property real nextRefreshAt: 0
    property real clockNow: Date.now()
    property bool ready: false
    readonly property var appSource: IndependentAppWidgetService.weather
    readonly property bool coreMode: appSource.state === "not-installed"
    readonly property string sourceMessage: IndependentAppWidgetService.feedback("weather")
    property int sourceGeneration: 0
    property string weatherSourceKey: ""
    property bool snapshotPending: false
    property bool snapshotQueued: false
    onAppSourceChanged: {
        sourceGeneration++
        snapshotPending = false
        snapshotQueued = false
        // Poll results are new objects even when the source is unchanged.
        // Keep the last forecast through inspection failures and reconnects;
        // only a confirmed different source invalidates its data.
        // Read the source directly: coreMode's dependent binding may not
        // have reevaluated yet inside this change handler.
        const sourceKey = appSource.state === "not-installed" ? "core"
            : (appSource.sourceToken ? "app:" + appSource.sourceToken : "")
        if (sourceKey !== "") {
            if (weatherSourceKey !== sourceKey)
                clearWeather()
            weatherSourceKey = sourceKey
        } else if (appSource.state === "ambiguous" || appSource.state === "unsupported") {
            weatherSourceKey = ""
            clearWeather()
        }
        if (appSource.state === "not-installed") reload()
        else if (appSource.state === "ready" || appSource.state === "stale")
            applyWeather(appSource.payload || {})
        else {
            status = appSource.state === "loading" ? "loading" : "error"
            errorMessage = IndependentAppWidgetService.feedback("weather")
        }
    }

    function clearWeather() {
        location = ({})
        locations = []
        current = null
        hourly = []
        daily = []
        airQuality = null
        ready = false
        status = "idle"
        errorMessage = ""
        fetchedAt = new Date(0)
        staleAt = 0
        nextRefreshAt = 0
    }

    readonly property string cityName: String(location?.name ?? "--")
    readonly property real latitude: Number(location?.latitude ?? 0)
    readonly property real longitude: Number(location?.longitude ?? 0)
    readonly property bool loading: status === "loading"
    readonly property bool available: current !== null
    readonly property bool stale: available && (status === "loading" || status === "error"
        || (!coreMode && appSource.state !== "ready")
        || (staleAt > 0 && clockNow >= staleAt))
    readonly property string temperature: available
        ? Math.round(Number(current.temperature)) + "°" : "--°"
    readonly property string apparentTemperature: available
        ? Math.round(Number(current.apparentTemperature)) + "°" : "--°"
    readonly property int weatherCode: available ? Number(current.weatherCode) : -1
    readonly property bool isDay: available ? Boolean(current.isDay) : true
    readonly property string humidity: available
        ? Math.round(Number(current.relativeHumidity)) + "%" : "--"
    readonly property string speedUnit: units === "imperial"
        ? (I18n.language === "ru-RU" ? " миль/ч" : " mph")
        : (I18n.language === "ru-RU" ? " км/ч" : " km/h")
    readonly property string windSpeed: available
        ? Math.round(Number(current.windSpeed)) + speedUnit
        : "--"
    readonly property string windDirection: available
        ? Math.round(Number(current.windDirection)) + "°" : "--"
    readonly property string windGust: available && Number.isFinite(Number(current.windGust))
        ? Math.round(Number(current.windGust)) + speedUnit
        : ""
    readonly property string uvIndex: available && Number.isFinite(Number(current.uvIndex))
        ? String(Math.round(Number(current.uvIndex))) : ""
    readonly property string visibility: available && Number.isFinite(Number(current.visibility))
        ? Math.round(Number(current.visibility) / (units === "imperial" ? 1609.344 : 1000))
          + (units === "imperial" ? (I18n.language === "ru-RU" ? " миль" : " mi")
              : (I18n.language === "ru-RU" ? " км" : " km")) : ""
    readonly property string moonPhase: available && Number.isFinite(Number(current.moonPhase))
        ? moonPhaseName(Number(current.moonPhase)) : ""
    readonly property string sunriseTime: dailyTime("sunrise")
    readonly property string sunsetTime: dailyTime("sunset")
    readonly property var forecastDays: {
        const days = []
        const source = Array.isArray(daily) ? daily : []
        for (let index = 0; index < Math.min(7, source.length); index++) {
            const day = source[index]
            days.push({
                date: String(day?.date ?? ""),
                code: Number(day?.weatherCode ?? -1),
                high: Math.round(Number(day?.temperatureMaximum ?? 0)),
                low: Math.round(Number(day?.temperatureMinimum ?? 0))
            })
        }
        return days
    }

    function dailyTime(field) {
        if (!Array.isArray(daily) || daily.length === 0)
            return "--:--"
        const match = String(daily[0]?.[field] ?? "").match(/T(\d{2}:\d{2})/)
        return match ? match[1] : "--:--"
    }

    function moonPhaseName(phase) {
        const names = [I18n.tr("New Moon"), I18n.tr("Waxing Crescent"), I18n.tr("First Quarter"),
            I18n.tr("Waxing Gibbous"), I18n.tr("Full Moon"), I18n.tr("Waning Gibbous"),
            I18n.tr("Last Quarter"), I18n.tr("Waning Crescent")]
        return names[Math.round(((phase % 1) + 1) % 1 * 8) % 8] ?? ""
    }

    function conditionText(code) {
        if (code === 0) return I18n.tr("Clear sky")
        if (code === 1) return I18n.tr("Mostly clear")
        if (code === 2) return I18n.tr("Partly cloudy")
        if (code === 3) return I18n.tr("Overcast")
        if (code === 45 || code === 48) return I18n.tr("Fog")
        if (code >= 51 && code <= 57) return I18n.tr("Drizzle")
        if (code >= 61 && code <= 67) return I18n.tr("Rain")
        if (code >= 71 && code <= 77) return I18n.tr("Snow")
        if (code >= 80 && code <= 82) return I18n.tr("Rain showers")
        if (code >= 85 && code <= 86) return I18n.tr("Snow showers")
        if (code >= 95) return I18n.tr("Thunderstorm")
        return I18n.tr("Unknown weather")
    }

    function conditionSymbol(code, day) {
        if (code === 0) return day ? "☀" : "☾"
        if (code === 1 || code === 2) return day ? "⛅" : "☁"
        if (code === 3) return "☁"
        if (code === 45 || code === 48) return "≋"
        if (code >= 51 && code <= 67) return "☔"
        if (code >= 80 && code <= 82) return "☔"
        if ((code >= 71 && code <= 77) || (code >= 85 && code <= 86)) return "❄"
        if (code >= 95) return "ϟ"
        return "?"
    }

    function forecastLabel(isoDate, index) {
        if (index === 0)
            return I18n.tr("Today")
        if (index === 1)
            return I18n.tr("Tomorrow")
        const weekdays = [I18n.tr("Sun"), I18n.tr("Mon"), I18n.tr("Tue"), I18n.tr("Wed"),
            I18n.tr("Thu"), I18n.tr("Fri"), I18n.tr("Sat")]
        const parsed = new Date(String(isoDate) + "T12:00:00")
        return Number.isNaN(parsed.getTime()) ? String(isoDate) : weekdays[parsed.getDay()]
    }

    function reload() {
        if (appSource.state !== "not-installed") return
        if (snapshotPending) {
            snapshotQueued = true
            return
        }
        snapshotPending = true
        const epoch = sourceGeneration
        DataClient.request("weather.snapshot", {}, function(response) {
            if (!service.coreMode || epoch !== service.sourceGeneration) return
            service.snapshotPending = false
            if (service.snapshotQueued) {
                service.snapshotQueued = false
                service.reload()
                return
            }
            if (!response.ok) {
                status = "error"
                errorMessage = String(response.error?.message ?? I18n.tr("Weather data service is not ready"))
                return
            }
            applyWeather(response.result?.weather ?? {})
        })
    }

    function applyWeather(weather) {
        if (Number(weather.schemaVersion) !== 1)
            return
        const nextUnits = weather.units === "imperial" ? "imperial" : "metric"
        const nextStatus = String(weather.status ?? "idle")
        errorMessage = I18n.tr(String(weather.error ?? ""))
        // A backend may publish an empty reading while it reloads. Retain
        // data only for the same city and units; an explicit empty/idle
        // selection or a changed configuration must still replace it.
        if (available && !weather.current
                && (nextStatus === "loading" || nextStatus === "error")
                && String(weather.location?.id ?? "") !== ""
                && weather.location.id === location.id && nextUnits === units) {
            status = nextStatus
            nextRefreshAt = Number(weather.nextRefreshAt ?? 0)
            return
        }
        location = weather.location ?? ({})
        locations = Array.isArray(weather.locations) ? weather.locations : []
        current = weather.current ?? null
        // Array models recreate their delegates on assignment. Polling the
        // same forecast must not rebuild the desktop's seven-day row.
        const nextHourly = Array.isArray(weather.hourly) ? weather.hourly : []
        const nextDaily = Array.isArray(weather.daily) ? weather.daily : []
        if (JSON.stringify(hourly) !== JSON.stringify(nextHourly))
            hourly = nextHourly
        if (JSON.stringify(daily) !== JSON.stringify(nextDaily))
            daily = nextDaily
        airQuality = weather.airQuality ?? null
        units = nextUnits
        status = nextStatus
        fetchedAt = new Date(Number(weather.fetchedAt ?? 0))
        staleAt = Number(weather.staleAt ?? 0)
        nextRefreshAt = Number(weather.nextRefreshAt ?? 0)
        ready = true
    }

    function refresh() {
        if (!coreMode) {
            IndependentAppWidgetService.reload("weather")
            IndependentAppWidgetService.open("weather", {})
            return
        }
        const epoch = sourceGeneration
        DataClient.request("weather.refresh", {}, function(response) {
            if (!service.coreMode || epoch !== service.sourceGeneration) return
            if (!response.ok) {
                status = "error"
                errorMessage = String(response.error?.message ?? I18n.tr("Weather refresh failed"))
            }
        })
    }

    property Connections dataEvents: Connections {
        target: DataClient
        function onEventReceived(eventName, payload) {
            if (eventName === "weather.changed")
                service.reload()
        }
        function onTransportChanged(connected) {
            if (service.coreMode) {
                service.sourceGeneration++
                service.snapshotPending = false
                service.snapshotQueued = false
                service.status = connected ? "loading" : "error"
                service.errorMessage = connected ? ""
                    : I18n.tr("Weather data service is not ready")
                if (connected) service.reload()
            }
        }
    }

    // weather.changed events already drive reloads; this timer is only a
    // floor for a missed event, so five minutes is plenty.
    property Timer fallbackReload: Timer {
        interval: 300000
        repeat: true
        running: DataClient.socket.connected
        triggeredOnStart: true
        onTriggered: service.reload()
    }

    property Timer freshnessClock: Timer {
        interval: 30000
        repeat: true
        running: true
        onTriggered: service.clockNow = Date.now()
    }

    Component.onCompleted: reload()
}
