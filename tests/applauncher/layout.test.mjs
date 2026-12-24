import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

// The launcher's saved layout, with the shipping service functions.
const source = readFileSync(new URL("../../shell/desktop/modules/applauncher/AppLauncherConfigService.qml", import.meta.url), "utf8");
const functions = source.slice(source.indexOf("    function _normalizeRootItems("),
    source.indexOf("    // Per-app presentation is persisted here"))
    + source.slice(source.indexOf("    // Reorder only root-grid entries."),
        source.indexOf("    property Timer _saveTimer:"));

function launcher(layout) {
    const context = vm.createContext({ rootItems: [], scheduleSave() {}, console: { log() {} },
        I18n: { tr: text => text } });
    vm.runInContext(functions, context);
    // "a", or ["id", "b", "c"] for a folder.
    context.rootItems = layout.map(item => typeof item === "string" ? { type: "app", appId: item }
        : { type: "folder", id: item[0], name: item[0], appIds: item.slice(1) });
    return context;
}
const saved = context => JSON.parse(JSON.stringify(context.rootItems)).map(item => item.type === "app"
    ? item.appId : [item.id.startsWith("folder-") ? "new" : item.id, ...item.appIds]);
// What the launcher window passes: installed applications that are not hidden.
const shown = ids => ids.split("").map(id => ({ id, name: id }));

test("moving an app keeps hidden ones in their folder", () => {
    const context = launcher(["a", ["work", "b", "x", "c"], "d", "e"]);
    assert.equal(context.moveApplication("e", 0, shown("abcde")), true);
    assert.deepEqual(saved(context), ["e", "a", ["work", "b", "x", "c"], "d"]);
    assert.equal(context.moveRootItem("folder", "work", 0, shown("abcde")), true);
    assert.deepEqual(saved(context), [["work", "b", "x", "c"], "e", "a", "d"]);
});

test("hidden apps and folders without a visible app keep their place", () => {
    const context = launcher(["a", "x", ["games", "y", "z"], "b", "c"]);
    assert.equal(context.moveApplication("c", 0, shown("abc")), true);
    assert.deepEqual(saved(context), ["c", "x", ["games", "y", "z"], "a", "b"]);
});

test("new applications are saved after the known ones", () => {
    const context = launcher(["a", "x", "b"]);
    assert.equal(context.moveApplication("n", 1, shown("abn")), true);
    assert.deepEqual(saved(context), ["a", "x", "n", "b"]);
});

test("a new folder takes its two apps and nothing else", () => {
    const context = launcher(["a", "x", "b", ["work", "c", "y"], "d"]);
    assert.equal(context.createFolder("d", "b", shown("abcd")), true);
    assert.deepEqual(saved(context), ["a", "x", ["new", "b", "d"], ["work", "c", "y"]]);
});

test("an app that is not saved yet can go into a folder", () => {
    const context = launcher(["a", ["work", "b", "x"], "y"]);
    assert.equal(context.addApplicationToFolder("n", "work", shown("abn")), true);
    assert.deepEqual(saved(context), ["a", ["work", "b", "x", "n"], "y"]);
});

test("positions inside a folder count what the folder shows", () => {
    const context = launcher([["work", "x", "a", "b", "y", "c"]]);
    assert.equal(context.moveApplicationWithinFolder("c", "work", 0, shown("abc")), true);
    assert.deepEqual(saved(context), [["work", "x", "c", "a", "y", "b"]]);
    assert.equal(context.moveApplicationWithinFolder("c", "work", 0, shown("abc")), false);
    assert.equal(context.moveApplicationWithinFolder("x", "work", 1, shown("abc")), false);
});
