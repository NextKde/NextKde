import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import { dirname, join } from "node:path"
import { catalog as chinese } from "../../../../shared/qml/i18n/ZhCatalog.mjs"
import { catalog as portuguese } from "../../../../shared/qml/i18n/PtBrCatalog.mjs"

const here = dirname(fileURLToPath(import.meta.url))
const service = readFileSync(join(here, "WeatherService.qml"), "utf8")

// weather-v1 optional fields must stay exposed to shell consumers. Each
// display property is finite-gated and degrades to "" so old snapshots
// without the key never render placeholder noise.
for (const field of ["windGust", "uvIndex", "visibility", "moonPhase"]) {
    assert.match(service,
        new RegExp("readonly property string " + field +
            ": available && Number\\.isFinite\\(Number\\(current\\." + field + "\\)\\)"),
        "WeatherService exposes a finite-gated " + field + " display property")
}

// moonPhase maps through the same 8-name bucket the weather app uses.
assert.match(service, /function moonPhaseName\(phase\)/,
    "moonPhaseName maps a [0,1) phase to a name")
assert.match(service, /Math\.round\(\(\(phase % 1\) \+ 1\) % 1 \* 8\) % 8/,
    "moonPhaseName buckets by round(p*8) % 8")
for (const name of ["New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous",
    "Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent"]) {
    assert.ok(service.includes('"' + name + '"'), 'moonPhaseName covers "' + name + '"')
}

// Snapshot wiring must keep flowing into the service.
assert.match(service, /airQuality = weather\.airQuality \?\? null/,
    "applyWeather keeps wiring the airQuality object")
assert.match(service, /current = weather\.current \?\? null/,
    "applyWeather keeps wiring the current object")

// The data service reports failures as fixed English messages; the widget shows
// what this service makes of them.
const backend = readFileSync(join(here, "../../../../services/data-service/weather.go"), "utf8")
const failures = [...backend.matchAll(/^\tweatherError\w+\s*= "(.+)"$/gm)].map(match => match[1])
assert.equal(failures.length, 3, "weather failure messages found in weather.go")
for (const message of failures)
    for (const [language, catalog] of Object.entries({ "zh-CN": chinese, "pt-BR": portuguese }))
        assert.ok(catalog[message], `"${message}" has a ${language} translation`)
assert.equal(service.match(/weather\.error\b/g).length,
    service.match(/errorMessage = I18n\.tr\(String\(weather\.error \?\? ""\)\)/g)?.length,
    "every weather.error is translated before it is shown")

// Popup bottom row reuses the existing columns and appends a Gusts sub-line
// under the Wind speed column (user ruling 3: no new columns in the 336px
// popup; Apple weather card "Gusts" sub-line convention). The sub Text is
// gated so it stays hidden when the service degrades windGust to "".
const popup = readFileSync(join(here, "WeatherPopup.qml"), "utf8")
assert.ok(popup.includes("sub: WeatherService.windGust"),
    "popup bottom row wires Wind speed sub to WeatherService.windGust")
assert.ok(popup.includes("visible: modelData.sub !== \"\""),
    "popup gusts sub-line is gated on non-empty sub (hidden for old snapshots)")
