import assert from "node:assert/strict"
import { confirmedPair } from "./WallpaperPalettePolicy.mjs"

function fixture() {
    const name = "DP-1"
    const screen = { name }
    const image = "/test/red #1.png"
    const url = "file:///test/red %231.png"
    const service = {
        config: {mode: "image", image}, takeoverEnabled: true, wallpaperUrl: url,
        appliedProxyKey: url + ":#ef5423:false:1", readyOutputNames: [name], settledOutputNames: [name]
    }
    const source = {
        preferredWallpaperUrl: image, wallpaperUrl: url, ready: true, proceduralPrimary: "",
        primary: "#ef5423", secondary: "#be2344"
    }
    const output = {screen, settledImageUrl: url}
    const lifecycle = {outputAvailable: true, usableScreens: [screen]}
    const screens = [screen]
    const windows = [output]
    return {service, source, lifecycle, screens, windows, output,
        pair: () => confirmedPair(service, source, lifecycle, screens, windows)}
}

const live = fixture()
assert.equal(live.pair(), "ef5423be2344")
// Same-screen old image retained under a video, and legacy fallback
// to the other output when the active output has no image.
for (const fallback of [live.source.wallpaperUrl, "file:///test/other.png"]) {
    const {service, source, pair} = fixture()
    service.config.mode = "video"
    source.wallpaperUrl = fallback
    assert.equal(pair(), "")
}
for (const change of [
    f => f.service.config.mode = "theme",
    f => f.service.config.mode = "unknown",
    f => f.source.proceduralPrimary = "#ef5423",
    f => f.source.ready = false,
    f => f.source.primary = "#00000000",
    f => f.service.proxyPending = true,
    f => f.service.takeoverPending = true,
    f => f.service.restoreRequested = true,
    f => f.service.errorMessage = "not owned",
    f => f.service.appliedProxyKey = "",
    f => f.service.takeoverEnabled = false,
    f => f.service.config.image = "",
    f => f.lifecycle.outputAvailable = false,
    f => f.lifecycle.sessionLocked = true,
    f => f.screens.push({name: "HDMI-1"}),
    f => f.lifecycle.usableScreens.push({name: "HDMI-1"}),
    f => f.windows.push({screen: {name: "HDMI-1"}, settledImageUrl: "file:///other.png"}),
    f => f.output.screen = {name: "DP-1"},
    f => f.windows.pop(),
    f => f.output.settledImageUrl = "",
    f => f.service.readyOutputNames = [],
    f => f.service.settledOutputNames = [],
    f => f.source.preferredWallpaperUrl = "",
    f => f.source.wallpaperUrl = "file:///other.png"
]) {
    const f = fixture()
    change(f)
    assert.equal(f.pair(), "", String(change))
}

live.service.config.image = "/test/blue.png"
live.service.wallpaperUrl = "file:///test/blue.png"
assert.equal(live.pair(), "")
live.source.preferredWallpaperUrl = live.service.config.image
live.source.wallpaperUrl = live.service.wallpaperUrl
live.source.primary = "#1745ef"
live.source.secondary = "#2368be"
live.service.appliedProxyKey = live.service.wallpaperUrl + ":#1745ef:false:1"
assert.equal(live.pair(), "")
live.output.settledImageUrl = live.service.wallpaperUrl
assert.equal(live.pair(), "1745ef2368be")
console.log("Confirmed wallpaper policy passed")
