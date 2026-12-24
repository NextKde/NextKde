import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

// Importing a custom application icon, with the shipping service functions.
const source = readFileSync(new URL("../../shell/desktop/modules/applauncher/AppLauncherConfigService.qml", import.meta.url), "utf8");
const functions = source.slice(source.indexOf("    // Per-app presentation is persisted here"),
    source.indexOf("    function hideApplication("))
    .replace(/^ {4}property var (\w+): (.*)$/gm, "    var $1 = $2");

function launcher(appOverrides = {}) {
    const context = vm.createContext({ appOverrides, configDir: "/config", requests: [],
        saves: 0, console: { log() {}, warn() {} }, _publishPresentationOverrides() {} });
    context.scheduleSave = () => context.saves++;
    context.service = { customIconImportFinished() {} };
    context.PlatformClient = { request(operation, payload, done) {
        context.requests.push([operation, payload.source, payload.destination]);
        done({ ok: true });
    } };
    vm.runInContext(functions, context);
    return context;
}
const save = (context, id, icon) => context.updateAppOverride(id, "App", icon, "App", "app");

test("a second picture for the same app is a change", () => {
    const context = launcher();
    const first = context.importCustomIcon("org.app", "file:///home/me/a%20b.png");
    assert.deepEqual(context.requests, [["file.copy", "/home/me/a b.png", first]]);
    assert.match(first, /^\/config\/icons\/org\.app[^/]*\.png$/);
    assert.equal(save(context, "org.app", first), true);

    const second = context.importCustomIcon("org.app", "file:///home/me/c.png");
    assert.notEqual(second, first);
    assert.equal(save(context, "org.app", second), true);
    assert.equal(context.appOverrides["org.app"].icon, second);
    assert.equal(context.saves, 2);

    // The first picture is still cached, so its name stays taken.
    assert.ok(![first, second].includes(context.importCustomIcon("org.app", "file:///home/me/d.png")));
});

test("pictures from the clipboard get their own file too", () => {
    const context = launcher();
    const paths = [context.importClipboardPngIcon("org.app"), context.importClipboardPngIcon("org.app"),
        context.importCustomIcon("org.app", "file:///home/me/a.png")];
    assert.equal(new Set(paths).size, 3);
    assert.deepEqual(context.requests[0], ["clipboard.save-image", undefined, paths[0]]);
});

test("after a restart an import leaves the saved icons alone", () => {
    const saved = launcher().importCustomIcon("org.app", "file:///home/me/a.png");
    const context = launcher({ "org.app": { icon: saved } });
    assert.notEqual(context.importCustomIcon("org.app", "file:///home/me/b.png"), saved);
    // "org app" and "org_app" make the same file name.
    const other = launcher().importClipboardPngIcon("org app");
    assert.notEqual(launcher({ "org app": { icon: other } }).importClipboardPngIcon("org_app"), other);
});

test("names that are not in use are taken again after a restart", () => {
    assert.equal(launcher().importClipboardPngIcon("org.app"), launcher().importClipboardPngIcon("org.app"));
});
