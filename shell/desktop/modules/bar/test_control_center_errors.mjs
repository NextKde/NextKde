// What the control center shows when an action fails: a text in the language of
// the UI, gone again as soon as something else is tried.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const read = name => readFileSync(new URL(name, import.meta.url), "utf8")
const source = read("./ControlCenterService.qml")
const functions = source.match(/^    function .*(?:}|{\n[^]*?^    })$/gm).join("\n")

const logged = []
let answer = null
const context = vm.createContext({
    I18n: { tr: text => "tr:" + text },
    console: { warn: text => logged.push(text) },
    PlatformClient: { supports: () => true, request: (operation, payload, done) => answer && done(answer(operation)) },
    anyPanelOpen: false, lastSessionError: "", keepAwakeError: "",
    keepAwakeAvailable: true, keepAwakeEnabled: false, keepAwakeChangeInProgress: false,
    nightLightAvailable: true, nightLightEnabled: false, nightLightActive: false, nightLightChangeInProgress: false,
    screenshotInProgress: false, sessionActionInProgress: false, themeChangeInProgress: false,
    audioOutputs: [], audioOutputsRefreshInProgress: false, audioOutputChangeInProgress: false,
    _audioOutputReadError: "", _audioOutputChangeError: "",
})
context.service = context
vm.runInContext(functions, context)
context.refresh = () => {}

const fail = code => () => ({ ok: false, error: { code, message: "平台命令执行失败" } })
const succeed = () => ({ ok: true, result: {} })
const actions = {
    captureInteractiveScreenshot: "Screenshot failed",
    toggleDarkMode: "Failed to toggle theme",
    toggleNightLight: "Failed to toggle Night Light",
    suspendSystem: "Failed to suspend",
}
for (const [name, text] of Object.entries(actions)) {
    answer = fail("command-failed")
    logged.length = 0
    context[name]()
    assert.equal(context.lastSessionError, "tr:" + text)
    assert.match(logged.join(), /平台命令执行失败/, "the original message must stay in the log")
    answer = succeed
    context.toggleDarkMode()
    assert.equal(context.lastSessionError, "", name + " leaves an old error behind")
}
answer = fail("screenshot-unavailable")
context.captureInteractiveScreenshot()
assert.equal(context.lastSessionError, "tr:No screenshot tool is installed")

answer = fail("inhibit-failed")
context.toggleKeepAwake()
assert.equal(context.keepAwakeError, "tr:Failed to toggle Keep Awake")
context.setAudioOutput("sink")
assert.equal(context._audioOutputChangeError, "tr:Failed to switch output device")
context._audioOutputReadError = ""
logged.length = 0
context.refreshAudioOutputs()
context.refreshAudioOutputs()
assert.equal(context._audioOutputReadError, "tr:Could not read output devices")
assert.equal(logged.length, 1, "the poll must not fill the log")

for (const name of ["./ControlCenterService.qml", "../wallpaper/WallpaperService.qml"])
    assert.doesNotMatch(read(name), /(?:Error|errorMessage) = [^;\n]*error\?*\.message/, name)
console.log("Control center errors: passed")
