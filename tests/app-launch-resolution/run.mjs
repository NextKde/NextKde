import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:net";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// Run the real presentation, identity and action services against a stub
// platform socket. The launch requests can then be inspected without starting
// any application and without touching user settings.
const repository = fileURLToPath(new URL("../..", import.meta.url));
const directory = mkdtempSync(join(tmpdir(), "kos-app-launch-"));
const socket = join(directory, "platform.sock");
const launches = [];

const server = createServer((connection) => {
    let pending = "";
    connection.on("data", (chunk) => {
        pending += chunk;
        let newline;
        while ((newline = pending.indexOf("\n")) >= 0) {
            const request = JSON.parse(pending.slice(0, newline));
            pending = pending.slice(newline + 1);
            if (request.operation === "application.launch") {
                launches.push({
                    desktopId: request.payload?.desktopId ?? "",
                    newWindow: request.payload?.newWindow === true,
                    action: request.payload?.action,
                });
            }
            connection.write(JSON.stringify({
                version: 1, requestId: request.requestId, ok: true, result: {},
            }) + "\n");
        }
    });
});

async function run() {
    const child = spawn(process.argv[2] || "quickshell", ["-p", directory], {
        env: {
            ...process.env,
            QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
            XDG_CONFIG_HOME: join(directory, "config"),
            XDG_DATA_HOME: join(directory, "data"),
            XDG_STATE_HOME: join(directory, "state"),
            KOS_PLATFORM_SOCKET: socket,
            KOS_DATA_SOCKET: join(directory, "absent-data.sock"),
        },
    });
    let output = "";
    child.stdout.on("data", (chunk) => { output += chunk; });
    child.stderr.on("data", (chunk) => { output += chunk; });
    const timeout = setTimeout(() => child.kill("SIGKILL"), 25000);
    try {
        const status = await new Promise((resolve, reject) => {
            child.on("error", reject);
            child.on("exit", resolve);
        });
        assert.equal(status, 0, output);
        assert.doesNotMatch(output, /FAIL |ReferenceError|TypeError|Binding loop/);
        assert.ok(output.includes("APP_LAUNCH_RESOLUTION_PASS"), output);
        const match = output.match(/APP_LAUNCH_TARGET (\S+)/);
        assert.ok(match, output);
        const second = output.match(/APP_LAUNCH_SECOND (\S+)/);
        return { target: match[1], second: second ? second[1] : "" };
    } finally {
        clearTimeout(timeout);
        child.kill();
    }
}

try {
    copyFileSync(new URL("shell.qml", import.meta.url), join(directory, "shell.qml"));
    symlinkSync(join(repository, "shell/desktop"), join(directory, "desktop"), "dir");
    symlinkSync(join(repository, "shell/shared"), join(directory, "shared"), "dir");
    symlinkSync(join(repository, "shell/Kos"), join(directory, "Kos"), "dir");
    mkdirSync(join(directory, "config"));
    mkdirSync(join(directory, "data/applications"), { recursive: true });
    writeFileSync(join(directory, "data/applications/kos-actions-fixture.desktop"), `[Desktop Entry]
Type=Application
Name=zzz Fixture
Exec=/bin/true
Actions=new-window;new-private-window;

[Desktop Action new-window]
Name=New Window
Exec=/bin/true

[Desktop Action new-private-window]
Name=New Private Window
Exec=/bin/true
`);
    // Steam and two games as its client writes them to the application menu.
    for (const [file, name, command, icon] of [
        ["steam", "zzz Steam", "/bin/true %U", "/steam.svg"],
        ["Hades", "zzz Hades", "/bin/true steam://rungameid/1145360", "/hades.svg"],
        ["Portal 2", "zzz Portal 2", "/bin/true steam://rungameid/620", "/portal.svg"],
    ])
        writeFileSync(join(directory, `data/applications/${file}.desktop`),
            `[Desktop Entry]\nType=Application\nName=${name}\nExec=${command}\nIcon=${icon}\n`);
    await new Promise((resolve) => server.listen(socket, resolve));
    const { target, second } = await run();
    const requestsFor = (desktopId) =>
        launches.filter((launch) => launch.desktopId === desktopId);
    assert.ok(requestsFor(target).length > 0,
        `the daemon must receive application.launch for ${target}`
        + ` (got ${JSON.stringify(launches)})`);
    assert.ok(requestsFor(target).every((launch) => !launch.newWindow),
        "a plain launch must not ask the daemon for a new window");
    assert.ok(requestsFor("kos-missing-entry.desktop").length > 0,
        "an uninstalled desktop id must still reach the daemon");
    assert.deepEqual(requestsFor("kos-actions-fixture").map((launch) => launch.action),
        ["new-private-window"], "a menu action must reach the daemon by its id");
    if (second) {
        const dockRequests = requestsFor(second);
        assert.ok(dockRequests.length > 0,
            `the Dock new-window action must reach the daemon for ${second}`
            + ` (got ${JSON.stringify(launches)})`);
        assert.ok(dockRequests.some((launch) => launch.newWindow),
            `the Dock middle-click must ask for a window of its own for ${second}`
            + ` (got ${JSON.stringify(launches)})`);
    }
    console.log("App launch resolution: descriptors and identity results carry"
        + " no entry, entryFor resolves by id, launch forwards the desktop id,"
        + " and only the Dock new-window action sets newWindow");
} finally {
    server.close();
    rmSync(directory, { recursive: true, force: true });
}
