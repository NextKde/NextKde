import QtQuick

// ────────────────────────────────────────────────────────────────
// DockDivider — Hairline separator between dock sections.
// The slot uses the content thickness; the painted line remains a
// fraction of the full dock height (both centred vertically).
// Can be toggled visible (e.g. second divider hides with music).
// ────────────────────────────────────────────────────────────────

Rectangle {
    id: divider

    // ── Inputs ──
    property int dockHeight:   60
    property int contentThickness: dockHeight
    property int dividerWidth: 1
    property int sideMargin:   8
    property real lineHeightRatio: 0.45
    property color lineColor: ThemeService.dividerColor
    property real lineOpacity: 0.55
    property real lineRadius: dividerWidth / 2

    // ── Layout ──
    width: dividerWidth + sideMargin * 2   // total slot width including margins
    height: contentThickness
    color: "transparent"
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined

    // Slide with the magnified row so section breaks keep their place between
    // the spreading icons (see DockContainer's hover spread). The container is
    // found by walking up; the walk re-runs with every spread evaluation, so
    // it never depends on a stale layout.
    transform: Translate {
        x: {
            let p = divider.parent
            while (p && typeof p.spreadFor !== "function")
                p = p.parent
            return p ? p.spreadFor(divider) : 0
        }
    }

    // The visible line (centered in the slot)
    Rectangle {
        width:  divider.dividerWidth
        height: divider.dockHeight * divider.lineHeightRatio
        radius: divider.lineRadius
        anchors.centerIn: parent
        color: divider.lineColor
        opacity: divider.lineOpacity
    }

    // ── Visibility animation ──
    Behavior on width {
        enabled: divider.visible
        NumberAnimation {
            duration: DockAnimation.musicExpandDuration
            easing.type: DockAnimation.musicExpandEasing
        }
    }
}
