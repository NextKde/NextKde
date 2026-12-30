import assert from "node:assert/strict";
import { navigation, keys } from "./window-source.mjs";
import { test } from "node:test";
import vm from "node:vm";
import * as GridSelection from "../../shell/desktop/modules/quicksearch/GridSelection.mjs";
import * as Ranking from "../../shell/desktop/modules/quicksearch/SearchRanking.mjs";

const script = new vm.Script(`${navigation}\n(${keys.slice(keys.indexOf(":") + 1)})`);
const Qt = { Key_Left: 1, Key_Right: 2, Key_Up: 3, Key_Down: 4, Key_A: 5, Key_N: 6, Key_P: 7,
    Key_0: 48, Key_1: 49, Key_2: 50, Key_3: 51, Key_Escape: 16777216,
    ShiftModifier: 1, ControlModifier: 2, AltModifier: 4, MetaModifier: 8, KeypadModifier: 16 };

function grid(resultCount, selectedIndex, overrides = {}) {
    const view = { positionViewAtIndex(index) { context.shown = index; } };
    const results = Array.from({ length: resultCount }, (_, index) => ({ kind: "file", path: "/item-" + index }));
    const context = vm.createContext({ Qt, GridSelection, Ranking, resultCount, selectedIndex,
        results, selectedKey: "", mode: "file", modeRequested(name) { context.mode = name; },
        viewMode: "grid", gridColumnCount: 5, gridView: view, resultView: view,
        GridView: {}, ListView: {}, searchInput: { inputMethodComposing: false }, ...overrides });
    context.root = context;
    context.dispatch = script.runInContext(context);
    return context;
}
function press(context, key, modifiers = 0) {
    const event = { key, modifiers, accepted: false };
    context.dispatch(event);
    return event.accepted;
}
const after = (count, from, key) => {
    const context = grid(count, from);
    assert.equal(press(context, key), true);
    assert.equal(context.shown, context.selectedIndex);
    assert.equal(context.selectedKey, "file:/item-" + context.selectedIndex);
    return context.selectedIndex;
};

test("up and down keep the column", () => {
    assert.equal(after(12, 1, Qt.Key_Down), 6);
    assert.equal(after(12, 6, Qt.Key_Up), 1);
});

test("mode shortcuts work in both views and leave composition alone", () => {
    for (const viewMode of ["grid", "list"]) {
        const context = grid(12, 1, { viewMode });
        for (const [key, mode] of [[Qt.Key_0, "all"], [Qt.Key_1, "app"],
                                  [Qt.Key_2, "file"], [Qt.Key_3, "window"]]) {
            assert.equal(press(context, key, Qt.ControlModifier), true);
            assert.equal(context.mode, mode);
        }
        context.searchInput.inputMethodComposing = true;
        assert.equal(press(context, Qt.Key_2, Qt.ControlModifier), false);
        assert.equal(context.mode, "window");
    }
});

test("left and right step through the results", () => {
    assert.equal(after(12, 4, Qt.Key_Right), 5);
    assert.equal(after(12, 5, Qt.Key_Left), 4);
    assert.equal(after(12, 11, Qt.Key_Right), 0);
    assert.equal(after(12, 0, Qt.Key_Left), 11);
});

test("a committed candidate releases search keys even when Qt still reports composition", () => {
    let closes = 0;
    const searchInput = { inputMethodComposing: true, preeditText: "nihao" };
    const context = grid(12, 1, { searchInput, inputPanelIdle: true, closeRequested() { closes++; } });
    assert.equal(press(context, Qt.Key_Escape), false);
    assert.equal(press(context, Qt.Key_Down), false);
    searchInput.preeditText = "";
    context.inputPanelIdle = false;
    assert.equal(press(context, Qt.Key_Escape), false);
    assert.equal(closes, 0);
    context.inputPanelIdle = true;
    assert.equal(press(context, Qt.Key_Down), true);
    assert.equal(context.selectedIndex, 6);
    assert.equal(press(context, Qt.Key_Escape), true);
    assert.equal(closes, 1);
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
    for (let count = 2; count <= 17; count++)
        for (let from = 0; from < count; from++)
            for (const key of [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down]) {
                const to = after(count, from, key);
                assert.ok(Number.isInteger(to) && to >= 0 && to < count, `${count} ${from} ${key} ${to}`);
            }
});

test("editing and composition leave arrows to the input", () => {
    const normal = grid(12, 1);
    const composing = grid(12, 1, { searchInput: { inputMethodComposing: true } });
    assert.equal(press(normal, Qt.Key_A), false);
    for (const key of [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down]) {
        for (const modifier of [Qt.ShiftModifier, Qt.ControlModifier, Qt.AltModifier, Qt.MetaModifier])
            assert.equal(press(normal, key, modifier), false);
        assert.equal(press(composing, key), false);
        for (const count of [0, 1]) {
            const context = grid(count, 0);
            assert.equal(press(context, key), false);
            assert.equal(context.selectedIndex, 0);
            assert.equal(context.shown, undefined);
        }
    }
    assert.equal(normal.shown, undefined);
    assert.equal(composing.shown, undefined);
});

test("list arrows, keypad and Ctrl+N/P keep their navigation semantics", () => {
    const list = grid(12, 1, { viewMode: "list" });
    assert.equal(press(list, Qt.Key_Right), false);
    assert.equal(press(list, Qt.Key_Down), true);
    assert.equal(list.selectedIndex, 2);
    assert.equal(press(list, Qt.Key_Up), true);
    assert.equal(list.selectedIndex, 1);
    const context = grid(12, 1);
    assert.equal(press(context, Qt.Key_Down, Qt.KeypadModifier), true);
    assert.equal(context.selectedIndex, 6);
    for (const view of [list, context]) {
        const start = view.selectedIndex;
        assert.equal(press(view, Qt.Key_N, Qt.ControlModifier), true);
        assert.equal(view.selectedIndex, start + 1);
        assert.equal(press(view, Qt.Key_P, Qt.ControlModifier), true);
        assert.equal(view.selectedIndex, start);
    }
});
