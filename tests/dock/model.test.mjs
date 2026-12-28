import assert from "node:assert/strict";
import vm from "node:vm";
import { readFileSync } from "node:fs";
import { matchEntryByHints, parseProbeOutput, probeCommand } from "../../shell/desktop/modules/dock/ProcessIdentity.mjs";
import { steamGameEntry } from "../../shell/desktop/modules/dock/SteamGames.mjs";
import { indexWindowRecords } from "../../shell/desktop/modules/dock/WindowRecordIndex.mjs";
import { toArray } from "../../shell/desktop/modules/dock/PayloadArray.mjs";
import { indexAt, parse } from "../../shell/desktop/modules/common/TimedLyrics.mjs";
import { nextWindowToActivate, pendingWindowIdFor } from "../../shell/desktop/modules/dock/WindowCycle.mjs";
import { computeLayout, separatorSlotWidth } from "../../shell/desktop/modules/dock/AdaptiveMath.mjs";
import { layout } from "../../shell/desktop/modules/dock/DockMagnification.mjs";
import {
    DOCK_CONFIG_VERSION, addSeparatorAfter, canAddSeparatorAfter, compactDockItems,
    moveDockItem, normalizeDockItems, removeSeparator,
    visibleDockItems,
} from "../../shell/desktop/modules/dock/DockItems.mjs";
import { catalog as zhCatalog } from "../../shared/qml/i18n/ZhCatalog.mjs";
import { test } from "node:test";
import * as WindowFamily from "../../shell/desktop/modules/dock/WindowFamily.mjs";

test("process identity", async () => {
    // The normaliser is shared with the rest of the shell, so the test runs the real
    // implementation rather than a copy that could drift away from it.
    const presentation = readFileSync(
        new URL("../../shell/desktop/modules/common/AppPresentationService.qml", import.meta.url), "utf8");
    const normalizerSource = presentation.slice(
        presentation.indexOf("    function normalize(value) {"),
        presentation.indexOf("    // QtObject has no default child property"));
    assert.ok(normalizerSource.includes("function normalize"),
        "AppPresentationService.normalize moved; update this slice");
    const context = vm.createContext({});
    vm.runInContext(normalizerSource, context);
    const normalize = context.normalize;
    assert.equal(normalize("yeshayun-4.0.11-linux-amd64.desktop"),
        "yeshayun4011linuxamd64");

    // ── probeCommand ──
    const probe = probeCommand(4242);
    assert.equal(probe[0], "sh");
    assert.equal(probe[1], "-c");
    assert.equal(probe.at(-2), "kos-window-identity");
    assert.equal(probe.at(-1), "4242");
    // The PID reaches a shell, so anything that is not an integer is discarded
    // instead of being interpolated.
    assert.equal(probeCommand("12; touch /tmp/pwned").at(-1), "0");
    assert.equal(probeCommand(-5).at(-1), "0");
    assert.equal(probeCommand(undefined).at(-1), "0");
    // Every source prints one line, so a failed read cannot shift the later hints
    // into the wrong slot.
    assert.equal((probe[2].match(/printf/g) || []).length, 3);

    // ── parseProbeOutput ──
    // A real AppImage launch: the runtime exports the file it was started from, the
    // executable lives in the mount directory, and argv[0] names the binary again.
    // The launcher path is kept first because external installers (including
    // ~/Downloads/install-appimage) name the desktop file after it.
    const appImageProbe = [
        "/home/amao/Applications/yeshayun-4.0.11-linux-amd64.appimage",
        "/tmp/.mount_yeshaABCDEF/yeshayun",
        "./yeshayun",
    ].join("\n");
    assert.deepEqual(parseProbeOutput(appImageProbe),
        ["yeshayun-4.0.11-linux-amd64", "yeshayun"]);

    // The same binary without the AppImage wrapper still yields its own name.
    assert.deepEqual(parseProbeOutput("\n/usr/lib/firefox/firefox\n/usr/bin/firefox"),
        ["firefox"]);

    // A missing source leaves an empty line rather than shifting the later ones.
    assert.deepEqual(parseProbeOutput("\n/usr/bin/hplip\nhplip"), ["hplip"]);

    // Runtimes and wrappers name the toolkit or the launcher, never the app, so a
    // match on one of them would identify the wrong entry.
    assert.deepEqual(parseProbeOutput("\n/usr/lib/electron/electron\nelectron"), []);
    assert.deepEqual(parseProbeOutput("\n/bin/sh\nsh"), []);
    assert.deepEqual(parseProbeOutput("\n/usr/bin/appimage/apprun\napprun"), []);
    assert.deepEqual(parseProbeOutput("\n/sbin/init\n/sbin/init"), []);
    assert.deepEqual(parseProbeOutput("\n/usr/bin/kdeinit6\nkdeinit6"), []);

    // Too short to be evidence.
    assert.deepEqual(parseProbeOutput("\n/usr/bin/qs\nqs"), []);

    // Nothing readable at all.
    assert.deepEqual(parseProbeOutput(""), []);
    assert.deepEqual(parseProbeOutput(undefined), []);

    // ── matchEntryByHints ──
    function entry(id, icon = "app-icon") {
        return { id, icon, name: id };
    }
    const hasIcon = app => !!app.icon;
    const catalogue = [
        entry("firefox.desktop"),
        entry("yeshayun-4.0.11-linux-amd64.desktop",
            "/home/amao/.local/share/icons/yeshayun-4.0.11-linux-amd64.png"),
        entry("code.desktop"),
    ];

    // The window reports `com.yesha.net`, which no entry carries, but the AppImage
    // the process was launched from is named exactly like the desktop file.
    assert.equal(
        matchEntryByHints(catalogue,
            ["yeshayun-4.0.11-linux-amd64", "yeshayun"], normalize, hasIcon)?.id,
        "yeshayun-4.0.11-linux-amd64.desktop");

    // The bare binary name is enough on its own: exactly one id contains it.
    assert.equal(
        matchEntryByHints(catalogue, ["yeshayun"], normalize, hasIcon)?.id,
        "yeshayun-4.0.11-linux-amd64.desktop");

    // Quickshell does not guarantee the `.desktop` suffix on `entry.id`; the shared
    // normaliser strips it either way.
    assert.equal(
        matchEntryByHints([entry("yeshayun-4.0.11-linux-amd64")], ["yeshayun"],
            normalize, hasIcon)?.id, "yeshayun-4.0.11-linux-amd64");

    // An id that normalises to the hint exactly beats a longer id containing it.
    assert.equal(
        matchEntryByHints([entry("firefox-esr.desktop"), entry("firefox.desktop")],
            ["firefox"], normalize, hasIcon)?.id, "firefox.desktop");

    // A hint shared by several entries proves nothing. The generic icon is a better
    // answer than another application's icon.
    assert.equal(
        matchEntryByHints([entry("yesha-one.desktop"), entry("yesha-two.desktop")],
            ["yesha"], normalize, hasIcon), null);

    // Two ids that normalise identically are the same app to this lookup; prefer
    // the one that can actually supply an icon.
    assert.equal(
        matchEntryByHints([entry("foo-bar.desktop", ""), entry("foo_bar.desktop")],
            ["foo-bar"], normalize, hasIcon)?.id, "foo_bar.desktop");

    // No evidence, no answer. This is also what keeps every app that already
    // resolves through its app id completely untouched by the fallback.
    assert.equal(matchEntryByHints(catalogue, [], normalize, hasIcon), null);
    assert.equal(matchEntryByHints([], ["firefox"], normalize, hasIcon), null);
    assert.equal(matchEntryByHints(catalogue, ["firefox"], null, hasIcon), null);
    assert.equal(matchEntryByHints(catalogue, ["redshift"], normalize, hasIcon), null);
    assert.equal(matchEntryByHints(catalogue, ["yeshayun", "redshift"],
        normalize, hasIcon)?.id, "yeshayun-4.0.11-linux-amd64.desktop");

    // ── The QML boundary ──
    // This is the shape that shipped broken: QML hands `list<T>` to JavaScript as a
    // V4Sequence, where `Array.isArray` is false even though length and indexing
    // work. An array-only guard disabled the entire fallback inside the shell while
    // every assertion above kept passing, because Node only ever passes real
    // Arrays. Same evidence, both container shapes, identical answer.
    function sequenceLike(items) {
        const sequence = { length: items.length };
        for (let i = 0; i < items.length; i++)
            sequence[i] = items[i];
        return sequence;
    }

    const arrayLikeCatalogue = sequenceLike(catalogue);
    assert.equal(Object.prototype.toString.call(arrayLikeCatalogue),
        "[object Object]", "the fixture must not accidentally be an Array");

    assert.equal(
        matchEntryByHints(arrayLikeCatalogue,
            sequenceLike(["yeshayun-4.0.11-linux-amd64"]), normalize, hasIcon)?.id,
        "yeshayun-4.0.11-linux-amd64.desktop",
        "array-like entries and hints must match exactly like real Arrays");
    assert.equal(
        matchEntryByHints(arrayLikeCatalogue, ["yeshayun"], normalize, hasIcon)?.id,
        "yeshayun-4.0.11-linux-amd64.desktop");
    assert.equal(
        matchEntryByHints(arrayLikeCatalogue, ["yesha"], normalize, hasIcon)?.id,
        matchEntryByHints(catalogue, ["yesha"], normalize, hasIcon)?.id,
        "array-like and real-Array input must reach the same verdict");
    assert.equal(
        matchEntryByHints(
            sequenceLike([entry("yesha-one.desktop"), entry("yesha-two.desktop")]),
            sequenceLike(["yesha"]), normalize, hasIcon), null,
        "the uniqueness guard must hold for array-like input too");

    console.log("process identity: ok");
});

test("steam games resolve through the number in their command", () => {
    const entries = [
        { id: "steam", command: ["/usr/bin/steam", "%U"] },
        { id: "Portal", command: ["steam", "steam://rungameid/400"] },
        { id: "Hades", command: ["flatpak", "run", "com.valvesoftware.Steam",
            "steam://rungameid/1145360"] },
        { id: "broken" },
        null,
    ];
    assert.equal(steamGameEntry(entries, "steam_app_400")?.id, "Portal");
    assert.equal(steamGameEntry(entries, "steam_app_1145360")?.id, "Hades");
    // Another game whose number only starts or ends the same way.
    for (const windowClass of ["steam_app_40", "steam_app_4000", "steam_app_360",
        "steam_app_default", "steam", "400", "", null])
        assert.equal(steamGameEntry(entries, windowClass), null, String(windowClass));
    assert.equal(steamGameEntry(undefined, "steam_app_400"), null);
});

test("unpin identity", async () => {
    const source=readFileSync(new URL("../../shell/desktop/modules/dock/DockModelService.qml", import.meta.url),'utf8');
    const unpin=source.match(/^    function unpinApp\(appId\) \{[^]*?^    \}/m)[0];
    let refreshes=0,saves=0;
    const config={dockItems:[
        {type:'app',appId:'org.kde.dolphin.desktop'},
        {type:'separator',id:'keep'},
        {type:'app',appId:'code.desktop'},
        {type:'app',appId:'Code'},
        {type:'app',appId:'org.kde.kate.desktop'},
        {type:'separator',id:'trail'}],
        setDockItems(items){this.dockItems=items;return true;},scheduleSave(){saves++;}};
    const normalize=id=>['Code','code.desktop','com.microsoft.VSCode.desktop'].includes(id)?'vscode':id;
    const context=vm.createContext({ConfigService:config,
        AppIdentityService:{sameApp:(a,b)=>normalize(a)===normalize(b)},
        DockItems:{compactDockItems},
        svc:{_refreshPresentation(){refreshes++;}}});
    vm.runInContext(unpin,context);
    context.unpinApp('com.microsoft.VSCode.desktop');
    assert.deepEqual(Array.from(config.dockItems,x=>x.appId||x.id),
        ['org.kde.dolphin.desktop','keep','org.kde.kate.desktop']);
    assert.equal(saves,1);assert.equal(refreshes,1);
    context.unpinApp('missing.desktop');
    assert.equal(saves,1);assert.equal(refreshes,1);
    console.log('Unpin: removes all aliases, preserves unrelated items, saves and refreshes once');
});

test("window record index", async () => {
    const foreignTop = {};
    const records = [
        { provider: "kwin", handleId: "__proto__", windowId: "first" },
        { provider: "kwin", handleId: "__proto__", windowId: "duplicate" },
        { provider: "foreign", toplevel: foreignTop, windowId: "foreign" },
        { provider: "foreign", toplevel: {}, windowId: "other-object" },
        { provider: "unknown", handleId: "ignored" },
    ];
    const index = indexWindowRecords(records);
    assert.equal(index.kwin.get("__proto__"), records[0]);
    assert.equal(index.foreign.get(foreignTop), records[2]);
    assert.equal(index.foreign.get({}), undefined);
    assert.equal(index.kwin.get("ignored"), undefined);
    assert.equal(indexWindowRecords([]).kwin.size, 0);

    // Differential check against the previous strict-identity scan, including
    // reordered snapshots, missing IDs and distinct objects with the same fields.
    const tops = Array.from({ length: 100 }, () => ({}));
    const many = tops.flatMap((top, i) => [
        { provider: "foreign", toplevel: top, windowId: `f${i}` },
        { provider: "kwin", handleId: String(i), windowId: `k${i}` },
    ]).reverse();
    const indexed = indexWindowRecords(many);
    for (let i = 0; i <= 100; i++) {
        assert.equal(indexed.kwin.get(String(i)), many.find(record =>
            record.provider === "kwin" && record.handleId === String(i)));
        assert.equal(indexed.foreign.get(tops[i]), many.find(record =>
            record.provider === "foreign" && record.toplevel === tops[i]));
    }
    // One record-key read per input, not one whole-list scan per incoming window.
    let keyReads = 0;
    indexWindowRecords(Array.from({ length: 1000 }, (_, i) => ({
        provider: "kwin", get handleId() { keyReads++; return String(i); },
    })));
    assert.equal(keyReads, 1000);

    console.log("window record index: passed");
});

test("Show Desktop routes the configured action to KWin or Stage", () => {
    const environment = readFileSync(new URL("../../shell/desktop/DesktopEnvironment.qml", import.meta.url), "utf8");
    const calls = [];
    const context = vm.createContext({
        StageModeService: { enabled: false },
        WindowService: { showingDesktop: false, toggleNativeDesktop: () => calls.push("native") },
        stageSidebar: { toggleDesktopShortcut: () => calls.push("stage") },
    });
    vm.runInContext(environment.match(/^    function toggleDesktop\([^]*?^    }/m)[0], context);
    context.toggleDesktop();
    context.StageModeService.enabled = true;
    context.toggleDesktop();
    context.WindowService.showingDesktop = true;
    context.toggleDesktop();
    assert.deepEqual(calls, ["native", "stage", "native"], "finish an existing native peek before collecting");
});

test("show desktop per virtual desktop", async () => {
    const source = readFileSync(new URL("../../shell/desktop/modules/stage/StageSidebarWindow.qml", import.meta.url), "utf8");
    const StageGroups = await import("../../shell/desktop/modules/stage/stage-groups.mjs");
    const start = (...list) => {
        const records = list.map(([windowId, desk, minimized], i) => ({
            windowId, pid: i + 1, desktopIds: desk ? [desk] : [], onAllDesktops: !desk,
            toplevel: { minimized }
        }));
        const svc = { currentDesktopId: "one", records, windowById: id => records.find(r => r.windowId === id) };
        const setMinimized = (ids, value) => ids.forEach(id => { svc.windowById(id).toplevel.minimized = value; });
        const timer = { stop() {}, restart() {} };
        const c = vm.createContext({ StageGroups, WindowService: svc, StageModeService: { enabled: true },
            StageConfigService: { demoteCaptureDelay: 120 }, open: true, stageActiveId: "mail",
            _deskReveals: {}, _deskToggleDebounceMs: 0, _deskUndoWatchTimer: timer,
            _deskReleaseEngageReset: timer, _cancelPendingDemote() {}, _markEngagingByIds() {},
            captureAndDemote: ids => setMinimized(ids, true),
            _activateGroupGuarded(ids, focus) {
                assert.ok(ids.includes(focus), "focus belongs to the restored group");
                setMinimized(ids, false);
            }
        });
        c.root = c;
        for (const name of ["_liveDeskIds", "_updateDeskReveal", "_desktopWindowIds", "_anyMinimized",
                            "_collectDesktopToStrip", "toggleDeskReveal"]) {
            vm.runInContext(source.match(new RegExp("^    function " + name + "\\([^]*?^    }", "m"))[0], c);
        }
        // Evaluate the actual derived properties each time, as QML would.
        for (const name of ["_deskReveal", "deskCollectedIds", "deskCollectedFocusId", "_lastDeskToggleAt"]) {
            const expr = source.match(new RegExp("readonly property \\w+ " + name + ": ([^\\n]+(?:\\n +\\? [^\\n]+)?)"))[1];
            Object.defineProperty(c, name, { get: vm.runInContext("() => (" + expr + ")", c) });
        }
        return { svc, press(desktop, shortcut = true) {
            svc.currentDesktopId = desktop;
            c.toggleDeskReveal(shortcut);
            return records.filter(r => !r.toplevel.minimized).map(r => r.windowId).join(" ");
        } };
    };

    let model = start(["mail", "one", false], ["notes", "one", true], ["web", "two", false], ["chat", "two", true]);
    assert.equal(model.press("one"), "web");
    assert.equal(model.press("two"), "");
    assert.equal(model.press("one"), "mail", "the second desktop does not forget the first");
    assert.equal(model.press("two"), "mail web", "leave manually minimized windows alone");

    model = start(["mail", "one", false], ["web", "two", true]);
    model.press("one");
    assert.equal(model.press("two", false), "", "blank clicks do not restore unrelated cards");
    assert.equal(model.press("two"), "web", "shortcut on a minimized desktop restores only its own windows");
    assert.equal(model.press("one"), "mail web");

    model = start(["mail", "one", false], ["notes", "one", true]);
    model.press("one");
    model.svc.records.splice(0, 1);
    assert.equal(model.press("one"), "notes", "closing a hidden window does not swallow the next press");

    model = start(["mail", "one", false], ["pinned", "", false], ["web", "two", false]);
    model.press("one");
    model.press("two");
    assert.equal(model.press("two"), "web");
    assert.equal(model.press("one"), "mail pinned web", "the original desktop retains the pinned window");
    model.svc.showingDesktop = true;
    assert.equal(model.press("one"), "mail pinned web", "native peek blocks Stage collection");
});

test("window placement updates", async () => {
    // Execute the production QML functions, mocking only provider and ListModel.
    const source = readFileSync(new URL("../../shell/desktop/modules/dock/WindowService.qml", import.meta.url), "utf8");
    // Also exercise the same update path after the independent indexing PR lands.
    const usesIndex = source.includes("WindowRecordIndex.indexWindowRecords");
    const WindowRecordIndex = usesIndex ? await import("../../shell/desktop/modules/dock/WindowRecordIndex.mjs") : null;
    // Payload arrays are coerced through this module; the extracted production
    // functions reference it, so the mock context has to provide it too.
    const usesPayloadArray = source.includes("PayloadArray.toArray");
    const PayloadArray = usesPayloadArray ? await import("../../shell/desktop/modules/dock/PayloadArray.mjs") : null;
    // Discover the private helpers instead of listing them by hand. A hand-written
    // list silently rots: the moment `_rebuild` starts calling a new helper (as it
    // did with `_pruneThumbnails`) the extraction skips it, the mock service has no
    // such method, and this test fails on a change that broke nothing.
    //
    // The skip list below is the mirror image: it names the helpers that read QML
    // runtime state (`_topRepeater`, `_updateTimer`, `PlatformClient`, ...) or that
    // drive the public API through side effects, and so cannot run against a bare
    // mock object. Keep it to those, and let everything else be picked up
    // automatically.
    const skip = ["_scheduleUpdate", "_collectToplevels", "_consumeKwinEvent",
        "_ensureProcessHints",
        "_enqueueKwinCommand", "_sendKwinCommand", "_subscribeKwin",
        "switchDesktop", "windowById", "windowsForApp", "thumbnailUrl",
        "requestThumbnail", "activateWindow", "minimizeWindow", "closeWindow",
        "toggleNativeDesktop"];
    const names = [...source.matchAll(/^    function (\w+)\(/gm)]
        .map(m => m[1]).filter(name => !skip.includes(name));
    assert.ok(names.includes("_rebuild"), "_rebuild must exist in WindowService.qml");
    const functions = names.map(name => {
        const match = source.match(new RegExp(`^    function ${name}\\([^]*?^    }`, "m"));
        assert.ok(match, name);
        return match[0];
    }).join("\n");
    let writes = 0;
    const rows = [];
    const windowModel = {
        get count() { return rows.length; },
        get: i => rows[i],
        append: row => { writes++; rows.push(row); },
        remove: i => { writes++; rows.splice(i, 1); },
        setProperty: (i, key, value) => { writes++; rows[i][key] = value; },
    };
    const svc = { records: [], _kwinWindows: [], _nextWindowNumber: 1,
        revision: 0, placementRevision: 0, _recordsById: {}, _lastActivatedAt: {},
        // Process probes are QML runtime objects; placement tests provide the
        // caches but never spawn a real probe while rebuilding synthetic records.
        _processHintsByPid: {}, _processProbeByPid: {}, _processFamilyByPid: {},
        _processScopesByPid: {}, _ensureProcessHints() {},
        // Thumbnail state the service keeps keyed by KWin handle. `_rebuild` sweeps
        // it, so the mock has to carry the same shape or the sweep reads undefined.
        thumbnailRevision: 0, _thumbnailUrlsByHandle: {},
        _thumbnailPendingByHandle: {}};
    const context = vm.createContext({ svc, windowModel, WindowRecordIndex,
        PayloadArray, WindowFamily,
        _collectToplevels: () => [],
        AppIdentityService: { resolve: id => ({ desktopId: id, rawAppId: id, iconSource: id }) },
    });
    vm.runInContext(functions, context);
    for (const name of names) svc[name] = context[name];
    // Process probing is asynchronous QML runtime integration. This test covers
    // record and placement updates, so keep identity hints empty and synchronous.
    svc._ensureProcessHints = () => {};
    const window = id => ({ id, appId: id, title: id, desktops: ["desktop-1"],
        geometry: { x: 0, y: 0, width: 100, height: 100 }, visible: true });
    svc._kwinWindows = [window("one"), window("two")];
    svc._rebuild();
    assert.equal(svc.revision, 1);
    assert.equal(svc.placementRevision, 1);
    assert.deepEqual(Object.keys(svc._lastActivatedAt), [], "inactive windows have no MRU stamp");
    const records = svc.records;
    const record = records[0];
    const byId = svc._recordsById;
    writes = 0;
    // All placement-only fields, including geometry loss and restoration.
    for (const patch of [
        { geometry: { x: 500, y: 20, width: 90, height: 80 } },
        { outputName: "DP-2" }, { maximized: true }, { visible: false },
        { geometry: null }, { geometry: { x: 0, y: 0, width: 100, height: 100 } },
    ]) {
        svc._kwinWindows[0] = { ...svc._kwinWindows[0], ...patch };
        const previous = svc.placementRevision;
        svc._rebuild();
        assert.equal(svc.placementRevision, previous + 1);
        assert.equal(svc.revision, 1);
        assert.equal(svc.records, records);
        assert.equal(svc.records[0], record);
        assert.equal(svc._recordsById, byId);
        assert.equal(writes, 0);
    }
    assert.equal(record.geometry.x, 0);
    assert.equal(record.screenName, "DP-2");
    assert.equal(record.toplevel.outputName, "DP-2");
    assert.equal(record.isVisible, false);
    const unchanged = svc.placementRevision;
    svc._rebuild();
    assert.equal(svc.placementRevision, unchanged);
    // Focus can move between filtered dialogs without changing any tracked
    // record. Stage must still follow their owner; Dock keeps real focus empty.
    svc._kwinActiveOwnerId = "one";
    svc._rebuild();
    assert.equal(svc.stageActiveWindowId, svc.records[0].windowId);
    assert.equal(svc.activeWindowId, "");
    svc._kwinActiveOwnerId = "two";
    svc._rebuild();
    assert.equal(svc.stageActiveWindowId, svc.records[1].windowId);
    svc._kwinActiveOwnerId = "";
    svc._rebuild();
    assert.equal(svc.stageActiveWindowId, "");
    // Each presentation field must still wake both presentation and collision.
    // `iconPath` is deliberately absent: presentation now derives the icon from the
    // shared themed source (`_presentationEqual` compares `iconSource`), and KWin's
    // absolute `iconPath` is only consulted when theme lookup finds nothing. The
    // mock resolver always answers, so a bare `iconPath` change moves `iconSource`
    // not at all and must not wake either lane.
    for (const patch of [{ title: "renamed" }, { activated: true }, { minimized: true },
        { fullscreen: true }, { urgent: true }, { desktops: ["desktop-2"] },
        { onAllDesktops: true }, { appId: "new-app" },
        { resourceClass: "org.example.NativeWindow" }, { pid: 123 }]) {
        const revision = svc.revision, placement = svc.placementRevision;
        svc._kwinWindows[0] = { ...svc._kwinWindows[0], ...patch };
        svc._rebuild();
        assert.equal(svc.revision, revision + 1);
        assert.equal(svc.placementRevision, placement + 1);
    }
    // Earlier placement differences must not hide a later presentation change.
    svc._kwinWindows[0] = { ...svc._kwinWindows[0], geometry: null };
    svc._kwinWindows[1] = { ...svc._kwinWindows[1], title: "second changed" };
    let revision = svc.revision;
    svc._rebuild();
    assert.equal(svc.revision, revision + 1);
    assert.equal(rows[1].title, "second changed");
    const firstId = svc.records[0].windowId;
    svc._kwinWindows.reverse();
    svc._rebuild();
    assert.equal(svc.records[1].windowId, firstId);
    svc._kwinWindows = [];
    svc._rebuild();
    assert.equal(rows.length, 0);
    assert.equal(svc.activeWindowId, "");
    assert.equal(svc.stageActiveWindowId, "");
    // Provider-owned foreign objects are read-only; placement updates cannot
    // assign to them. Their normalized record still receives the new placement.
    const foreign = { provider: "foreign", toplevel: Object.freeze({ visible: true }) };
    svc._updatePlacement(foreign, { geometry: null, screenName: "", isMaximized: false,
        isVisible: false, toplevel: { visible: false } });
    assert.equal(foreign.toplevel.visible, true);
    assert.equal(foreign.isVisible, false);
    for (const file of ["DockAutoHideController.qml", "../bar/BarAutoHideController.qml"]) {
        const controller = readFileSync(new URL(file, new URL("../../shell/desktop/modules/dock/", import.meta.url)), "utf8");
        assert.match(controller, /function onPlacementRevisionChanged\(\)/);
        assert.match(controller, /function onCurrentDesktopIdChanged\(\)/);
    }
    console.log("window placement updates: passed");
});

test("window transport fallback", async () => {
    const source = readFileSync(new URL("../../shell/desktop/modules/dock/WindowService.qml", import.meta.url), "utf8");
    const match = source.match(
        /^    function _handlePlatformTransport\(connected\) \{[^]*?^    \}/m);
    assert.ok(match, "WindowService must own platform transport fallback logic");

    let subscribed = 0;
    let timerStops = 0;
    const cachedWindows = [{ id: "kwin-1" }, { id: "kwin-2" }];
    const cachedRecords = [{ windowId: "window-1" }, { windowId: "window-2" }];
    const cachedDesktops = [{ id: "desktop-1" }];
    const svc = {
        _kwinSubscribePending: true,
        _pendingKwinActivation: { action: "activate" },
        _kwinActivationTimer: { stop: () => timerStops++ },
        _kwinWindows: cachedWindows,
        _kwinReceivedInitialSnapshot: true,
        _kwinReceivedDesktopSnapshot: true,
        _lastSnapshotJson: "cached",
        desktops: cachedDesktops,
        currentDesktopId: "desktop-1",
        records: cachedRecords,
        _thumbnailPendingByHandle: { "kwin-1": true },
        _thumbnailUrlsByHandle: { "kwin-1": "file:///tmp/old.png" },
        thumbnailRevision: 4,
        _subscribeKwin: () => subscribed++,
    };
    const context = vm.createContext({ svc, console: { warn() {} }, Object });
    vm.runInContext(match[0], context);
    svc._handlePlatformTransport = context._handlePlatformTransport;

    svc._handlePlatformTransport(false);
    assert.equal(timerStops, 1);
    assert.equal(svc._kwinSubscribePending, false);
    assert.equal(svc._pendingKwinActivation, null);
    assert.equal(Object.keys(svc._thumbnailPendingByHandle).length, 0);
    assert.equal(Object.keys(svc._thumbnailUrlsByHandle).length, 0);
    assert.equal(svc.thumbnailRevision, 5);
    assert.equal(svc._kwinWindows, cachedWindows,
        "disconnect must retain the last KWin window snapshot");
    assert.equal(svc.records, cachedRecords,
        "disconnect must retain Dock presentation records");
    assert.equal(svc.desktops, cachedDesktops,
        "disconnect must retain virtual desktop placement");
    assert.equal(svc.currentDesktopId, "desktop-1");
    assert.equal(svc._kwinReceivedInitialSnapshot, true);
    assert.equal(svc._kwinReceivedDesktopSnapshot, true);
    assert.equal(svc._lastSnapshotJson, "cached");

    svc._handlePlatformTransport(true);
    assert.equal(subscribed, 1, "reconnect must request a fresh subscription");

    console.log("window transport fallback: passed");
});

test("payload array", async () => {
    //
    // The interesting case is the array-like object: a QV4 sequence (Qt 6.12)
    // reports typeof "object" with a numeric length but fails Array.isArray,
    // which is what previously made WindowService drop every KWin snapshot.
    let errors = 0;
    function check(desc, actual, expected) {
        const a = JSON.stringify(actual);
        const e = JSON.stringify(expected);
        if (a === e) {
            console.log("OK:   " + desc + " -> " + a);
        } else {
            errors++;
            console.log("FAIL: " + desc + " -> " + a + " (expected " + e + ")");
        }
    }

    // Genuine arrays pass through untouched (same identity, not a copy).
    const real = [1, 2, 3];
    check("real array identity", toArray(real) === real, true);

    // QV4 sequence shape: object with numeric length and indexed entries.
    const sequence = { length: 3, 0: "a", 1: "b", 2: "c" };
    check("array-like sequence", toArray(sequence), ["a", "b", "c"]);
    check("empty sequence", toArray({ length: 0 }), []);
    check("sequence keeps null holes", toArray({ length: 1 }), [undefined]);

    // Not array-like: every other shape must stay null so "missing list" and
    // "empty list" remain distinguishable.
    check("null", toArray(null), null);
    check("undefined", toArray(undefined), null);
    check("object", toArray({ a: 1 }), null);
    check("string is not an array", toArray("abc"), null);
    check("number", toArray(5), null);
    check("boolean", toArray(true), null);
    check("function", toArray(function () {}), null);

    console.log(errors ? "\n" + errors + " FAILED" : "\nAll 11 passed");
    assert.equal(errors, 0, "all checks in this scenario must pass");
});

test("timed lyrics", async () => {
    assert.deepEqual(parse('plain lyrics\nsecond line'), []);
    assert.deepEqual(parse('[ar:Artist]\n[00:05]one\n[00:10.25][00:20.250]repeat\n[00:15.000]'), [
        {time:5,text:'one'}, {time:10.25,text:'repeat'}, {time:15,text:''}, {time:20.25,text:'repeat'}]);
    assert.deepEqual(parse('[00:02.5] a\r\n[offset:+500]'), [{time:2,text:'a'}]);
    assert.deepEqual(parse('[offset:-500]\n[00:02]a'), [{time:2.5,text:'a'}]);
    assert.deepEqual(parse('[00:99]invalid'), []);
    const lines=parse('[00:20]last\n[00:01]first\n[00:10]');
    for (const [position,expected] of [[0,-1],[1,0],[15,1],[21,2],[2,0],[10,1],[NaN,-1]])
        assert.equal(indexAt(lines,position),expected);
    assert.equal(indexAt([],100),-1);
    console.log('Timed lyrics: timestamps, repeats, offsets, interludes and seeks passed');
});

test("window cycle: multi-window dock activation", async () => {
    const win1 = { windowId: "win-1", toplevel: { activated: false } };
    const win2 = { windowId: "win-2", toplevel: { activated: false } };
    const win3 = { windowId: "win-3", toplevel: { activated: false } };
    const windows = [win1, win2, win3];

    const timestamps = { "win-1": 1000, "win-2": 2000, "win-3": 500 };
    const lastActivatedAt = id => timestamps[id] || 0;

    // 1. App not in foreground: activates MRU window (win-2 has highest timestamp)
    assert.equal(nextWindowToActivate(windows, null, lastActivatedAt), win2);

    // 2. Cycle through all 3 windows in sequence when already active
    // When win-1 is active -> next is win-2
    win1.toplevel.activated = true;
    win2.toplevel.activated = false;
    win3.toplevel.activated = false;
    assert.equal(nextWindowToActivate(windows, "win-1", lastActivatedAt), win2);

    // When win-2 is active -> next is win-3 (MUST NOT bounce back to win-1!)
    win1.toplevel.activated = false;
    win2.toplevel.activated = true;
    win3.toplevel.activated = false;
    assert.equal(nextWindowToActivate(windows, "win-2", lastActivatedAt), win3);

    // When win-3 is active -> wraps around to win-1
    win1.toplevel.activated = false;
    win2.toplevel.activated = false;
    win3.toplevel.activated = true;
    assert.equal(nextWindowToActivate(windows, "win-3", lastActivatedAt), win1);

    // 3. Rapid click lag guard: pending target advances even before compositor reports focus change
    // Suppose win-1 is still reported active by compositor, but we just clicked to win-2
    win1.toplevel.activated = true;
    win2.toplevel.activated = false;
    win3.toplevel.activated = false;
    assert.equal(nextWindowToActivate(windows, "win-1", lastActivatedAt, "win-2", 50, "win-1"), win3);

    // And next rapid click from win-2 to win-3 advances to win-1
    assert.equal(nextWindowToActivate(windows, "win-1", lastActivatedAt, "win-3", 100, "win-1"), win1);

    // When pending age exceeds TTL (>800ms), it expires and relies on compositor active state
    assert.equal(nextWindowToActivate(windows, "win-1", lastActivatedAt, "win-2", 900, "win-1"), win2);

    // 4. Single window returns that window
    assert.equal(nextWindowToActivate([win1], null, lastActivatedAt), win1);

    // 5. Empty window list returns null
    assert.equal(nextWindowToActivate([], null, lastActivatedAt), null);
    assert.equal(nextWindowToActivate(null, null, lastActivatedAt), null);
});


test("window cycle: pending requests stop at focus acknowledgements or user changes", () => {
    const wins = ["A1", "A2", "A3"].map(windowId => ({ windowId, toplevel: { activated: false } }));
    const last = id => ({ A1: 100, A2: 300, A3: 50 }[id]);

    // Request A2 from A1; another click before acknowledgement advances to A3.
    assert.equal(pendingWindowIdFor("A2", "A1", "A1", 50), "A2");
    assert.equal(nextWindowToActivate(wins, "A1", last, "A2", 50, "A1"), wins[2]);
    // Focus acknowledged A2: no speculative state should remain.
    assert.equal(pendingWindowIdFor("A2", "A1", "A2", 100), "");
    // Leaving the app, then returning, must restore MRU A2 rather than cycle A3.
    assert.equal(pendingWindowIdFor("A2", "A1", "B1", 200), "");
    assert.equal(nextWindowToActivate(wins, "B1", last, "A2", 200, "A1"), wins[1]);
    // A manual switch within the same app must also replace the old request.
    assert.equal(nextWindowToActivate(wins, "A1", last, "A3", 300, "A2"), wins[1]);
    // Background-to-foreground rapid clicks still advance until focus changes.
    assert.equal(nextWindowToActivate(wins, "B1", last, "A2", 50, "B1"), wins[2]);
    assert.equal(nextWindowToActivate(wins, "B2", last, "A2", 50, "B1"), wins[1]);
    assert.equal(pendingWindowIdFor("A2", "A1", "A1", 800), "");
    assert.equal(pendingWindowIdFor("A2", "A1", "A1", -1), "");
    // Closing the requested window falls back to the real active window.
    assert.equal(nextWindowToActivate([wins[0], wins[2]], "A1", last, "A2", 50, "A1"), wins[2]);
});

test("window cycle: facade clears acknowledged requests before focus returns", () => {
    const source = readFileSync(new URL("../../shell/desktop/modules/dock/DockModelService.qml", import.meta.url), "utf8");
    const functions = source.slice(source.indexOf("    function _clearPendingCycle()"),
        source.indexOf("    property Connections _windowConnections"));
    assert.ok(functions.includes("function _syncPendingCycle()"));
    const svc = {
        _pendingCycleAppId: "app-a", _pendingCycleWindowId: "A2",
        _pendingCycleSourceWindowId: "A1", _pendingCycleAt: 1000
    };
    const service = { activeWindowId: "A1", windowById: id => ({ windowId: id }) };
    const context = vm.createContext({ svc, WindowService: service,
        WindowCycle: { pendingWindowIdFor }, Date: { now: () => 1100 } });
    vm.runInContext(functions, context);
    svc._clearPendingCycle = context._clearPendingCycle;
    context._syncPendingCycle();
    assert.equal(svc._pendingCycleWindowId, "A2", "keep request until focus changes");
    service.activeWindowId = "A2";
    context._syncPendingCycle();
    assert.equal(svc._pendingCycleWindowId, "", "acknowledgement clears speculative state");
    service.activeWindowId = "A1";
    context._syncPendingCycle();
    assert.equal(svc._pendingCycleWindowId, "", "returning to original focus must not revive request");
    Object.assign(svc, { _pendingCycleAppId: "app-a", _pendingCycleWindowId: "A2",
        _pendingCycleSourceWindowId: "A1", _pendingCycleAt: 1000 });
    service.windowById = () => null;
    context._syncPendingCycle();
    assert.equal(svc._pendingCycleWindowId, "", "closing the target clears pending state");
});

test("dock separators", () => {
    assert.equal(DOCK_CONFIG_VERSION, 13);

    const config = readFileSync(new URL("../../shell/desktop/modules/dock/DockConfigService.qml", import.meta.url), "utf8");
    const model = readFileSync(new URL("../../shell/desktop/modules/dock/DockModelService.qml", import.meta.url), "utf8");
    const container = readFileSync(new URL("../../shell/desktop/modules/dock/DockContainer.qml", import.meta.url), "utf8");
    const icon = readFileSync(new URL("../../shell/desktop/modules/dock/DockIcon.qml", import.meta.url), "utf8");
    assert.match(config, /DockItems\.normalizeDockItems/);
    assert.match(config, /version:\s*DockItems\.DOCK_CONFIG_VERSION/);
    assert.match(model, /visibleDockItems/);
    assert.match(model, /function addSeparatorAfter/);
    assert.match(model, /function removeSeparator/);
    assert.match(container, /function clampDragX/);
    assert.doesNotMatch(container, /yAxis\.enabled:\s*pinnedItemLoader\.isSeparator/);
    assert.match(container, /I18n\.tr\("Remove separator"\)/);
    assert.match(icon, /I18n\.tr\("Add separator to the right"\)/);
    assert.equal(zhCatalog["Add separator to the right"], "在右侧添加分隔线");
    assert.equal(zhCatalog["Remove separator"], "移除分隔线");

    // Persistence. Unknown types drop, folders flatten, apps are never lost,
    // and separators survive a save/load round trip — including ones that
    // would be hidden on screen.
    let minted = 0;
    const stored = normalizeDockItems([
        { type: "separator", id: "lead" },
        { type: "app", appId: "org.kde.dolphin.desktop" },
        { type: "separator", id: "mid" },
        { type: "separator", id: "mid" },
        { type: "folder", id: "legacy", appIds: ["org.kde.kate.desktop", "org.kde.dolphin.desktop"] },
        { type: "widget", id: "drop-me" },
        { type: "app", appId: "org.kde.konsole.desktop" },
        { type: "separator" },
    ], () => "mint-" + (++minted));
    assert.deepEqual(stored, [
        { type: "separator", id: "lead" },
        { type: "app", appId: "org.kde.dolphin.desktop" },
        { type: "separator", id: "mid" },
        { type: "separator", id: "mint-1" },
        { type: "app", appId: "org.kde.kate.desktop" },
        { type: "app", appId: "org.kde.konsole.desktop" },
        { type: "separator", id: "mint-2" },
    ]);
    const saved = JSON.parse(JSON.stringify({
        version: DOCK_CONFIG_VERSION,
        dockItems: stored,
        pinnedAppIds: stored.filter(item => item.type === "app").map(item => item.appId),
    }));
    const loaded = normalizeDockItems(saved.dockItems, () => {
        throw new Error("stable separators must not be reissued");
    });
    assert.deepEqual(loaded, stored);
    assert.deepEqual(saved.pinnedAppIds, [
        "org.kde.dolphin.desktop", "org.kde.kate.desktop", "org.kde.konsole.desktop",
    ]);
    // An older app-only list is unchanged and does not grow a separator.
    const legacy = [{ type: "app", appId: "org.kde.kate.desktop" }];
    assert.deepEqual(normalizeDockItems(legacy, () => {
        throw new Error("apps do not need a separator id");
    }), legacy);

    // Display filter: leading, trailing, consecutive, and orphaned after a
    // neighbour disappears. The stored array is not rewritten.
    const raw = [
        { type: "separator", id: "lead" },
        { type: "separator", id: "lead-2" },
        { type: "app", appId: "a" },
        { type: "separator", id: "s1" },
        { type: "separator", id: "s2" },
        { type: "app", appId: "b" },
        { type: "separator", id: "trail" },
    ];
    const snapshot = JSON.parse(JSON.stringify(raw));
    assert.deepEqual(visibleDockItems(raw).map(item => item.id || item.appId),
        ["a", "s1", "b"]);
    assert.deepEqual(raw, snapshot);

    const withoutB = raw.filter(item => item.appId !== "b");
    assert.deepEqual(visibleDockItems(withoutB).map(item => item.id || item.appId), ["a"]);
    assert.equal(withoutB.filter(item => item.type === "separator").length, 5);
    assert.deepEqual(visibleDockItems(raw.filter(item => item.type === "separator")), []);
    // Separate mode hides a running pinned app; the separators beside it go too.
    assert.deepEqual(
        visibleDockItems(raw, item => item.appId !== "b").map(item => item.id || item.appId),
        ["a"]);

    // Add, move, remove. Inputs stay put; apps stay when a separator moves.
    const apps = [
        { type: "app", appId: "a" },
        { type: "app", appId: "b" },
    ];
    const added = addSeparatorAfter(apps, "a", "s");
    assert.deepEqual(added.map(item => item.id || item.appId), ["a", "s", "b"]);
    assert.equal(apps.length, 2);
    assert.equal(addSeparatorAfter(apps, "missing", "s"), null);
    assert.equal(canAddSeparatorAfter(apps, "a"), true);
    assert.equal(canAddSeparatorAfter(apps, "b"), false);
    assert.equal(addSeparatorAfter(apps, "b", "end"), null);
    assert.equal(canAddSeparatorAfter(added, "a"), false);
    assert.equal(addSeparatorAfter(added, "a", "dup"), null);
    assert.equal(canAddSeparatorAfter(apps, "a", (left, right) => left === right,
        item => item.appId !== "b"), false);
    const sameApp = (left, right) =>
        (left === "code.desktop" && right === "Code") || left === right;
    assert.deepEqual(
        addSeparatorAfter([
            { type: "app", appId: "code.desktop" },
            { type: "app", appId: "org.kde.dolphin.desktop" },
        ], "Code", "s", sameApp).map(item => item.id || item.appId),
        ["code.desktop", "s", "org.kde.dolphin.desktop"]);

    const moved = moveDockItem(added, "separator", "s", 0);
    assert.deepEqual(moved.map(item => item.id || item.appId), ["s", "a", "b"]);
    assert.deepEqual(compactDockItems(moved).map(item => item.id || item.appId), ["a", "b"]);
    const movedApp = moveDockItem(added, "app", "b", 0);
    assert.deepEqual(movedApp.map(item => item.id || item.appId), ["b", "a", "s"]);
    assert.deepEqual(compactDockItems(movedApp).map(item => item.id || item.appId), ["b", "a"]);
    const toEnd = moveDockItem(added, "separator", "s", 2);
    assert.deepEqual(compactDockItems(toEnd).map(item => item.id || item.appId), ["a", "b"]);
    assert.deepEqual(compactDockItems([
        { type: "app", appId: "a" },
        { type: "separator", id: "s1" },
        { type: "separator", id: "s2" },
        { type: "app", appId: "b" },
        { type: "separator", id: "trail" },
    ]).map(item => item.id || item.appId), ["a", "s1", "b"]);
    assert.deepEqual(removeSeparator(added, "s"), apps);
    assert.equal(removeSeparator(added, "missing"), null);
    assert.equal(moveDockItem(added, "separator", "missing", 0), null);
    assert.equal(moveDockItem(added, "separator", "s", 1), null);

    // Separators are dragged strictly along the dock and can only be removed
    // from their own menu.
    assert.equal(separatorSlotWidth(4), 12);
    assert.equal(separatorSlotWidth(10), 20);
    assert.equal(separatorSlotWidth(0), 0);

    // Layout width. Each separator adds its floored slot plus the Row's normal
    // gap on top of the existing spacing.
    const proportions = { spacing: 0.1, divmargin: 0.2 };
    const plain = computeLayout(60, 3, 0, false, 1920, proportions);
    const withSeps = computeLayout(60, 3, 0, false, 1920, proportions, 0.98, 4, false, 2);
    assert.equal(withSeps.separatorCount, 2);
    assert.equal(withSeps.iconSize, plain.iconSize);
    const perSeparator = separatorSlotWidth(plain.itemSpacing) + plain.itemSpacing;
    assert.ok(Math.abs(withSeps.dockWidth - plain.dockWidth - perSeparator * 2) < 1e-6,
        `width delta ${withSeps.dockWidth - plain.dockWidth} != ${perSeparator * 2}`);
    assert.equal(separatorSlotWidth(plain.itemSpacing),
        Math.max(12, plain.itemSpacing * 2));
    assert.equal(separatorSlotWidth(0), 0);
    const crowded = computeLayout(60, 30, 30, true, 800, proportions, 0.98, 4, false, 8);
    const crowdedPlain = computeLayout(60, 30, 30, true, 800, proportions);
    assert.ok(crowded.dockWidth <= 800 * 0.98 + 1);
    assert.ok(crowded.iconSize <= crowdedPlain.iconSize);
    assert.ok(crowded.iconSize > 0);

    // Fisheye: the separator translates and keeps its resting width.
    const states = [
        { item: "a", cx: 0, half: 22, artHalf: 18, growable: true },
        { item: "sep", cx: 60, half: 4, growable: false, separatorSlot: true },
        { item: "b", cx: 120, half: 22, artHalf: 18, growable: true },
    ];
    const frame = layout(states, 0, 1, 2.5, 180, 4);
    const sep = frame.byItem.get("sep");
    assert.equal(sep.scale, 1);
    assert.equal(sep.half, 4);
    assert.notEqual(sep.dx, 0);
    assert.ok(frame.byItem.get("a").scale > 1);
});

test("shell menus do not reserve an empty icon column", () => {
    // Only a few menu actions carry an icon by design. Reserving the column
    // for every row left a blank gutter in front of each label, which reads
    // as a failed icon rather than as a deliberate omission.
    for (const path of [
        "../../shell/desktop/modules/dock/DockIcon.qml",
        "../../shell/desktop/modules/dock/DockContainer.qml",
        "../../shell/desktop/modules/deskcenter/DeskCenterWindow.qml",
    ]) {
        const source = readFileSync(new URL(path, import.meta.url), "utf8");
        assert.ok(!/reserveIconSpace\s*:\s*true/.test(source),
            `${path} must not reserve an icon column in context menus`);
    }
});

test("dock middle-click opens a new window for every application tile", () => {
    const iconSource = readFileSync(
        new URL("../../shell/desktop/modules/dock/DockIcon.qml", import.meta.url), "utf8");
    const containerSource = readFileSync(
        new URL("../../shell/desktop/modules/dock/DockContainer.qml", import.meta.url), "utf8");
    const serviceSource = readFileSync(
        new URL("../../shell/desktop/modules/dock/DockModelService.qml", import.meta.url), "utf8");

    // ── DockIcon owns the pointer gesture ──
    assert.match(iconSource, /signal newWindowRequested\(\)/,
        "DockIcon must declare the host-facing new-window signal");

    const accepted = iconSource.match(
        /acceptedButtons:([\s\S]*?)\n\s*\/\/ Never resist pointer stealing/);
    assert.ok(accepted,
        "the DockIcon MouseArea acceptedButtons expression moved; update this test");
    assert.match(accepted[1], /Qt\.MiddleButton/,
        "the DockIcon MouseArea must accept the middle button");
    assert.match(accepted[1],
        /\(icon\.newWindowEnabled && icon\.appId\.length > 0\s*\?\s*Qt\.MiddleButton\s*:\s*Qt\.NoButton\)/,
        "middle must require both the host-enabled gesture and a non-empty appId");

    const clicked = iconSource.match(
        /onClicked: function\(mouse\) \{([\s\S]*?)\n        \}\n/);
    assert.ok(clicked, "the DockIcon onClicked handler moved; update this test");
    const middle = clicked[1].match(
        /if \(mouse\.button === Qt\.MiddleButton\) \{([\s\S]*?)\n            \}/);
    assert.ok(middle, "middle-click must keep its own onClicked branch");
    assert.match(middle[1], /icon\.newWindowRequested\(\)/,
        "middle-click must emit the new-window request");
    assert.match(middle[1],
        /if \(icon\.newWindowEnabled && icon\.appId\.length > 0\)/,
        "the emitter must require both the host-enabled gesture and a non-empty appId");
    assert.match(middle[1], /return/,
        "middle-click must not fall through to activate()");
    assert.match(clicked[1], /icon\.activate\(\)/,
        "left-click activation must remain in the same handler");

    const hold = iconSource.match(
        /onPressAndHold: function\(mouse\) \{([\s\S]*?)\n        \}/);
    assert.ok(hold, "the DockIcon press-and-hold handler must receive the mouse event");
    assert.match(hold[1], /mouse\.button === Qt\.MiddleButton/,
        "a middle press-and-hold must not enter reorder/edit mode");
    const holdMiddle = hold[1].match(
        /if \(mouse\.button === Qt\.MiddleButton\) \{([\s\S]*?)\n            \}/);
    assert.ok(holdMiddle, "the middle-button hold guard moved; update this test");
    assert.match(holdMiddle[1], /mouse\.accepted\s*=\s*false/,
        "rejecting the composed press-and-hold event keeps a held middle press a click");

    // ── DockContainer routes every application tile to the launch action ──
    // Every application delegate must derive the gesture from a resolved
    // desktop entry, not from appId alone, and share the edit-session guard.
    const hosts = [
        {
            name: "pinned app",
            anchor: "id: pinnedIconRow",
            gate: /newWindowEnabled: appId\.length > 0\s*&& \(pinnedItemLoader\.itemData\.hasDesktopEntry \?\? false\)/,
        },
        {
            name: "extra window",
            anchor: "model: pinnedItemLoader.itemData.extraWindows ?? []",
            gate: /newWindowEnabled: appId\.length > 0\s*&& \(modelData\.identity\.hasDesktopEntry \?\? false\)/,
        },
        {
            name: "unpinned window task",
            anchor: "id: windowsRepeater",
            gate: /newWindowEnabled: appId\.length > 0\s*&& \(model\.hasDesktopEntry \?\? false\)/,
        },
    ];
    for (const host of hosts) {
        host.at = containerSource.indexOf(host.anchor);
        assert.ok(host.at >= 0, `the ${host.name} delegate moved; update this test`);
    }
    const occurrences = [...containerSource.matchAll(
        /onNewWindowRequested: container\.launchNewWindowFor\(appId\)/g)];
    assert.equal(occurrences.length, hosts.length,
        "pinned apps, extra windows and unpinned window tasks all need the gesture; update this test");
    for (const occurrence of occurrences) {
        const host = hosts
            .filter(candidate => candidate.at < occurrence.index)
            .sort((a, b) => b.at - a.at)[0];
        assert.ok(host, "every new-window handler must sit inside an application delegate");
        assert.ok(!host.seen, `the ${host.name} delegate must not carry two handlers`);
        host.seen = true;
        assert.match(containerSource.slice(host.at, occurrence.index), host.gate,
            `the ${host.name} delegate must enable the gesture only for a resolved desktop entry`);
    }
    for (const host of hosts)
        assert.ok(host.seen, `the ${host.name} delegate must keep its new-window handler`);

    const helper = containerSource.match(
        /function launchNewWindowFor\(appId\) \{([\s\S]*?)\n    \}/);
    assert.ok(helper, "the shared new-window handler moved; update this test");
    assert.match(helper[1], /if \(container\.isEditing\) \{/,
        "the shared handler must end an edit session before launching");
    assert.match(helper[1], /container\.editMode = false/,
        "a tap during sorting must only end the session");
    assert.match(helper[1], /DockModelService\.launchNewWindow\(appId\)/,
        "the shared handler must call the service launch action");

    // ── The gesture reaches the daemon as a new-window request ──
    // Opening another window for an application that already has one is not a
    // plain launch: D-Bus activation would only raise the existing window.
    const actionSource = readFileSync(
        new URL("../../shell/desktop/modules/common/AppActionService.qml", import.meta.url), "utf8");
    const serviceLaunch = serviceSource.match(
        /function launchNewWindow\(appId\) \{([\s\S]*?)\n    \}/);
    assert.ok(serviceLaunch,
        "the DockModelService launchNewWindow function moved; update this test");
    assert.match(serviceLaunch[1], /AppActionService\.launchNewWindow\(identity\)/,
        "the Dock must ask for a new window, not an ordinary launch");

    assert.match(actionSource,
        /function launch\(application, onFinished\) \{\s*return _launch\(application, onFinished, false\)/,
        "an ordinary launch must not request a new window");
    assert.match(actionSource,
        /function launchNewWindow\(application, onFinished\) \{\s*return _launch\(application, onFinished, true\)/,
        "launchNewWindow must pass the new-window flag");
    const daemonRequest = actionSource.match(
        /function _requestDaemonLaunch\(appId, onFinished, newWindow\) \{([\s\S]*?)\n    \}/);
    assert.ok(daemonRequest,
        "the daemon launch request builder moved; update this test");
    assert.match(daemonRequest[1], /payload\.newWindow = true/,
        "the new-window flag must reach the daemon request");

    const entryFlags = [...serviceSource.matchAll(
        /hasDesktopEntry: (?:identity|record\.identity)\.hasDesktopEntry/g)];
    assert.equal(entryFlags.length, 3,
        "pinned, grouped and separate items must expose hasDesktopEntry");
    assert.match(serviceSource, /item\.hasDesktopEntry === prev\.hasDesktopEntry/,
        "pinned items must refresh when desktop-entry resolution changes");

    // Fixed shell controls have no app identity and must stay inert.
    for (const id of ["appLauncherIcon", "trashIcon"]) {
        const start = containerSource.indexOf(`id: ${id}`);
        assert.ok(start >= 0, `${id} moved; update this test`);
        const end = containerSource.indexOf("\n        }", start);
        assert.ok(end > start, `${id}'s block is no longer readable`);
        const block = containerSource.slice(start, end);
        assert.doesNotMatch(block, /onNewWindowRequested/,
            `${id} must not bind a new-window gesture without an app id`);
    }
});
