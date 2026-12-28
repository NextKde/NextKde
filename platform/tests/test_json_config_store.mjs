// Node harness for shell/desktop/modules/platform/JsonConfigStore.qml, with the
// shipping functions and a stand-in for the platform daemon. Run directly:
//
//   node platform/tests/test_json_config_store.mjs

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(new URL("../../shell/desktop/modules/platform/JsonConfigStore.qml",
    import.meta.url), "utf8");
const block = (start, end) => source.slice(source.indexOf(start), source.indexOf(end));
const functions = block("    function _relativeDir(", "    // Saved files this shell")
    + block("    property var _unread", "    property Timer _retryTimer")
        .replace(/^ {4}(?:readonly )?property var (\w+): (.*)$/gm, "    var $1 = $2")
    + block("    function read(", "    function readPath(")
    + source.slice(source.indexOf("    function readPath(")).replace(/\}\s*$/, "");
const retry = /onTriggered: (\{[\s\S]*?\n {8}\})/.exec(source)[1];

function makeStore(files) {
    const daemon = { files, down: "", refuse: "", requests: [] };
    const context = vm.createContext({ JSON, console: { warn() {} }, stateRoot: "/state",
        Qt: { callLater: (call, value) => call(value) }, retryPending: false,
        PlatformClient: { request(operation, payload, done) {
            const path = payload.dir + "/" + payload.file;
            daemon.requests.push(operation + " " + path);
            const code = daemon.down || daemon.refuse;
            if (code === "incomplete")
                return done({ ok: true, result: {} });
            if (code)
                return done({ ok: false, error: { code, message: code } });
            if (operation === "state.write") {
                daemon.files[path] = payload.data;
                return done({ ok: true, result: {} });
            }
            done({ ok: true, result: { exists: path in daemon.files, data: daemon.files[path] ?? "" } });
        } } });
    vm.runInContext(functions + "\nvar store = this; var _retryTimer = {"
        + " restart() { store.retryPending = true } }", context);
    return { daemon, store: context,
        // The timer fires once per restart.
        retry() {
            assert.equal(context.retryPending, true);
            context.retryPending = false;
            vm.runInContext(retry, context);
        } };
}
const FILE = "/state/kos/dock/config.json";
const KEY = "kos/dock/config.json";

// Settings that could not be read stay on disk and arrive once they can be.
for (const reason of ["timeout", "disconnected", "queue-overflow", "incomplete"]) {
    const { daemon, store, retry } = makeStore({ [KEY]: '{"pins":["a"]}' });
    const answers = [];
    const written = [];
    daemon.down = reason;
    store.readPath(FILE, (...answer) => answers.push(answer));
    assert.deepEqual(answers, [["", false, false]]);
    retry();
    assert.equal(answers.length, 1, "defaults are applied once");

    // The daemon is back, but the shell still shows the defaults.
    daemon.down = "";
    store.writePath(FILE, '{"pins":[]}', ok => written.push(ok));
    assert.deepEqual(written, [false]);
    assert.equal(daemon.files[KEY], '{"pins":["a"]}');
    retry();
    assert.deepEqual(answers[1], ['{"pins":["a"]}', true, true]);
    assert.equal(store.retryPending, false);
    store.writePath(FILE, '{"pins":["a","b"]}', ok => written.push(ok));
    assert.deepEqual(written, [false, true]);
    assert.equal(daemon.files[KEY], '{"pins":["a","b"]}');
}

// A caller that asks again gets an answer every time.
{
    const { daemon, store } = makeStore({});
    let answers = 0;
    daemon.down = "disconnected";
    store.readPath(FILE, () => answers++);
    store.readPath(FILE, () => answers++);
    assert.equal(answers, 2);
}

// A repeated read does not bring back old settings once another read has worked.
{
    const { daemon, store, retry } = makeStore({ [KEY]: "[1]" });
    const answers = [];
    daemon.down = "timeout";
    store.readPath(FILE, data => answers.push("first " + data));
    daemon.down = "";
    const request = store.PlatformClient.request;
    let late;
    store.PlatformClient.request = (operation, payload, done) =>
        request(operation, payload, response => { late = () => done(response) });
    retry();
    store.PlatformClient.request = request;
    store.readPath(FILE, data => answers.push("second " + data));
    late();
    assert.deepEqual(answers, ["first ", "second [1]"]);
}

// A caller that repeats the read itself is asked once and may write.
{
    const { daemon, store } = makeStore({});
    const answers = [];
    daemon.down = "timeout";
    store.readPath(FILE, (...answer) => answers.push(answer), { strictUtf8: true, retry: false });
    assert.deepEqual(answers, [["", false, false]]);
    assert.equal(store.retryPending, false);
    daemon.down = "";
    store.writePath(FILE, "{}");
    assert.deepEqual(daemon.files, { [KEY]: "{}" });
}

// The daemon answered: no file, or one it cannot read. Both can be written.
{
    const { daemon, store } = makeStore({});
    const answers = [];
    store.readPath(FILE, (...answer) => answers.push(answer));
    daemon.refuse = "state-read-failed";
    store.readPath(FILE, (...answer) => answers.push(answer));
    assert.deepEqual(answers, [["", false, true], ["", false, false]]);
    assert.equal(store.retryPending, false);
    daemon.refuse = "";
    store.writePath(FILE, "{}");
    assert.deepEqual(daemon.files, { [KEY]: "{}" });
}

// A damaged file is copied once, before the first write replaces it.
{
    const { daemon, store } = makeStore({ [KEY]: '{"pins":["a",]}' });
    store.readPath(FILE, () => {});
    assert.deepEqual(Object.keys(daemon.files), [KEY], "reading changes nothing");
    daemon.refuse = "state-write-failed";
    store.writePath(FILE, "{}");
    daemon.refuse = "";
    daemon.requests.length = 0;
    store.writePath(FILE, '{"pins":[]}');
    store.writePath(FILE, '{"pins":["b"]}');
    assert.deepEqual(daemon.requests, ["state.write " + KEY + ".damaged",
        "state.write " + KEY, "state.write " + KEY]);
    assert.deepEqual(daemon.files, { [KEY]: '{"pins":["b"]}', [KEY + ".damaged"]: '{"pins":["a",]}' });
}

// A file repaired by hand and read again needs no copy.
{
    const { daemon, store } = makeStore({ [KEY]: "{" });
    store.readPath(FILE, () => {});
    daemon.files[KEY] = "{}";
    store.readPath(FILE, () => {});
    store.writePath(FILE, "[]");
    assert.deepEqual(daemon.files, { [KEY]: "[]" });
}

console.log("json config store: passed");
