import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";
import * as GridSelection from "../../shell/desktop/modules/quicksearch/GridSelection.mjs";

// Arrow keys in the search grid, with the shipping window functions.
const source = readFileSync(new URL("../../shell/desktop/modules/quicksearch/QuickSearchWindow.qml", import.meta.url), "utf8");
const cut = name => {
    const at = source.indexOf(`    function ${name}(`);
    assert.notEqual(at, -1, name);
    return source.slice(at, source.indexOf("\n    }\n", at) + 7);
};
const Qt = { Key_Left: 1, Key_Right: 2, Key_Up: 3, Key_Down: 4, Key_A: 5,
    ShiftModifier: 1, ControlModifier: 2, AltModifier: 4, MetaModifier: 8, KeypadModifier: 16 };

function grid(resultCount, selectedIndex, overrides = {}) {
    const view = { positionViewAtIndex(index) { context.shown = index; } };
    const context = vm.createContext({ Qt, GridSelection, resultCount, selectedIndex,
        viewMode: "grid", gridColumnCount: 5, gridView: view, resultView: view,
        GridView: {}, ListView: {}, ...overrides });
    vm.runInContext(cut("moveInGrid") + cut("moveSelection"), context);
    return context;
}
function press(context, key, modifiers = 0) {
    return context.moveInGrid({ key, modifiers });
}
const after = (count, from, key) => {
    const context = grid(count, from);
    assert.equal(press(context, key), true);
    assert.equal(context.shown, context.selectedIndex);
    return context.selectedIndex;
};

test("up and down keep the column", () => {
    assert.equal(after(12, 1, Qt.Key_Down), 6);
    assert.equal(after(12, 6, Qt.Key_Up), 1);
});

test("left and right step through the results", () => {
    assert.equal(after(12, 4, Qt.Key_Right), 5);
    assert.equal(after(12, 5, Qt.Key_Left), 4);
    assert.equal(after(12, 11, Qt.Key_Right), 0);
    assert.equal(after(12, 0, Qt.Key_Left), 11);
});

test("a short last row takes the selection on its last result", () => {
    assert.equal(after(12, 8, Qt.Key_Down), 11);
    assert.equal(after(12, 3, Qt.Key_Up), 11);
});

test("leaving the grid enters it at the other end", () => {
    assert.equal(after(12, 11, Qt.Key_Down), 1);
    assert.equal(after(10, 2, Qt.Key_Up), 7);
    assert.equal(after(3, 1, Qt.Key_Down), 1);
});

test("every step stays on a result", () => {
    for (let count = 1; count <= 17; count++)
        for (let from = 0; from < count; from++)
            for (const key of [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down]) {
                const to = after(count, from, key);
                assert.ok(Number.isInteger(to) && to >= 0 && to < count, `${count} ${from} ${key} ${to}`);
            }
});

test("the list, text editing and an empty grid are left alone", () => {
    assert.equal(press(grid(12, 1, { viewMode: "list" }), Qt.Key_Down), false);
    assert.equal(press(grid(12, 1), Qt.Key_A), false);
    for (const modifier of [Qt.ShiftModifier, Qt.ControlModifier, Qt.AltModifier, Qt.MetaModifier])
        assert.equal(press(grid(12, 1), Qt.Key_Left, modifier), false);
    // Arrow keys on the number pad carry their own modifier.
    assert.equal(press(grid(12, 1), Qt.Key_Down, Qt.KeypadModifier), true);
    const empty = grid(0, 0);
    press(empty, Qt.Key_Down);
    assert.equal(empty.selectedIndex, 0);
});
