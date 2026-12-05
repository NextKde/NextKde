import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import qs.desktop.modules.common

// One tray entry rendered through the same AppIcon styling the Dock uses.
// Claude and Magpie publish dark tray silhouettes, so prefer their installed
// application icons. Missing theme icons (which would otherwise render a
// magenta/black checkerboard) fall back to matching desktop app icons or a
// clean bundled glyph.
AppIcon {
    id: root
    property var entry: null
    property string originalSource: entry?.icon || ""

    // Detect unresolvable `image://icon/<name>` URLs before IconImage draws a
    // magenta/black missing-texture checkerboard.
    readonly property bool originalMissing: {
        const src = String(originalSource || "")
        if (!src) return true
        if (src.startsWith("image://icon/")) {
            const name = src.substring("image://icon/".length).split("?")[0]
            if (!name) return true
            return Quickshell.iconPath(name, true) === ""
        }
        return false
    }

    readonly property string desktopId: {
        const id = String(entry?.id || "")
        if (/^(claude(?:_status_icon_\d+)?|com\.anthropic\.claude)$/i.test(id))
            return "com.anthropic.Claude.desktop"
        if (/^magpie$/i.test(id))
            return "magpie.desktop"
        // Also resolve desktop ID for apps whose tray icon is missing/broken
        // (e.g. Electron apps like YesPlayMusic).
        if (originalMissing || originalFailed) {
            const candidates = [
                id,
                String(entry?.title || ""),
                String(entry?.tooltipTitle || ""),
                SysTrayIdentityService.friendlyName(entry)
            ]
            for (let i = 0; i < candidates.length; ++i) {
                const raw = candidates[i].trim()
                if (!raw || /^chrome_status_icon/i.test(raw)) continue
                const slug = raw.toLowerCase().replace(/\s+/g, "")
                for (const guess of [raw, raw + ".desktop", slug, slug + ".desktop"]) {
                    if (AppPresentationService.entryFor(guess))
                        return guess
                }
            }
        }
        return ""
    }
    readonly property bool needsAttention: entry?.status === SystemTrayItem.NeedsAttention
    readonly property string applicationSource: {
        const catalogRevision = AppPresentationService.catalogRevision
        const presentationRevision = AppPresentationService.revision
        if (!desktopId || (needsAttention && !originalMissing && !originalFailed))
            return ""
        const app = AppPresentationService.entryFor(desktopId)
        const override = AppPresentationService.overrideFor(desktopId, desktopId)
        return AppPresentationService.iconSource(override.icon || app?.icon || "")
    }
    readonly property string fallbackGlyph: "kos-icon:apps"
    property bool applicationIconFailed: false
    property bool originalFailed: false
    onApplicationSourceChanged: applicationIconFailed = false
    onOriginalSourceChanged: {
        applicationIconFailed = false
        originalFailed = false
    }
    onImageStatusChanged: {
        if (imageStatus === Image.Error) {
            Qt.callLater(function() {
                if (root.imageStatus !== Image.Error) return
                if (root.source === root.applicationSource && root.applicationSource !== "")
                    root.applicationIconFailed = true
                else if (root.source === root.originalSource)
                    root.originalFailed = true
            })
        }
    }

    source: {
        if (applicationSource && !applicationIconFailed)
            return applicationSource
        if (originalSource && !originalMissing && !originalFailed)
            return originalSource
        return fallbackGlyph
    }
    opacityMultiplier: IconAppearanceService.mode === "color"
        ? 1.0 : IconAppearanceService.opacity
    saturation: IconAppearanceService.saturation
    tintEnabled: IconAppearanceService.tintEnabled
    tintColor: IconAppearanceService.tintColor
}
