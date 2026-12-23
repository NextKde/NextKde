import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { normalize, display, equivalent } from "../../../../shared/qml/foundation/ShortcutCombos.mjs";

assert.equal(normalize("Win+B"), "Meta+B");
assert.equal(normalize(" Super + Shift + Space "), "Meta+Shift+Space");
assert.equal(display("Meta+Shift+Space"), "Win+Shift+Space");
assert.equal(normalize("ctrl+Win+b"), "Meta+Ctrl+B");
assert.equal(equivalent("Ctrl+Super+b", "Meta+Ctrl+B"), true);
assert.equal(normalize("Ctrl++"), "Ctrl++");
assert.equal(normalize("Win++"), "Meta++");
for (const value of ["", "Win", "Meta", "Win+", "Win+Bogus+B", "Win+B,Win+C"])
    assert.equal(normalize(value), "", value);

// Exercise the service's real rebinding/reset methods with fake persistence
// and platform endpoints. Alias conflicts must leave existing state intact.
const qml = readFileSync(new URL("./ShortcutsService.qml", import.meta.url), "utf8");
function method(name) {
    const start = qml.indexOf(`    function ${name}(`);
    assert.notEqual(start, -1);
    const open = qml.indexOf("{", start);
    let depth = 1, end = open + 1;
    while (depth > 0 && end < qml.length) {
        if (qml[end] === "{") depth++;
        if (qml[end] === "}") depth--;
        end++;
    }
    return qml.slice(start, end).trim();
}
const defaults = [
    { id: "launcher", description: "启动器", combo: "Meta+Space" },
    { id: "control", description: "控制中心", combo: "Meta+B" }
];
let writes = 0;
const overrides = {};
const factory = new Function("ShortcutCombos", "defaults", "overrides", "saveTimer",
    "overridesChanged", "applyToPlatform", "I18n",
    method("isValidCombo") + "\n" + method("effectiveShortcuts") + "\n"
    + method("_snapshotObject") + "\n" + method("updateShortcut") + "\n"
    + method("resetShortcut") + "\nreturn {updateShortcut, resetShortcut};");
const service = factory({ normalize, display, equivalent }, defaults, overrides,
    { restart() { writes++; } }, () => {}, () => {}, {
        tr(text) {
            return { arg() { return this; }, toString() { return text; } };
        }
    });
assert.equal(service.updateShortcut("control", "Win+B").error, "");
assert.equal(writes, 0, "re-entering an equivalent existing binding writes nothing");
assert.match(service.updateShortcut("control", "Super+Space").error.toString(), /already used/);
assert.deepEqual(overrides, {});
assert.equal(service.updateShortcut("control", "Win+Shift+B").error, "");
assert.equal(overrides.control, "Meta+Shift+B");
assert.equal(service.updateShortcut("launcher", "Win+B").error, "");
assert.match(service.resetShortcut("control").error.toString(), /already used/);
assert.equal(overrides.control, "Meta+Shift+B", "conflicting reset preserves the custom binding");
console.log("Win/Meta aliases and non-destructive shortcut conflicts: passed");

// Generated Exec must terminate QS CLI parsing and preserve paths with spaces.
const execFor = new Function("Quickshell", method("_execFor") + "\nreturn _execFor;");
const installed = execFor({ shellDir: "/tmp/fixture/.config/quickshell/kos",
    env(name) { return name === "HOME" ? "/tmp/fixture" : ""; } });
assert.equal(installed({target: "stage-sidebar", action: "show"}),
    "qs -c kos ipc call -- stage-sidebar show");
const development = execFor({ shellDir: "/tmp/KOS user's shell",
    env(name) { return name === "HOME" ? "/tmp/fixture" : ""; } });
assert.equal(development({target: "control-center", action: "toggle"}),
    "qs --path '/tmp/KOS user'\\''s shell' ipc call -- control-center toggle");
console.log("QS IPC command terminator and path quoting: passed");
