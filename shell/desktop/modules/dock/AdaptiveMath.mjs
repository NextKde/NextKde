// AdaptiveMath.mjs — Proportional scaling layout for the dock.
// Pure ES module, no QML dependencies.
//
// Geometry model
// -------------
// The solved dock thickness H is split into a fixed CONTENT_INSET on each
// straight long edge and the content thickness T = H - 2 * CONTENT_INSET.
// Every row child (icon slot, information card, accessory and divider slot) is
// T thick on the cross axis, so all of them share one visible gap to the Dock
// surface.
//
// The icon artwork fills that content thickness. The running indicator is not
// subtracted from it: the marker is painted in the screen-edge inset band,
// outside the content frame, so showing or hiding it never changes the
// artwork. Only the artwork's length slot keeps the plate's clearance.
//
// Along the row, spacing still derives from the icon size so small icons get
// proportionally small gaps. The row's end insets start at CONTENT_INSET and
// grow only as far as the surface's rounded end requires. An unresolvable
// length budget shrinks the whole content frame (thickness and artwork
// together) down to the icon floor instead of silently breaking the inset.

// ── Proportion constants ──
const DEFAULT_PROPORTIONS = {
    spacing:    0.09,   // inter-icon gap / iconSize     (44→4,  24→2)
    divmargin:  0.20,   // divider side margin / iconSize(44→9,  24→5)
    // Mirror only: the live pill radius is DockContainer.pillRadius, which
    // multiplies AppearanceTokens.dock.radiusRatio by the solved dock height.
    // The returned `pillRadius` is not read by any consumer; this entry is
    // kept in step so a stale number cannot be mistaken for the real one.
    radius:     0.50,   // pill radius / dockHeight
    dividerWidth: 2,    // DockDivider's painted hairline
    // Shape proportions come from the selected shell style. The active radius
    // feeds the artwork's length slot; the surface radius feeds the rounded
    // ends' extra inset.
    activeRadiusRatio: 0.30,
    surfaceRadiusRatio: 0.45,
}
const INFO_UNITS = 4        // shared music/weather slot width ≡ 4 icon squares
// The artwork fills the content thickness, so 18 is the smallest content
// frame the adaptive layout accepts.
const MIN_ICON_SIZE = 18
// The fixed rest-state gap between the Dock surface's long straight edges and
// every content frame (icon slot, card, accessory and divider slot).
export const CONTENT_INSET = 6
// This matches the Settings slider range. PanelWindow does not impose a
// height cap; keeping the cap here makes the layout calculation authoritative.
const MAX_DOCK_HEIGHT = 100
// Horizontal cap: the bottom dock may fill most of the screen width.
const MAX_WIDTH_RATIO = 0.98
// Vertical cap: a side dock should stay compact — 95% of the *available*
// height (the caller subtracts reserved strips such as the top bar), so a
// long icon column keeps breathing room above and below instead of visually
// touching both screen edges.
const MAX_HEIGHT_RATIO = 0.95
const ACTIVE_BG_CLEARANCE_RATIO = 0.035

// Reserve clearance at the rounded corner, not just along the straight edge.
// A square artwork corner is sqrt(2) * (radius - padding) from the arc centre;
// require that distance to be at most radius - clearance.
export function activeBackgroundPadding(iconSize, radiusRatio = 0.30, clearanceScale = 1) {
    if (iconSize <= 0) return 0
    // A small corner clearance at the usual icon size. Keep this proportional:
    // the adaptive solver evaluates iconSize=1 to obtain the padding ratio.
    // Hover tightens breathing room without reducing the corner inset.
    const clearance = iconSize * ACTIVE_BG_CLEARANCE_RATIO * clearanceScale
    const radius = iconSize * Math.max(0, radiusRatio)
    return Math.max(clearance, radius - (radius - clearance) * Math.SQRT1_2)
}

// ── Clamp / parse utilities ──
function clamp(value, min, max) {
    return Math.max(min, Math.min(max, value))
}

function numberOr(value, fallback) {
    const parsed = Number(value)
    return Number.isFinite(parsed) ? parsed : fallback
}

function resolveProportions(proportions = {}) {
    return {
        spacing:     numberOr(proportions?.spacing, DEFAULT_PROPORTIONS.spacing),
        divmargin:   numberOr(proportions?.divmargin, DEFAULT_PROPORTIONS.divmargin),
        dividerWidth: numberOr(proportions?.dividerWidth,
            DEFAULT_PROPORTIONS.dividerWidth),
        activeRadiusRatio: Math.max(0, numberOr(proportions?.activeRadiusRatio,
            DEFAULT_PROPORTIONS.activeRadiusRatio)),
        surfaceRadiusRatio: Math.max(0, numberOr(proportions?.surfaceRadiusRatio,
            DEFAULT_PROPORTIONS.surfaceRadiusRatio)),
    }
}

// Largest integer artwork that fits a content thickness. The artwork fills the
// frame; the plate sits behind it inside the same frame, and the running
// marker lives in the screen-edge inset band, so neither takes cross-axis
// room away from the artwork.
function iconSizeForThickness(contentThickness) {
    return Math.min(Math.floor(contentThickness), MAX_DOCK_HEIGHT)
}

// The smallest dock thickness that still fits the icon floor.
function minimumDockHeight() {
    return 2 * CONTENT_INSET + MIN_ICON_SIZE
}

// First/last content frame must stay inside the rounded surface end. Start at
// CONTENT_INSET and grow only as far as the actual outline requires; a square
// taskbar has no rounded end and keeps the straight-edge inset.
export function dockContentEndInset(iconSize, dockHeight,
        surfaceRadiusRatio = DEFAULT_PROPORTIONS.surfaceRadiusRatio,
        activeRadiusRatio = DEFAULT_PROPORTIONS.activeRadiusRatio) {
    if (!(dockHeight > 0))
        return 0
    const radius = Math.round(dockHeight * Math.max(0, numberOr(surfaceRadiusRatio,
        DEFAULT_PROPORTIONS.surfaceRadiusRatio)))
    if (radius <= CONTENT_INSET)
        return CONTENT_INSET
    const frameRadius = Math.min(
        Math.max(0, iconSize * Math.max(0, numberOr(activeRadiusRatio,
            DEFAULT_PROPORTIONS.activeRadiusRatio))),
        radius - CONTENT_INSET)
    const drop = Math.max(0, radius - CONTENT_INSET - frameRadius)
    const advance = Math.sqrt(Math.max(0,
        (radius - frameRadius) * (radius - frameRadius) - drop * drop))
    return Math.max(CONTENT_INSET, Math.ceil(radius - frameRadius - advance))
}

// ── Core layout calculator ──
//
// Parameters:
//   baseHeight  — user-configured ideal dock thickness (e.g. 60)
//   pinnedCount — number of pinned launcher icons
//   windowCount — number of open (non-pinned) window icons
//   hasInfoSlot — whether the right-side information slot is occupied
//   screenWidth — current screen width in pixels
//   hasAccessories — retain height and edge padding for an accessory-only row;
//                    the caller adds the accessories' reserved widths.
//   separatorCount — user-placed separators in the pinned run. Each slot is
//                    one icon spacing plus half a spacing on each side, and
//                    the row still inserts its normal gap on either side.
//
// Returns: {
//   dockHeight, contentThickness, contentInset, iconSize, dockWidth, edgeInset,
//   itemSpacing, dividerMargin, pillRadius, activeBackgroundGap,
//   iconUnits, infoUnits, dividerCount, separatorCount, capacityExceeded
// }
// The Dock length remains content-driven, but it must never exceed a ratio
// of the available screen length (width on a bottom dock, height on a side
// dock). Only spacing proportions and the cap ratio remain configurable.
export function computeLayout(
    baseHeight,
    pinnedCount,
    windowCount,
    hasInfoSlot,
    availableLength,
    proportions = {},
    maxLengthRatio = MAX_WIDTH_RATIO,
    infoUnitsOverride = INFO_UNITS,
    hasAccessories = false,
    separatorCount = 0,
    editButtonSize = 0
) {
    const p = resolveProportions(proportions)
    const activeGapRatio = activeBackgroundPadding(1, p.activeRadiusRatio)
    const maxWidth = availableLength * maxLengthRatio

    // ── Determine right-side information section ──
    const requestedInfoUnits = Number(infoUnitsOverride)
    const infoUnits = hasInfoSlot && Number.isFinite(requestedInfoUnits)
        ? Math.max(0, requestedInfoUnits) : 0
    // Count only dividers that are actually visible. Reserving space for a
    // hidden boundary made sparse docks a few pixels wider than their content.
    const dividerCount = (pinnedCount > 0 && windowCount > 0 ? 1 : 0)
        + (hasInfoSlot && pinnedCount + windowCount > 0 ? 1 : 0)
    const requestedSeparators = Math.floor(Number(separatorCount))
    const separators = Number.isFinite(requestedSeparators)
        ? Math.max(0, requestedSeparators) : 0

    // ── Item counts ──
    const appIconCount = pinnedCount + windowCount
    const iconUnits = appIconCount + infoUnits
    const itemCount = pinnedCount + windowCount + dividerCount
        + (hasInfoSlot ? 1 : 0) + separators + (editButtonSize > 0 ? 1 : 0)

    // Guard: nothing to show
    if (iconUnits <= 0 && !hasAccessories && !editButtonSize) {
        return {
            dockHeight: 0, contentThickness: 0, contentInset: 0,
            iconSize: 0, dockWidth: 0, edgeInset: 0,
            itemSpacing: 0, dividerMargin: 0,
            pillRadius: 0, activeBackgroundGap: 0,
            iconUnits: 0, infoUnits: 0, dividerCount: 0, separatorCount: 0,
            capacityExceeded: false
        }
    }

    const requestedHeight = Math.round(numberOr(baseHeight, MAX_DOCK_HEIGHT))
    const minimumHeight = minimumDockHeight()
    const targetHeight = clamp(requestedHeight, minimumHeight, MAX_DOCK_HEIGHT)

    // Width of the core row at a given artwork size and end inset. It uses the
    // same rounded spacing and separator floor the Row renders, so the solved
    // length is what the surface will actually show.
    function renderedWidth(iconSize, contentEndInset) {
        const itemSpacing = Math.round(iconSize * p.spacing)
        const dividerMargin = Math.round(iconSize * p.divmargin)
        return iconSize * (iconUnits
                + (appIconCount + (hasInfoSlot ? 1 : 0)) * 2 * activeGapRatio)
            + Math.max(0, itemCount - 1) * itemSpacing
            + 2 * dividerCount * dividerMargin
            + dividerCount * p.dividerWidth
            + separators * separatorSlotWidth(itemSpacing)
            + Math.min(iconSize, editButtonSize)
            + 2 * contentEndInset
    }

    // Accessory-only rows keep a usable height and the same inset without
    // reserving application slots. The nominal icon size only feeds spacing.
    if (iconUnits <= 0 && !editButtonSize) {
        const contentThickness = targetHeight - 2 * CONTENT_INSET
        const iconSize = iconSizeForThickness(contentThickness)
        const edgeInset = dockContentEndInset(iconSize, targetHeight,
            p.surfaceRadiusRatio, p.activeRadiusRatio)
        return {
            dockHeight: targetHeight,
            contentThickness,
            contentInset: CONTENT_INSET,
            iconSize,
            dockWidth: 2 * edgeInset,
            edgeInset,
            itemSpacing: Math.round(iconSize * p.spacing),
            dividerMargin: Math.round(iconSize * p.divmargin),
            pillRadius: Math.round(targetHeight * DEFAULT_PROPORTIONS.radius),
            activeBackgroundGap: iconSize * activeGapRatio,
            iconUnits: 0, infoUnits: 0, dividerCount: 0, separatorCount: 0,
            capacityExceeded: false
        }
    }

    // ── Solve thickness and artwork together ──
    // Thickness is the independent candidate variable; the artwork is the
    // largest that fits its content thickness. A tight length budget lowers
    // the candidate until the rendered row fits, keeping the inset fixed.
    let dockHeight = minimumHeight
    let iconSize = MIN_ICON_SIZE
    let edgeInset = dockContentEndInset(iconSize, dockHeight,
        p.surfaceRadiusRatio, p.activeRadiusRatio)
    let contentWidth = renderedWidth(iconSize, edgeInset)
    let capacityExceeded = true

    for (let candidate = targetHeight; candidate >= minimumHeight; candidate--) {
        const contentThickness = candidate - 2 * CONTENT_INSET
        const candidateIcon = iconSizeForThickness(contentThickness)
        if (candidateIcon < MIN_ICON_SIZE)
            continue
        const candidateInset = dockContentEndInset(candidateIcon, candidate,
            p.surfaceRadiusRatio, p.activeRadiusRatio)
        const candidateWidth = renderedWidth(candidateIcon, candidateInset)
        if (candidateWidth <= maxWidth + 1e-6) {
            dockHeight = candidate
            iconSize = candidateIcon
            edgeInset = candidateInset
            contentWidth = candidateWidth
            capacityExceeded = false
            break
        }
    }

    const contentThickness = dockHeight - 2 * CONTENT_INSET
    const itemSpacing = Math.round(iconSize * p.spacing)
    const dividerMargin = Math.round(iconSize * p.divmargin)
    const pillRadius = Math.round(dockHeight * DEFAULT_PROPORTIONS.radius)
    const dockWidth = Math.min(contentWidth, maxWidth)

    return {
        dockHeight,
        contentThickness,
        contentInset: CONTENT_INSET,
        iconSize,
        dockWidth,
        edgeInset,
        itemSpacing,
        dividerMargin,
        pillRadius,
        activeBackgroundGap: iconSize * activeGapRatio,
        iconUnits,
        infoUnits,
        dividerCount,
        separatorCount: separators,
        capacityExceeded,
    }
}

// User separator slot: the icon gap, plus half a gap on each side, with a
// pixel floor so the 2px hairline keeps a usable grab area when the adaptive
// layout shrinks the Dock. computeLayout reserves the same slot (including the
// row gap) so the solved length matches the rendered Row.
export const MIN_SEPARATOR_SLOT = 12

export function separatorSlotWidth(itemSpacing) {
    const spacing = Number(itemSpacing)
    if (!Number.isFinite(spacing) || spacing <= 0)
        return 0
    return Math.max(MIN_SEPARATOR_SLOT, spacing + spacing / 2 + spacing / 2)
}

export { MIN_ICON_SIZE, MAX_HEIGHT_RATIO, MAX_WIDTH_RATIO }
