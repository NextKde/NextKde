import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:net";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// Run the real ControlCenterService and its pages against a stub platform
// socket: node service.mjs <case> [quickshell]. A case is service-<case>.qml,
// which holds the checks and reports PASS or FAIL, and service-<case>.mjs,
// which answers the platform requests: reply(operation, payload) returns the
// response body, or a promise of it.
const [name, quickshell = "quickshell"] = process.argv.slice(2);
const repository = fileURLToPath(new URL("../..", import.meta.url));
const directory = mkdtempSync(join(tmpdir(), "kos-control-center-"));
const socket = join(directory, "platform.sock");
const { reply } = await import(new URL(`service-${name}.mjs`, import.meta.url));

const server = createServer((connection) => {
    let pending = "";
    connection.on("error", () => {});
    connection.on("data", async (chunk) => {
        pending += chunk;
        const lines = pending.split("\n");
        pending = lines.pop();
        for (const line of lines) {
            const { requestId, operation, payload } = JSON.parse(line);
            Promise.resolve(reply(operation, payload ?? {}) ?? { ok: true, result: {} })
                .then((body) => connection.write(
                    JSON.stringify({ version: 1, requestId, ...body }) + "\n"));
        }
    });
});

try {
    copyFileSync(new URL(`service-${name}.qml`, import.meta.url), join(directory, "shell.qml"));
    for (const entry of ["desktop", "shared", "Kos"])
        symlinkSync(join(repository, "shell", entry), join(directory, entry), "dir");
    mkdirSync(join(directory, "config"));
    await new Promise((resolve) => server.listen(socket, resolve));
    const child = spawn(quickshell, ["-p", directory], {
        env: {
            ...process.env,
            QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
            XDG_CONFIG_HOME: join(directory, "config"),
            XDG_STATE_HOME: join(directory, "state"),
            KOS_PLATFORM_SOCKET: socket,
            KOS_DATA_SOCKET: join(directory, "absent-data.sock"),
        },
    });
    let output = "";
    child.stdout.on("data", (chunk) => { output += chunk; });
    child.stderr.on("data", (chunk) => { output += chunk; });
    const timeout = setTimeout(() => child.kill("SIGKILL"), 30000);
    try {
        const status = await new Promise((resolve, reject) => {
            child.on("error", reject);
            child.on("exit", resolve);
        });
        assert.equal(status, 0, output);
        assert.doesNotMatch(output, /FAIL |ReferenceError|TypeError|Binding loop/, output);
        assert.match(output, /CONTROL_CENTER_SERVICE_PASS/, output);
        console.log(output.match(/CONTROL_CENTER_SERVICE_PASS.*/)[0]);
    } finally {
        clearTimeout(timeout);
        child.kill();
    }
} finally {
    server.close();
    rmSync(directory, { recursive: true, force: true });
}
