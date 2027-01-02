// Only the live, settled shell surface can vouch for a wallpaper. The legacy
// Plasma parser deliberately falls back across outputs and can retain an old
// image behind a video plugin. Never use it to infer what an app should see.
export function confirmedPair(service, source, lifecycle, screens, windows) {
    if (!service.takeoverEnabled || service.config.mode !== "image"
            || !service.config.image.startsWith("/") || service.takeoverPending
            || service.proxyPending || service.restoreRequested || service.errorMessage
            || !service.appliedProxyKey || !lifecycle.outputAvailable || lifecycle.sessionLocked
            || screens.length !== 1 || lifecycle.usableScreens.length !== 1 || windows.length !== 1)
        return ""

    const window = windows[0]
    const screen = screens[0]
    if (!window || !screen?.name || lifecycle.usableScreens[0] !== screen
            || window.screen !== screen || !service.readyOutputNames.includes(screen.name)
            || !service.settledOutputNames.includes(screen.name))
        return ""

    const url = String(service.wallpaperUrl)
    if (!url.startsWith("file:///") || window.settledImageUrl !== url
            || !service.appliedProxyKey.startsWith(url + ":")
            || source.preferredWallpaperUrl !== service.config.image
            || String(source.wallpaperUrl) !== url || source.proceduralPrimary !== "" || !source.ready)
        return ""

    const first = String(source.primary)
    const second = String(source.secondary)
    const rgb = /^#[0-9a-f]{6}$/i
    return rgb.test(first) && rgb.test(second) ? first.slice(1) + second.slice(1) : ""
}
