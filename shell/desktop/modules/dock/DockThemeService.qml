pragma Singleton
import QtQuick
import qs.desktop.modules.common

// ────────────────────────────────────────────────────────────────
// DockThemeService — Dark / light colour palette.
// Switches reactively with the shell-wide appearance mode.
// Every visual component binds to these colours; no hardcoded values.
// ────────────────────────────────────────────────────────────────

QtObject {
    id: svc

    // AppearanceTokens owns the global system/light/dark resolution so Dock
    // and every Material surface always select the same palette branch.
    property bool isDark: AppearanceTokens.isDarkTheme

    // ═══════════════════════════════════════════════════
    // Dark palette
    // ═══════════════════════════════════════════════════
    // Liquid Glass keeps a neutral, theme-stable body behind its adaptive
    // reflections.  The material may borrow colour from the wallpaper, but
    // it must not borrow so much luminance that label contrast collapses.
    readonly property color darkBg: Qt.rgba(0, 0, 0, 0.10)
    readonly property color darkFg: Qt.rgba(0.985, 0.990, 1.000, 1.0)
    readonly property color darkSecondaryFg: Qt.rgba(0.985, 0.990, 1.000, 0.82)
    readonly property color darkTertiaryFg: Qt.rgba(0.985, 0.990, 1.000, 0.62)
    readonly property color darkAccent: Qt.rgba(0.20, 0.60, 1.0, 1.0)
    readonly property color darkDivider: Qt.rgba(1.0, 1.0, 1.0, 0.18)
    readonly property color darkTooltipBg: Qt.rgba(0.18, 0.18, 0.20, 0.95)
    readonly property color darkIndicator: Qt.rgba(0.985, 0.990, 1.000, 0.90)
    readonly property color darkBorder: Qt.rgba(1.0, 1.0, 1.0, 0.16)
    readonly property color darkHighlight: Qt.rgba(1.0, 1.0, 1.0, 0.28)

    // ═══════════════════════════════════════════════════
    // Light palette
    // ═══════════════════════════════════════════════════
    readonly property color lightBg: Qt.rgba(0.95, 0.95, 0.97, 0.35)
    readonly property color lightFg: Qt.rgba(0.055, 0.065, 0.085, 1.0)
    readonly property color lightSecondaryFg: Qt.rgba(0.055, 0.065, 0.085, 0.72)
    readonly property color lightTertiaryFg: Qt.rgba(0.055, 0.065, 0.085, 0.62)
    readonly property color lightAccent: Qt.rgba(0.0, 0.50, 0.90, 1.0)
    readonly property color lightDivider: Qt.rgba(0.055, 0.065, 0.085, 0.16)
    readonly property color lightTooltipBg: Qt.rgba(0.92, 0.92, 0.94, 0.95)
    readonly property color lightIndicator: Qt.rgba(0.055, 0.065, 0.085, 0.85)
    readonly property color lightBorder: Qt.rgba(0.055, 0.065, 0.085, 0.14)
    readonly property color lightHighlight: Qt.rgba(1.0, 1.0, 1.0, 0.55)

    // ═══════════════════════════════════════════════════
    // Exposed (reactively toggled)
    // ═══════════════════════════════════════════════════
    readonly property color backgroundColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.layer0, (isDark ? darkBg : lightBg))
    // Glass foreground follows the resolved appearance: clean dark ink on a
    // light surface, and light ink on a dark surface. This role is shared by
    // launcher labels, symbolic tray icons, Dock glyphs and status content.
    readonly property color foregroundColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.surfaceForeground, (isDark ? darkFg : lightFg))
    // Top-strip relative luminance sampled from the current wallpaper's left
    // and right zones (0..1, or -1 before first sample). Allows independent
    // black/white contrast on asymmetric wallpapers (e.g. bright left, dark right).
    property real wallpaperTopLeftLuminance: -1
    property real wallpaperTopRightLuminance: -1

    function _adaptiveBarInk(regionStart, regionEnd, wallpaperLuma) {
        const screenName = ScreenLifecycle.activeScreen ? String(ScreenLifecycle.activeScreen.name) : ""
        const sampledInk = TitlebarBlendService.inkForRegion(screenName, regionStart, regionEnd)
        if (sampledInk !== "")
            return sampledInk
        if (wallpaperLuma >= 0) {
            let effectiveLuma = wallpaperLuma
            if (AppearanceTokens.bar.macStyle) {
                effectiveLuma = wallpaperLuma
                    + (AppearanceTokens.bar.macPlateLuminance - wallpaperLuma) * AppearanceTokens.bar.macTint
            } else if (!AppearanceTokens.surface.usesBackdrop
                       && AppearanceConfigService.barLayoutMode !== "transparent") {
                const fill = AppearanceTokens.surface.barFill
                const fillLuma = 0.2126 * fill.r + 0.7152 * fill.g + 0.0722 * fill.b
                effectiveLuma = wallpaperLuma + (fillLuma - wallpaperLuma) * AppearanceTokens.surface.barOpacity
            }
            return effectiveLuma > 0.28 ? "#000000" : "#ffffff"
        }
        return AppearanceTokens.bar.macStyle
            ? (AppearanceTokens.bar.macStripIsLight ? "#000000" : "#ffffff")
            : (isDark ? "#ffffff" : "#000000")
    }

    // Status labels and glyphs share opaque black/white ink, resolved
    // independently for the left (logo + global menu) and right (status + clock)
    // sides of the top Bar.
    readonly property color barLeftInk: _adaptiveBarInk(0.0, 0.42, wallpaperTopLeftLuminance)
    readonly property color barRightInk: _adaptiveBarInk(0.58, 1.0, wallpaperTopRightLuminance)
    readonly property color barInk: barRightInk
    readonly property bool barLeftIsLightInk: barLeftInk.r > 0.5
    readonly property bool barRightIsLightInk: barRightInk.r > 0.5
    readonly property color secondaryForegroundColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.surfaceVariantForeground, (isDark ? darkSecondaryFg : lightSecondaryFg))
    readonly property color tertiaryForegroundColor: AppearanceTokens.surface.pick(Qt.rgba(AppearanceTokens.colors.surfaceVariantForeground.r,
            AppearanceTokens.colors.surfaceVariantForeground.g,
            AppearanceTokens.colors.surfaceVariantForeground.b, 0.70), (isDark ? darkTertiaryFg : lightTertiaryFg))
    readonly property color accentColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.primary, (isDark ? darkAccent : lightAccent))
    readonly property color dividerColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.outline, (isDark ? darkDivider : lightDivider))
    readonly property color tooltipBackground: AppearanceTokens.surface.pick(AppearanceTokens.colors.layer3, (isDark ? darkTooltipBg : lightTooltipBg))
    // Material keeps the running dot on the high-contrast on-surface ink so it
    // never falls back to a seed-driven primary that may not reach AA contrast
    // against the tonal dock layer. Glass branches use the indicator inks above.
    readonly property color indicatorColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.surfaceForeground, (isDark ? darkIndicator : lightIndicator))
    readonly property color borderColor: AppearanceTokens.surface.pick(AppearanceTokens.colors.outline, (isDark ? darkBorder : lightBorder))
    // ── Control-centre tiles ─────────────────────────────────────────────
    // A tile is a container, not a glass card: in the tonal form it takes the
    // scheme's container fills and the ink that reads on them. Each role keeps
    // exactly the literal the tiles were drawn with as its glass value while
    // the tile is dark, so the default glass form stays byte-identical and only
    // the tonal form (or a light glass) changes.
    readonly property color tileGlyph: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.surfaceVariantForeground,
        (isDark ? "white" : lightFg))
    readonly property color tileActiveGlyph: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.primaryContainerForeground, "white")
    // The fill `tileActiveGlyph` is cut for: an enabled toggle reads as a
    // primaryContainer tile carrying its own on-container ink, not as the
    // accent with a borrowed foreground.
    readonly property color tileActiveFill: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.primaryContainer, "#0a84ff")
    readonly property color tileAccent: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.primary, "#0a84ff")
    readonly property color tileDanger: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.error, "#ff453a")
    readonly property color highlightColor: AppearanceTokens.surface.pick(Qt.rgba(AppearanceTokens.colors.primary.r,
            AppearanceTokens.colors.primary.g,
            AppearanceTokens.colors.primary.b, 0.22), (isDark ? darkHighlight : lightHighlight))
}
