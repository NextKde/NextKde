import assert from "node:assert/strict";
import { test } from "node:test";
import { clockPosition, dropPosition, layout, measure } from "./BarLayout.mjs";

// Widths are local to the Bar content, after the host's layout margins.
const sizes = (width = 1200) => measure(width, 30, 180, 40, 240);
const bar = (position, width) => layout(sizes(width), position);
const drop = center => dropPosition(sizes(), center);

test("old or invalid preferences retain the original system, clock, menu, status order", () => {
    for (const value of [undefined, null, "1", false, {}, NaN, -0.1, 1.1])
        assert.equal(clockPosition(value), 0);
    assert.deepEqual(bar(0), {
        clockX: 38, clockWidth: 180, menuX: 230, menuWidth: 712, statusX: 960
    });
});

test("crossing the status area moves the whole cluster and preserves the right inset", () => {
    assert.equal(drop(1190), 1);
    assert.equal(drop(1240), 1);
    assert.deepEqual(bar(clockPosition(1)), {
        clockX: 1020, clockWidth: 180, menuX: 38, menuWidth: 712, statusX: 768
    });
    assert.equal(drop(130), 0);
    assert.equal(drop(-10), 0);
});

test("free drops preserve the clock center across resize and the menu ends before it", () => {
    const position = drop(420);
    assert.equal(position, 0.35);
    assert.equal(bar(position).clockX, 330);
    assert.equal(bar(position).menuWidth, 274);
    assert.equal(bar(clockPosition(position), 1600).clockX, 470);
    assert.equal(drop(604), 0.5);
    assert.equal(bar(0.5, 1150).clockX, 485);
});

test("shorten the date before losing access to the application menu", () => {
    for (const position of [0, 0.5, 1]) {
        const row = bar(position, 434);
        assert.equal(row.menuWidth, 34);
        assert.equal(row.clockWidth, 92);
        assert.ok(bar(position, 360).clockWidth >= 40);
    }
});

test("crowded bars constrain the date and menu without crossing either neighbor", () => {
    for (const width of [360, 480, 560, 800, 1248]) {
        for (const position of [0, 0.01, 0.5, 0.95, 1]) {
            const row = layout(measure(width, 30, 228.5, 40, 260), position);
            assert.ok(row.clockX >= 38 && row.clockWidth >= 0);
            assert.ok(row.menuWidth >= 0);
            const clockEnd = row.clockX + row.clockWidth;
            const menuEnd = row.menuX + row.menuWidth;
            if (position === 1) {
                assert.equal(clockEnd, width);
                assert.ok(row.statusX + 260 < row.clockX);
            } else {
                assert.equal(row.statusX + 260, width);
                assert.ok(clockEnd < row.statusX);
            }
            if (position === 0)
                assert.ok(clockEnd < row.menuX);
            else if (row.menuWidth > 0)
                assert.ok(menuEnd < row.clockX);
            assert.ok(menuEnd <= row.statusX);
        }
    }
});
