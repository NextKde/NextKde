import assert from "node:assert/strict";
import { selectable, step } from "./ContextMenuKeys.mjs";

const plain = [
    { separator: true },
    { label: "One" },
    { label: "Off", enabled: false },
    { separator: true, label: "ignored" },
    { label: "Two" },
    { label: "" },
];
assert.deepEqual(plain.map(selectable), [false, true, false, false, true, false]);
assert.equal(selectable(undefined), false);

// First and last from nowhere, then on in either direction, around both ends.
assert.equal(step(plain, -1, 1), 1);
assert.equal(step(plain, -1, -1), 4);
assert.equal(step(plain, 1, 1), 4);
assert.equal(step(plain, 4, 1), 1);
assert.equal(step(plain, 1, -1), 4);
// A row that is gone counts as none.
assert.equal(step(plain, 9, 1), 1);
assert.equal(step(plain, 9, -1), 4);

// Tray menus wrap a live QsMenuEntry; its own state decides, not the wrapper's.
const live = [
    { entry: { text: "Open", enabled: true, isSeparator: false } },
    { entry: { text: "", isSeparator: true } },
    { entry: { text: "Quit", enabled: false, isSeparator: false } },
];
assert.deepEqual(live.map(selectable), [true, false, false]);
assert.equal(step(live, 0, 1), 0, "the only usable row stays chosen");

assert.equal(step([], -1, 1), -1);
assert.equal(step(undefined, -1, 1), -1);
assert.equal(step([{ separator: true }], -1, -1), -1);
console.log("context menu keys: ok");
