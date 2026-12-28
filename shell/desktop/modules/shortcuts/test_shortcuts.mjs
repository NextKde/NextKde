// Which key each shortcut ends up with. The platform refuses the whole set when
// two entries share one, so that must never be saved or published.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("./ShortcutsService.qml", import.meta.url), "utf8")
const defaults = source.match(/readonly property var defaults: (\[\n[^]*?\n    \])/)[1]
const functions = source.match(/^    function .*(?:}|{\n[^]*?^    })$/gm).join("\n")

function service(stored) {
    const context = vm.createContext({
        I18n: { tr: text => text }, console,
        JsonConfigStore: {
            readPath: (path, done) => done(stored ? JSON.stringify({ overrides: stored }) : "", !!stored),
        },
        configPath: "", saveTimer: { restart() {} }, overridesChanged() {},
        overrides: {}, ready: false,
    })
    context.service = context
    // QString.arg(), as used on translated texts.
    vm.runInContext("String.prototype.arg = function(value) { return this.replace(/%\\d/, value) }", context)
    vm.runInContext("defaults = " + defaults + "\n" + functions, context)
    context.applyToPlatform = () => {}
    context._load()
    return context
}
const keys = context => Object.fromEntries(context.effectiveShortcuts().map(item => [item.id.slice(14), item.combo]))
const id = name => "net.local.kos-" + name

const context = service()
assert.equal(new Set(Object.values(keys(context))).size, context.defaults.length)
assert.equal(keys(context).stage, "Meta+Y")

// Give the key of the stage to the overview, then try to reset the stage.
assert.equal(context.updateShortcut(id("stage"), "Meta+F").error, "")
assert.equal(context.updateShortcut(id("overview"), "Meta+Y").error, "")
assert.match(context.resetShortcut(id("stage")).error, /Meta\+Y is already used by "Workspace Overview"/)
assert.equal(keys(context).stage, "Meta+F")
assert.equal(context.resetShortcut(id("overview")).error, "")
assert.equal(context.resetShortcut(id("stage")).error, "")
assert.equal(keys(context).stage, "Meta+Y")
assert.match(context.updateShortcut(id("stage"), "Meta+Tab").error, /already used/)

for (const combo of ["Meta+!", "Meta+,", "Meta++", "Ctrl+[", "F9"])
    assert.equal(context.updateShortcut(id("clipboard"), combo).error, "", combo)
for (const combo of ["", "Meta+", "+A", "Meta++A"])
    assert.notEqual(context.updateShortcut(id("clipboard"), combo).error, "", combo)

// A file from before, in which that reset already happened.
assert.deepEqual(keys(service({ [id("overview")]: "Meta+Y", [id("launcher")]: "Meta+F" })),
    { ...keys(service()), launcher: "Meta+F" })
// Two entries that swapped their keys are fine.
const swapped = keys(service({ [id("overview")]: "Meta+Y", [id("stage")]: "Meta+Tab" }))
assert.deepEqual([swapped.overview, swapped.stage], ["Meta+Y", "Meta+Tab"])
console.log("Shortcuts: conflicts, resets and symbol keys passed")
