pragma Singleton

import QtQuick
import "../i18n"

QtObject {
    id: theme
    // Qt.formatDate* uses the C locale; use the selected UI locale explicitly.
    readonly property var uiLocale: Qt.locale()
    function formatDate(date, format) {
        if (uiLocale.name.startsWith("zh") && format === "MMMM yyyy") format = I18n.trPattern("MMMM yyyy")
        return date.toLocaleDateString(uiLocale, format)
    }
    function formatTime(date, format) { return date.toLocaleTimeString(uiLocale, format) }
    function formatDateTime(date, format) { return date.toLocaleString(uiLocale, format) }

    // Locale-aware clock formatting for stored "HH:MM" strings (P1-1, REVIEW
    // R3 F1). 12/24 follows the locale's own short time format (no lowercase
    // 'h' ⇒ 24-hour locale); the meridiem text always comes from the locale,
    // never hardcoded English.
    function localeUses24hClock() {
        return uiLocale.timeFormat(Locale.ShortFormat).indexOf("h") < 0
    }
    function meridiemText(hour) {
        const t = hour >= 12 ? uiLocale.pmText : uiLocale.amText
        return t !== "" ? t : (hour >= 12 ? "PM" : "AM")
    }
    function formatClock(hhmm) {
        const m = String(hhmm).match(/^(\d{2}):(\d{2})$/)
        if (!m)
            return String(hhmm)
        if (localeUses24hClock())
            return String(hhmm)
        const h24 = parseInt(m[1], 10)
        var h = h24 % 12
        if (h === 0)
            h = 12
        return (m[2] === "00" ? String(h) : h + ":" + m[2]) + meridiemText(h24)
    }

    // Date formatted with a catalog-translated pattern (I5, REVIEW R3): the
    // pattern string goes through I18n.trPattern first, so zh-CN renders
    // "MMM d, yyyy" as "yyyy年M月d日" instead of hardcoding English word order.
    function formatDatePattern(date, pattern) {
        return date.toLocaleDateString(uiLocale, I18n.trPattern(pattern))
    }

    // Week-range header title following locale word order. The range
    // skeleton itself is a translated template, so zh-CN can move the year
    // to the front: "2026年10月11日 – 17日" for the same-month leg and
    // "3月29日 – 2026年4月4日" across months. English output is unchanged.
    function formatWeekRange(start, end) {
        if (start.getMonth() === end.getMonth())
            return I18n.tr("%1 – %2, %3")
                .arg(formatDatePattern(start, "MMM d"))
                .arg(String(end.getDate()))
                .arg(String(end.getFullYear()))
        return I18n.tr("%1 – %2")
            .arg(formatDatePattern(start, "MMM d"))
            .arg(formatDatePattern(end, "MMM d, yyyy"))
    }


    // KosApplicationWindow binds these values to the shared C++ preferences
    // object. Controls can stay application-agnostic and still update live.
    property bool modernDesign: false
    // Compact dimensions and semantic colors; material selection remains independent.
    property bool compactDesign: false
    readonly property int compactControlFontSize: 11
    readonly property color contentBackground: dark ? "#1C1C1E" : "#FFFFFF"
    readonly property color contentSecondaryBackground: dark ? "#242426" : "#F5F5F7"
    readonly property color controlBackground: dark ? "#3A3A3C" : "#EDEDF0"
    readonly property color dialogBackground: dark ? "#2C2C2E" : "#F7F7F9"
    property string appearanceMode: "system"
    property string materialMode: "auto"
    property real materialOpacity: 0.86
    property string accentName: "blue"
    property bool reduceTransparency: false
    property bool reduceMotion: false
    property bool nativeBlurAvailable: false

    readonly property SystemPalette systemPalette: SystemPalette {
        colorGroup: SystemPalette.Active
    }

    readonly property color lightWindowSeed: modernDesign ? "#edf0f4" : "#f3f6fb"
    readonly property color lightBaseSeed: "#ffffff"
    readonly property color lightSidebarSeed: "#e8eef7"
    readonly property color lightTextSeed: "#172033"
    readonly property color darkWindowSeed: modernDesign ? "#20232a" : "#151a23"
    readonly property color darkBaseSeed: "#202733"
    readonly property color darkSidebarSeed: "#263142"
    readonly property color darkTextSeed: "#f4f7fb"
    readonly property color defaultAccentSeed: dark ? "#0A84FF" : "#007AFF"
    readonly property color purpleAccentSeed: "#8b5cf6"
    readonly property color greenAccentSeed: "#16875f"
    readonly property color orangeAccentSeed: "#d66a20"
    readonly property color blackSeed: "#000000"
    readonly property color whiteSeed: "#ffffff"

    // Headless QPA plugins and partially configured themes can expose a
    // transparent or same-colour palette. Treat that as unavailable instead
    // of turning an application window into a transparent black surface.
    readonly property bool systemPaletteValid: {
        const background = systemPalette.window
        const foreground = systemPalette.windowText
        return background.a > 0.01 && foreground.a > 0.01
            && Math.abs(relativeLuminance(background)
                        - relativeLuminance(foreground)) > 0.18
    }
    readonly property color rawSystemWindow: systemPaletteValid
        ? opaque(systemPalette.window) : lightWindowSeed
    readonly property bool systemDark: relativeLuminance(rawSystemWindow) < 0.28
    readonly property bool dark: appearanceMode === "dark"
        || (appearanceMode !== "light" && systemDark)
    readonly property bool followsSystemAppearance:
        appearanceMode !== "light" && appearanceMode !== "dark"

    readonly property color paletteWindow: followsSystemAppearance && systemPaletteValid
        ? opaque(systemPalette.window) : (dark ? darkWindowSeed : lightWindowSeed)
    readonly property color paletteBase: followsSystemAppearance
            && systemPaletteValid && systemPalette.base.a > 0.01
        ? opaque(systemPalette.base) : (dark ? darkBaseSeed : lightBaseSeed)
    readonly property color paletteText: followsSystemAppearance && systemPaletteValid
        ? opaque(systemPalette.windowText) : (dark ? darkTextSeed : lightTextSeed)
    readonly property color systemAccent: systemPaletteValid
            && systemPalette.highlight.a > 0.01
        ? opaque(systemPalette.highlight) : defaultAccentSeed
    readonly property color accent: {
        if (accentName === "blue") return defaultAccentSeed
        if (accentName === "purple") return purpleAccentSeed
        if (accentName === "green") return greenAccentSeed
        if (accentName === "orange") return orangeAccentSeed
        return systemAccent
    }

    // M04: the macOS "today" marker red. One literal for the whole app — the
    // week header disc, the now-line, the now-dot, the time pill and the mini
    // month's today disc all read this.
    readonly property color todayRed: "#E5484D"

    // M05: hue-neutral light/dark legs that must NOT ride the slate-tinted
    // window ramp (same rationale as buttonNeutral below). One definition for
    // the Tahoe content plane and the app-owned detail popover, replacing the
    // literals that used to be scattered across Main.qml (tahoe.contentPlane),
    // CalendarScheduleView.qml (scheduleField) and EventDetailsPopover.qml —
    // separate copies of the same pair could drift silently when re-themed.
    readonly property color neutralPlane: dark ? "#1E1E1E" : "#FFFFFF"
    readonly property color popoverSurface: dark ? "#262626" : "#F5F5F5"
    readonly property color popoverBorder: dark
        ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.12)
    readonly property color popoverInk: dark ? "#F2F2F2" : "#1A1A1A"
    readonly property color popoverInkSecondary: dark
        ? Qt.rgba(1, 1, 1, 0.58) : Qt.rgba(0, 0, 0, 0.55)

    // Forced Light/Dark modes never inherit the opposite system background.
    readonly property color window: compactDesign ? contentBackground : mix(
        paletteWindow, dark ? darkWindowSeed : lightWindowSeed,
        followsSystemAppearance ? (dark ? 0.52 : 0.16) : 0.08)
    readonly property color windowTint: mix(window, accent, dark ? 0.07 : 0.045)
    readonly property color windowRaised: compactDesign ? contentBackground : mix(
        paletteBase, dark ? darkBaseSeed : lightBaseSeed,
        followsSystemAppearance ? (dark ? 0.48 : 0.16) : 0.08)
    readonly property color sidebar: compactDesign ? contentSecondaryBackground : mix(
        window, dark ? darkSidebarSeed : lightSidebarSeed, 0.58)
    readonly property color card: compactDesign ? contentSecondaryBackground : mix(windowRaised, accent, dark ? 0.035 : 0.018)
    readonly property color cardHover: mix(card, accent, dark ? 0.10 : 0.065)
    readonly property color field: compactDesign ? controlBackground : mix(card, window, dark ? 0.20 : 0.34)
    readonly property color button: compactDesign ? controlBackground : mix(windowRaised, accent, dark ? 0.085 : 0.045)
    readonly property color buttonHover: mix(button, accent, dark ? 0.13 : 0.09)
    readonly property color buttonPressed: mix(button, accent, dark ? 0.21 : 0.16)

    // macOS 26 alerts: a non-primary action is a filled capsule one step away
    // from the surface under it, not the near-invisible outlined `button`.
    // Dark mixes from the *neutral* surface the dialog actually draws
    // (#262626), not the slate-tinted `card` token, so the capsule stays
    // hue-neutral; the 0.143 step keeps the old relative luminance (Y 0.0599).
    readonly property color buttonNeutral: dark
        ? mix(Qt.rgba(0.149, 0.149, 0.149, 1), Qt.rgba(1, 1, 1, 1), 0.143)
        : mix(card, Qt.rgba(0, 0, 0, 1), 0.095)
    readonly property color buttonNeutralHover: mix(
        buttonNeutral, dark ? Qt.rgba(1, 1, 1, 1) : Qt.rgba(0, 0, 0, 1), 0.055)
    readonly property color buttonNeutralPressed: mix(
        buttonNeutral, dark ? Qt.rgba(1, 1, 1, 1) : Qt.rgba(0, 0, 0, 1), 0.105)

    readonly property bool glassActive: !reduceTransparency
        && (materialMode === "glass"
            || (materialMode === "auto" && nativeBlurAvailable))
    readonly property real effectiveMaterialOpacity: !glassActive ? 1.0
        : (nativeBlurAvailable
           ? clamp(materialOpacity, 0.72, 0.98)
           : Math.max(0.93, clamp(materialOpacity, 0.72, 0.98)))
    readonly property color windowSurface: withAlpha(
        window, effectiveMaterialOpacity)
    readonly property color windowTintSurface: withAlpha(
        windowTint, effectiveMaterialOpacity)
    readonly property color sidebarSurface: withAlpha(
        sidebar, glassActive ? (nativeBlurAvailable ? 0.36 : 0.32) : 1)
    readonly property color cardSurface: withAlpha(
        card, glassActive ? (nativeBlurAvailable ? 0.54 : 0.46) : 1)
    readonly property color fieldSurface: withAlpha(
        field, glassActive ? (nativeBlurAvailable ? 0.62 : 0.54) : 1)

    readonly property color border: dark
        ? Qt.rgba(1, 1, 1, 0.13)
        : Qt.rgba(0.10, 0.16, 0.25, 0.14)
    readonly property color borderHover: dark
        ? Qt.rgba(1, 1, 1, 0.20)
        : Qt.rgba(0.10, 0.16, 0.25, 0.22)
    readonly property color innerHighlight: dark
        ? Qt.rgba(1, 1, 1, 0.055)
        : Qt.rgba(1, 1, 1, 0.58)
    readonly property color focusRing: withAlpha(accent, dark ? 0.76 : 0.64)
    readonly property color shadowAmbient: dark
        ? Qt.rgba(0, 0, 0, 0.24)
        : Qt.rgba(0.10, 0.15, 0.24, 0.105)
    readonly property color shadowKey: dark
        ? Qt.rgba(0, 0, 0, 0.34)
        : Qt.rgba(0.08, 0.13, 0.22, 0.13)
    readonly property color text: paletteText
    readonly property color mutedText: mix(paletteText, window, dark ? 0.46 : 0.36)
    // 禁用控件文字色：比 mutedText 更淡，靠颜色而不是整体透明度表达禁用
    readonly property color disabledText: mix(paletteText, window, dark ? 0.68 : 0.62)
    readonly property bool accentUsesDarkText:
        contrastRatio(accent, blackSeed) >= contrastRatio(accent, whiteSeed)
    readonly property color accentText: accentUsesDarkText
        ? blackSeed : whiteSeed
    // Move interaction states away from their foreground luminance so hover
    // and pressed feedback improves contrast instead of washing text out.
    readonly property color accentHover: mix(
        accent, accentUsesDarkText ? whiteSeed : blackSeed, 0.10)
    readonly property color accentPressed: mix(
        accent, accentUsesDarkText ? whiteSeed : blackSeed, 0.18)
    readonly property color positive: dark ? "#30d58a" : "#16875f"
    readonly property color warning: dark ? "#ffb340" : "#b96800"
    readonly property color destructive: dark ? "#ff6961" : "#d83b3b"

    readonly property int smallRadius: modernDesign ? 12 : 10
    readonly property int mediumRadius: modernDesign ? 20 : 16
    readonly property int largeRadius: 24
    readonly property int spacing: 12
    readonly property int pageMargin: 24
    readonly property real densityScale: Math.max(0.88, Math.min(1.28,
        (Application.font.pixelSize > 0 ? Application.font.pixelSize : 13) / 13))
    readonly property int controlHeight: Math.round((modernDesign ? 34 : 36) * densityScale)
    readonly property int sidebarWidth: Math.round((modernDesign ? 224 : 246) * densityScale)
    readonly property int compactSidebarWidth: Math.round(196 * densityScale)
    readonly property MotionTokens motion: MotionTokens {}
    readonly property int motionFast: reduceMotion ? 0 : motion.fast.duration
    readonly property int motionNormal: reduceMotion ? 0 : motion.slow.duration
    readonly property real hoverScale: reduceMotion ? 1 : 1.012
    readonly property real pressScale: reduceMotion ? 1 : 0.968

    readonly property int _transformStateLimit: 512
    readonly property Text _textRendererProbe: Text {}
    property var _transformStates: new Map()
    property int _transformRevision: 0
    property bool _transformTrimScheduled: false

    function _transformListActive(transforms): bool {
        for (let i = 0; transforms && i < transforms.length; ++i) {
            const transform = transforms[i]
            if (transform instanceof Translate)
                continue
            if (transform instanceof Scale
                    && transform.xScale === 1 && transform.yScale === 1)
                continue
            if (transform instanceof Rotation && transform.angle === 0)
                continue
            return true
        }
        return false
    }

    function _transformState(item: Item): var {
        const key = String(item)
        var state = _transformStates.get(key)
        if (state && state.item === item)
            return state
        state = { item: item, active: false, watching: false }
        _transformStates.set(key, state)
        if (_transformStates.size > _transformStateLimit)
            _scheduleTransformStateTrim()
        Qt.callLater(function() { theme._watchTransforms(item, key, state) })
        return state
    }

    function _scheduleTransformStateTrim(): void {
        if (_transformTrimScheduled)
            return
        _transformTrimScheduled = true
        Qt.callLater(function() { theme._trimTransformStates() })
    }

    function _trimTransformStates(): void {
        _transformTrimScheduled = false
        if (_transformStates.size <= _transformStateLimit)
            return
        _transformStates.clear()
        ++_transformRevision
    }

    function _watchTransforms(item: Item, key, state): void {
        if (_transformStates.get(key) !== state || state.watching)
            return
        state.watching = true
        const transforms = item.transform
        for (let i = 0; transforms && i < transforms.length; ++i) {
            const transform = transforms[i]
            if (transform instanceof Scale) {
                const refresh = function() { theme._refreshTransform(item, key, state) }
                transform.xScaleChanged.connect(refresh)
                transform.yScaleChanged.connect(refresh)
            } else if (transform instanceof Rotation) {
                transform.angleChanged.connect(
                    function() { theme._refreshTransform(item, key, state) })
            }
        }
        _refreshTransform(item, key, state)
    }

    function _refreshTransform(item: Item, key, state): void {
        if (_transformStates.get(key) !== state)
            return
        const active = _transformListActive(item.transform)
        if (state.active === active)
            return
        state.active = active
        ++_transformRevision
    }

    function hasActiveTransform(item: Item): bool {
        const state = _transformState(item)
        // Item.transform has no change signal. The revision is the bindable
        // dependency; the transform list itself is only read outside bindings.
        const revision = _transformRevision
        return revision >= 0 && state.active
    }

    function textRenderType(item: Item): int {
        const renderer = _textRendererProbe.renderType
        if (renderer === Text.NativeRendering) {
            for (let current = item; current; current = current.parent) {
                if (current.scale !== 1 || current.rotation !== 0
                        || hasActiveTransform(current))
                    return Text.QtRendering
            }
        }
        return renderer
    }

    function clamp(value, minimum, maximum) {
        return Math.max(minimum, Math.min(maximum, value))
    }

    function withAlpha(colorValue, alpha) {
        return Qt.rgba(colorValue.r, colorValue.g, colorValue.b,
                       clamp(alpha, 0, 1))
    }

    function opaque(colorValue) {
        return Qt.rgba(colorValue.r, colorValue.g, colorValue.b, 1)
    }

    function mix(first, second, secondAmount) {
        const amount = clamp(secondAmount, 0, 1)
        return Qt.rgba(first.r * (1 - amount) + second.r * amount,
                       first.g * (1 - amount) + second.g * amount,
                       first.b * (1 - amount) + second.b * amount,
                       1)
    }

    function linearChannel(value) {
        return value <= 0.04045 ? value / 12.92
                                : Math.pow((value + 0.055) / 1.055, 2.4)
    }

    function relativeLuminance(colorValue) {
        return linearChannel(colorValue.r) * 0.2126
            + linearChannel(colorValue.g) * 0.7152
            + linearChannel(colorValue.b) * 0.0722
    }

    function contrastRatio(first, second) {
        const firstLuma = relativeLuminance(first)
        const secondLuma = relativeLuminance(second)
        return (Math.max(firstLuma, secondLuma) + 0.05)
            / (Math.min(firstLuma, secondLuma) + 0.05)
    }
}
