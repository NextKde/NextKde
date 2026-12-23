import {covered} from "./ThemeWallpaperPolicy.mjs";

// Foreign-toplevel lacks output and geometry. KWin is authoritative for
// occlusion, without changing the foreign-toplevel handles used by the Dock.
export function videoCovered(screen, kwinWindows, records, desktopId) {
    const windows = kwinWindows.length ? kwinWindows.map(window => ({
        isMinimized: !!window.minimized,
        isFullscreen: !!window.fullscreen,
        isMaximized: !!window.maximized,
        isVisible: window.visible !== false,
        screenName: window.outputName || "",
        geometry: window.geometry,
        desktopIds: window.desktops || [],
        onAllDesktops: !!window.onAllDesktops
    })) : records;
    return covered(screen, windows, desktopId);
}
