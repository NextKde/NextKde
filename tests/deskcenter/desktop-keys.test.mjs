import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL(
    "../../shell/desktop/modules/deskcenter/DeskCenterWindow.qml", import.meta.url), "utf8");
const handlers = source.slice(source.indexOf("function handleIconKey(event)"),
    source.indexOf("function setSelectedPaths(paths)"));

const Qt = { Key_A: 65, Key_Delete: 16777223, Key_Return: 16777220, Key_Enter: 16777221, Key_F2: 16777265,
    ControlModifier: 0x04000000, ShiftModifier: 0x02000000, KeypadModifier: 0x20000000 };

// Press a key with the given files selected and return what it did.
function press(key, modifiers, selected, state = {}) {
    const did = [];
    const event = { key, modifiers, accepted: false };
    const entries = selected.map(name => ({ path: "/Desktop/" + name }));
    const context = {
        Qt, event,
        root: {
            groupsWidgetShown: false, editMode: false,
            desktopFiles: { trashEntries: files => did.push(["trash", files.length]) }
        },
        freeSlotDesktop: {
            renamingId: "", dragActive: false, selectedIds: entries.map(entry => entry.path),
            selectAll: () => did.push(["all"])
        },
        selectedPaths: entries.map(entry => entry.path),
        selectedEntries: () => entries,
        beginInlineRename: entry => did.push(["rename", entry.path]),
        DockTrashService: { celebrateDeposit() {} }
    };
    for (const [name, values] of Object.entries(state))
        Object.assign(context[name], values);
    const handled = runInNewContext(handlers + "\nhandleIconKey(event)", context);
    assert.equal(handled, did.length > 0);
    assert.equal(event.accepted, handled);
    if (did[0]?.[0] === "trash")
        assert.equal(context.freeSlotDesktop.selectedIds.length + context.selectedPaths.length, 0,
            "a second Delete must not find the files again");
    return did;
}

assert.deepEqual(press(Qt.Key_A, Qt.ControlModifier, []), [["all"]]);
assert.deepEqual(press(Qt.Key_A, 0, []), []);
assert.deepEqual(press(Qt.Key_Delete, 0, ["a", "b"]), [["trash", 2]]);
assert.deepEqual(press(Qt.Key_Delete, Qt.KeypadModifier, ["a"]), [["trash", 1]]);
assert.deepEqual(press(Qt.Key_Delete, 0, []), []);
// Shift+Delete means "delete for good" elsewhere, which the desktop cannot do.
assert.deepEqual(press(Qt.Key_Delete, Qt.ShiftModifier, ["a"]), []);
for (const key of [Qt.Key_F2, Qt.Key_Return, Qt.Key_Enter]) {
    assert.deepEqual(press(key, 0, ["a"]), [["rename", "/Desktop/a"]]);
    assert.deepEqual(press(key, 0, ["a", "b"]), []);
}
for (const state of [
    { root: { groupsWidgetShown: true } },
    { root: { editMode: true } },
    { freeSlotDesktop: { renamingId: "/Desktop/a" } },
    { freeSlotDesktop: { dragActive: true } }
]) {
    assert.deepEqual(press(Qt.Key_Delete, 0, ["a"], state), [], JSON.stringify(state));
    assert.deepEqual(press(Qt.Key_F2, 0, ["a"], state), []);
    assert.deepEqual(press(Qt.Key_A, Qt.ControlModifier, ["a"], state), []);
}

console.log("Desktop keys: select all, trash and rename act on visible icons only");
