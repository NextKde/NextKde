import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import {
    catalogIsLoaded,
    shouldKeepRow,
    usableIconSource,
} from "../../shell/desktop/modules/deskcenter/ActivityAppRows.mjs";
import {
    rowHeight as fittedRowHeight,
    visibleRowCount,
} from "../../widgets/org.nextkde.widget.activity/ActivityLayout.mjs";

// Regression for the activity card (widget "Activity", zh-CN "活动时长"):
//
// 1. The data service keeps today's app ledger until the day rolls over, so an
//    uninstalled application stayed in the widget with the icon name captured
//    while it was foreground. Quickshell answers an unknown image://icon/<name>
//    with a black/purple missing-icon checkerboard ("花屏"), not an image
//    error, so the widget could not fall back on its own.
// 2. The 2x2 card laid out six app rows at a hard minimum height. On a
//    1707x1067 desktop (2x2 card ≈ 328 px, app area ≈ 112 px) six rows need
//    133 px, so the last row was clipped at the card's bottom boundary.

test("an empty desktop-entry catalogue is still loaded", () => {
    assert.equal(catalogIsLoaded(null), false);
    assert.equal(catalogIsLoaded(undefined), false);
    // DesktopEntries constructs an empty model before its synchronous first
    // scan. Its length must not be mistaken for "not scanned yet".
    assert.equal(catalogIsLoaded({}), true);
});

test("activity rows survive only while their desktop entry resolves", () => {
    // Installed apps keep their row after they are closed.
    assert.equal(shouldKeepRow(true, true), true);
    // An uninstalled app disappears even if its process and window survive.
    assert.equal(shouldKeepRow(false, true), false);
    // Before the first desktop-entry scan every lookup fails. Filtering then
    // would blank a ledger restored from an earlier session.
    assert.equal(shouldKeepRow(false, false), true);
});

test("icon validation preserves only renderable provider sources", () => {
    const resolvesIcon = name => name === "org.example.App"
        || name === "org.example.Fallback"
        || name === "helium-browser";

    assert.equal(usableIconSource("image://icon/org.example.App", resolvesIcon),
        "image://icon/org.example.App");
    assert.equal(usableIconSource("image://icon/org.example.Gone", resolvesIcon), "");
    assert.equal(usableIconSource(
        "image://icon/org.example.Gone?fallback=org.example.Fallback", resolvesIcon),
    "image://icon/org.example.Gone?fallback=org.example.Fallback");
    assert.equal(usableIconSource(
        "image://icon/org.example.App?fallback=org.example.Missing", resolvesIcon),
    "image://icon/org.example.App?fallback=org.example.Missing");
    assert.equal(usableIconSource(
        "image://icon/org.example.Gone?fallback=org.example.Missing", resolvesIcon), "");

    // The provider accepts a single fallback query only. It does not own path,
    // size selection or arbitrary query parameters.
    for (const invalid of [
        "image://icon/org.example.App?path=/tmp/custom-icon.png",
        "image://icon/org.example.App?size=32",
        "image://icon/org.example.App?unknown=value",
        "image://icon/org.example.App?fallback=org.example.Fallback&size=32",
        "image://icon/org.example.App?size=32&fallback=org.example.Fallback",
        "image://icon/org.example.App?",
        "image://icon/org.example.App?fallback",
        "image://icon/org.example.App?fallback=",
        "image://icon/org.example.App?fallback=org.example.Fallback&",
        "image://icon/?fallback=org.example.Fallback",
        "image://icon/org.example.App%ZZ",
        "image://icon/org.example.App?fallback=%ZZ",
    ])
        assert.equal(usableIconSource(invalid, resolvesIcon), "", invalid);

    // A provider wrapper carries a theme name, not an arbitrary scheme or
    // path. Percent-encoded delimiters must not bypass that rule.
    const resolvesEverything = () => true;
    for (const invalid of [
        "image://icon/file:/tmp/icon.png",
        "image://icon/file%3A/tmp/icon.png",
        "image://icon/http%3A%2F%2Fexample.test/icon.png",
        "image://icon/qrc:/icons/app.svg",
        "image://icon/:/icons/app.svg",
        "image://icon/org.example/App",
        "image://icon/org.example%2FApp",
        "image://icon/org.example%3AApp",
        "image://icon/org.example.App?fallback=/tmp/fallback.png",
        "image://icon/org.example.App?fallback=file%3A/tmp/fallback.png",
        "image://icon/org.example.App?fallback=org.example%2FFallback",
    ])
        assert.equal(usableIconSource(invalid, resolvesEverything), "", invalid);

    // Absolute artwork is safe on the provider only when its probe succeeds.
    // Otherwise it remains a file URL so a decode failure cannot become the
    // provider's missing-image checkerboard.
    const absolute = " /usr/share/icons/custom/app.svg ";
    assert.equal(usableIconSource(absolute, resolvesIcon),
        "file:///usr/share/icons/custom/app.svg");
    assert.equal(usableIconSource(absolute, name => name === "/usr/share/icons/custom/app.svg"),
        "image://icon//usr/share/icons/custom/app.svg");
    assert.equal(usableIconSource("image://icon//usr/share/icons/custom/app.svg",
        name => name === "/usr/share/icons/custom/app.svg"),
    "image://icon//usr/share/icons/custom/app.svg");
    assert.equal(usableIconSource("image://icon//usr/share/icons/custom/missing.svg",
        resolvesIcon), "");

    // Explicit URLs remain independent of theme lookup. Bare names are kept
    // only after resolution and are made into provider URLs.
    for (const explicit of [
        "file:///home/u/.local/share/icons/app.png",
        "qrc:/icons/app.svg",
        ":/icons/app.svg",
        "data:image/svg+xml,%3Csvg/%3E",
        "https://example.test/icon.png",
    ])
        assert.equal(usableIconSource(` ${explicit} `, resolvesEverything), explicit);
    assert.equal(usableIconSource(" org.example.App ", resolvesIcon),
        "image://icon/org.example.App");
    assert.equal(usableIconSource("org.example.Gone", resolvesIcon), "");
    assert.equal(usableIconSource("", resolvesIcon), "");
    assert.equal(usableIconSource(null, resolvesIcon), "");
});

test("icons resolved through Qt theme fallbacks stay renderable", () => {
    // QIcon::hasThemeIcon("helium-browser") is false when the active theme
    // only carries helium.svg, but QIcon::fromTheme (used by Quickshell's
    // provider) resolves the fallback and renders it. The widget must keep
    // the source instead of falling back to its letter badge.
    const resolvesIcon = name => name === "helium-browser";
    assert.equal(usableIconSource("image://icon/helium-browser", resolvesIcon),
        "image://icon/helium-browser");
});

const content = readFileSync(
    new URL("../../widgets/org.nextkde.widget.activity/ActivityContent.qml", import.meta.url), "utf8");
const hostService = readFileSync(
    new URL("../../shell/desktop/modules/deskcenter/WidgetHostService.qml", import.meta.url), "utf8");

function block(marker, nextMarker) {
    const start = content.indexOf(marker);
    assert.ok(start > 0, `marker ${JSON.stringify(marker)} moved; update this test`);
    if (!nextMarker)
        return content.slice(start);
    const end = content.indexOf(nextMarker, start);
    assert.ok(end > start, `marker ${JSON.stringify(nextMarker)} moved; update this test`);
    return content.slice(start, end);
}

function intConstant(source, name) {
    const match = new RegExp(`readonly property int ${name}: (\\d+)`).exec(source);
    assert.ok(match, `missing constant ${name}; update this test`);
    return Number(match[1]);
}

test("activity host probes icons the same way as the provider", () => {
    assert.match(hostService,
        /ActivityAppRows\.usableIconSource\(icon,\s*themeName\s*=>\s*SystemIconResolver\.canResolveThemeIcon\(themeName\)/,
        "the host must validate through the shared provider-equivalent resolver");
    assert.doesNotMatch(hostService, /Quickshell\.(?:hasThemeIcon|iconPath)/,
        "the host must not reach around SystemIconResolver");
    assert.doesNotMatch(hostService,
        /themeName\s*=>\s*Quickshell\.(?:hasThemeIcon|iconPath)/,
        "hasThemeIcon rejects fallback names the icon provider renders; see helium-browser");
});

test("catalogue readiness never depends on the number of installed entries", () => {
    assert.match(hostService,
        /ActivityAppRows\.catalogIsLoaded\(\s*DesktopEntries\.applications\)/,
        "the host must detect the catalogue model, not a non-empty scan result");
    assert.doesNotMatch(hostService, /DesktopEntries\.applications\?\.values\.length/,
        "an empty catalogue is still a completed scan");
});

test("both activity views use the shared row-fitting helpers", () => {
    assert.match(content, /import "ActivityLayout\.mjs" as ActivityLayout/);
    const split = block("id: splitRightPane", "// ── 2x2");
    const tall = block("id: tallAppsArea");
    assert.match(split, /ActivityLayout\.visibleRowCount\(/);
    assert.match(tall, /ActivityLayout\.visibleRowCount\(/);
    assert.match(tall, /ActivityLayout\.rowHeight\(/);
});

// Any edit that drops an availability term, or renders root.topApps directly
// again, fails here instead of clipping the last app on a user's desktop.
test("2x2 app rows always fit above the card's bottom edge", () => {
    const tall = block("id: tallAppsArea");
    const rowSpacing = intConstant(tall, "rowSpacing");
    const minRowHeight = intConstant(tall, "minRowHeight");
    const maxRowHeight = intConstant(tall, "maxRowHeight");
    const maxRows = intConstant(tall, "maxRows");
    const bottomGap = intConstant(tall, "bottomGap");

    assert.match(tall, /model: tallAppsArea\.rows/,
        "the repeater must render the height-bounded row slice");
    assert.doesNotMatch(tall, /model: root\.topApps/,
        "rendering all top apps ignores the available height");

    for (let height = 0; height <= 400; height += 1) {
        const count = visibleRowCount(
            height, minRowHeight, rowSpacing, bottomGap, maxRows);
        if (count === 0)
            continue;
        const total = count * fittedRowHeight(
            height, count, minRowHeight, maxRowHeight, rowSpacing, bottomGap)
            + (count - 1) * rowSpacing;
        assert.ok(total <= height - bottomGap + 1e-9,
            `${count} rows use ${total} px of ${height - bottomGap} available at height ${height}`);
        assert.ok(total <= height, "rows must not cross the card boundary");
    }

    // The reported desktop: 1707 px wide, 1.5x scale, 10-column grid
    // (cell ≈ 160.1), so a 2x2 card is ≈ 328 px and the list area ≈ 114 px.
    const reportedArea = 114;
    assert.equal(visibleRowCount(
        reportedArea, minRowHeight, rowSpacing, bottomGap, maxRows), 5);
    const fixedSix = 6 * minRowHeight + 5 * rowSpacing;
    assert.ok(fixedSix > reportedArea,
        "the old fixed six-row list still overflows the reported card");
    assert.ok(5 * fittedRowHeight(
        reportedArea, 5, minRowHeight, maxRowHeight, rowSpacing, bottomGap)
        + 4 * rowSpacing <= reportedArea - bottomGap,
        "five rows must leave the bottom gap clear");
});

// The 2x1 split view has the same failure mode on short cards. It is centred
// rather than bottom-anchored, so it must derive its capacity and shift up by
// half of the reserved gap.
test("2x1 app rows fit and leave the bottom gap clear", () => {
    const split = block("id: splitRightPane", "// ── 2x2");
    const rowHeight = intConstant(split, "rowHeight");
    const rowSpacing = intConstant(split, "rowSpacing");
    const bottomGap = intConstant(split, "bottomGap");

    assert.match(split, /model: splitRightPane\.rows/,
        "the repeater must render the height-bounded row slice");
    assert.doesNotMatch(split, /model: root\.topApps/,
        "rendering all top apps ignores the pane height");
    assert.match(split,
        /anchors\.verticalCenterOffset: -splitRightPane\.bottomGap \/ 2/,
    "the centred rows must shift up so the bottom gap remains visible");

    for (let height = 0; height <= 400; height += 1) {
        const count = visibleRowCount(
            height, rowHeight, rowSpacing, bottomGap, 6);
        if (count === 0)
            continue;
        const total = count * rowHeight + (count - 1) * rowSpacing;
        assert.ok(total <= height - bottomGap + 1e-9,
            `${count} rows use ${total} px of ${height - bottomGap} available at height ${height}`);
        const bottomMargin = (height - total) / 2 + bottomGap / 2;
        assert.ok(bottomMargin >= bottomGap - 1e-9,
            `bottom margin ${bottomMargin} must reserve ${bottomGap} px at height ${height}`);
    }
});
