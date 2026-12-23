import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

// Exercise the shipping IPC methods without a desktop or a platform process.
// The endpoints are mocked; selection, wrappers, snapshots and safeguards are
// the actual DesktopEnvironment.qml code, not a second implementation.
const qml = readFileSync(new URL("../../DesktopEnvironment.qml", import.meta.url), "utf8");
const start = qml.indexOf("        function _resolveOutput(");
const end = qml.indexOf("\n    readonly property bool barIntegratedWithDock:", start);
assert(start >= 0 && end > start);
const helperStart = qml.indexOf("    function _wallpaperStates(");
const helperEnd = qml.indexOf("\n    // Settings edits", helperStart);
assert(helperStart >= 0 && helperEnd > helperStart);
const methods = (qml.slice(helperStart, helperEnd) + qml.slice(start, end).replace(/\n    \}\s*$/u, ""))
    .replace(/shell\._wallpaperStates/gu, "_wallpaperStates")
    .replace(/(\w+)\s*:\s*(string|bool|int|real)(?=[,)])/gu, "$1")
    .replace(/\)\s*:\s*(string|void|var)\s*\{/gu, ") {");
const names = [...methods.matchAll(/function (\w+)\(/gu)].map(match => match[1]);
const legacy = names.filter(name => !name.startsWith("_") && !name.endsWith("For"));
assert.equal(legacy.length, 24);
for (const name of legacy) assert(names.includes(name + "For"), name);

const calls = [];
const primary = {name: "DP-1", width: 3072, height: 1728};
const secondary = {name: "DP-2", width: 1200, height: 1920};
const lifecycle = {activeScreen: primary, usableScreens: [primary, secondary]};
function state(name) {
    const wallpaper = {
        wallpaperUrl: "/" + name + ".png", mode: "image", themeId: "", themeEconomical: true,
        themeAnimated: true, themeSpeed: 0.5, themeParticleCount: 80, fitMode: "cover",
        transition: "fade", transitionOptions: {}, slideshowImages: [], library: [],
        slideshowEnabled: false, slideshowIntervalMinutes: 30, slideshowFolder: "",
        takeoverEnabled: true, takeoverPending: false, takeoverAvailable: true, errorMessage: ""
    };
    const preview = {active: false, image: "", mode: "image", selectedImages: [],
        imageCatalog: [], colorCatalog: [], intervalMinutes: 30, pending: false,
        errorMessage: "", available: true};
    const spatial = {enabled: true, ready: true, prepared: true, requestInFlight: false,
        preparationRequested: false, waitingForResources: false, errorMessage: ""};
    const theme = {running: false, idleDelay: {running: false}, hasVisibleWindows: false,
        phase: 0, preview: false};
    function record(target, method, effect = () => true) {
        target[method] = (...args) => {
            calls.push({output: name, method, args});
            return effect(...args);
        };
    }
    for (const method of ["setTransitionOptions", "chooseTheme", "setThemeEconomical",
        "chooseVideo", "setVideoOptions", "stopVideo", "setThemeMotion", "setTakeoverEnabled", "setTransition", "setSlideshow"])
        record(wallpaper, method);
    record(wallpaper, "chooseImage", path => { wallpaper.wallpaperUrl = path; return true; });
    record(wallpaper, "setFitMode", mode => { wallpaper.fitMode = mode; return true; });
    record(preview, "begin", path => { preview.active = true; preview.image = path; return true; });
    record(preview, "beginSession", path => { preview.active = true; preview.image = path; return true; });
    record(preview, "setThumbnails");
    record(preview, "chooseColor", () => false);
    record(spatial, "setEnabled", enabled => { spatial.enabled = enabled; return true; });
    record(spatial, "prepareForEnable", () => { spatial.preparationRequested = true; return true; });
    record(spatial, "cancelActivation", () => { spatial.preparationRequested = false; return true; });
    return {wallpaper, preview, spatial, theme};
}
const states = {"DP-1": state("DP-1"), "DP-2": state("DP-2")};
const factory = kind => ({stateFor(name) {
    assert(states[name], "unknown outputs must never instantiate a service");
    return states[name][kind];
}});
const spatialService = Object.assign(factory("spatial"), {
    outputStates: Object.fromEntries(Object.entries(states).map(([name, entry]) => [name, entry.spatial]))
});
const resources = {available: true, enabled: true, modelsReady: true, busy: false,
    checking: false, stage: "", progress: 1, errorMessage: "", modelBytes: 1, generatedBytes: 2};
for (const method of ["initialize", "disable", "cancel", "inspect", "clear"])
    resources[method] = (...args) => calls.push({output: "global", method, args});
const windows = {records: [
    {windowId: "primary", screenName: "DP-1", toplevel: {minimized: false}},
    {windowId: "secondary", screenName: "DP-2", toplevel: {minimized: false}},
    {windowId: "unknown", screenName: "", toplevel: {minimized: false}}
], minimizeGroup(ids, value) { calls.push({output: "windows", method: "minimizeGroup", args: [ids, value]}); }};
const create = new Function("ScreenLifecycle", "WallpaperService", "WallpaperPreviewService",
    "SpatialWallpaperService", "ThemeWallpaperService", "SpatialResourceService", "WindowService",
    methods + "\nreturn {" + names.join(",") + "};");
const ipc = create(lifecycle, factory("wallpaper"), factory("preview"), spatialService,
    factory("theme"), resources, windows);

const snapshot = JSON.parse(ipc.snapshotFor("DP-2"));
assert.equal(snapshot.outputName, "DP-2");
assert.equal(snapshot.image, "/DP-2.png");
assert.deepEqual(snapshot.outputs.map(output => [output.name, output.primary]), [["DP-1", true], ["DP-2", false]]);
assert.equal(JSON.parse(ipc.snapshot()).outputName, "DP-1");

const parameters = {
    chooseVideo: ["/video.mp4"], setVideoOptions: [false, true, 2], stopVideo: [],
    snapshot: [], previewImage: ["/secondary-new.png", "[]"], previewSession: ["/secondary-new.png", "{}"],
    setPreviewThumbnails: ["{}"], setTransitionOptions: ["{}"], chooseTheme: ["stars"],
    setThemeEconomical: [false], setThemeMotion: [false, 0.7, 100], chooseImage: ["/new.png"],
    chooseColor: ["/wallpaper-colors/blue.png"], setTakeoverEnabled: [false], setFitMode: ["contain"],
    setTransition: ["wipe"], setSlideshow: [true, 40, "[]", ""], setSpatialEnabled: [false],
    initializeSpatialService: [], disableSpatialService: [], cancelSpatial: [], inspectSpatialService: [],
    clearSpatialCache: ["generated"], prepareSpatial: []
};
for (const name of legacy) {
    calls.length = 0;
    const result = JSON.parse(ipc[name + "For"](...parameters[name], "DP-2"));
    assert.equal(result.outputName, "DP-2", name);
    assert.equal(calls.some(call => call.output === "DP-1"), false, name + " changes only its selected output");
    if (name.startsWith("preview"))
        assert.deepEqual(calls.find(call => call.method === "minimizeGroup").args[0], ["secondary"]);
}

const acceptedPreview = states["DP-2"].preview.begin;
states["DP-2"].preview.begin = () => false;
calls.length = 0;
ipc.previewImageFor("/rejected.png", "[]", "DP-2");
assert.equal(calls.some(call => call.method === "minimizeGroup"), false,
    "a rejected preview leaves windows visible");
states["DP-2"].preview.begin = acceptedPreview;

calls.length = 0;
ipc.chooseImage("/primary-new.png");
assert.equal(states["DP-1"].wallpaper.wallpaperUrl, "/primary-new.png");
assert.equal(calls.every(call => call.output === "DP-1"), true, "legacy wrappers keep the primary output");

states["DP-1"].spatial.preparationRequested = true;
calls.length = 0;
ipc.cancelSpatialFor("DP-2");
assert.equal(calls.some(call => call.method === "cancel"), false, "another output's shared model download stays running");
assert.equal(states["DP-1"].spatial.preparationRequested, true);

for (const name of legacy) {
    calls.length = 0;
    const result = JSON.parse(ipc[name + "For"](...parameters[name], "unplugged"));
    assert.match(result.error, /不可用/);
    assert.equal(calls.length, 0, name + " cannot mutate state for a disconnected selection");
}
lifecycle.usableScreens = [];
lifecycle.activeScreen = null;
assert.match(JSON.parse(ipc.snapshot()).error, /没有可用/);
console.log("Wallpaper IPC: 24 legacy/For pairs, per-output mutations, preview windows and unplug safeguards passed");
