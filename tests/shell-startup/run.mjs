import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// Boots the shipping DesktopEnvironment and modules on a headless Wayland
// compositor, with an isolated StateDir and a proxy that rejects session writes.
// Require both configuration loading and the complete arrival sequence. The
// offscreen fixtures exercise individual components, not the full module graph.
//
// argv[2] quickshell, argv[3] weston (both default to what is on PATH).
const quickshell = process.argv[2] || "quickshell";
const weston = process.argv[3] || "weston";
const repository = fileURLToPath(new URL("../..", import.meta.url));
const sourceShell = join(repository, "shell");

const directory = mkdtempSync(join(tmpdir(), "kos-shell-startup-"));
const runtime = join(directory, "runtime");
mkdirSync(runtime, { mode: 0o700 });
const display = "wayland-kos-shell-test";
const shell = join(directory, "shell");
const state = join(directory, "state");
const platformSocket = join(runtime, "platform.sock");
mkdirSync(shell);
mkdirSync(join(state, "appearance"), { recursive: true });
// Quickshell's StateDir pragma points here; QSettings needs the directory to
// exist before the widget crash guard can persist its pending-load markers.
mkdirSync(join(state, "quickshell", "kos-startup-test"), { recursive: true });
const crashGuardState = join(state, "quickshell", "kos-startup-test",
    "widget-crash-guard.ini");
writeFileSync(join(state, "appearance/config.json"), JSON.stringify({
    version: 33, reduceMotion: false, startupRevealDuration: 800,
}));
// Link the production modules; only the entrypoint's persistence namespace changes.
for (const name of ["desktop", "shared", "Kos"])
    symlinkSync(join(sourceShell, name), join(shell, name));

// The fixture also owns the widget crash-guard regression: quitting on purpose
// while a widget load is in flight must not leave a pending marker behind, or
// the next start reports every loading widget as crashed and retires it. The
// endpoint is injected only into this temporary entrypoint.
const entrypoint = readFileSync(join(sourceShell, "shell.qml"), "utf8")
    .replace("$BASE/quickshell/kos", `${state}/quickshell/kos-startup-test`)
    .replace("import Quickshell\n", "import Quickshell\nimport Quickshell.Io\n")
    .replace("import qs.desktop\n", "import qs.desktop\nimport qs.desktop.modules.deskcenter\n")
    .replace("ShellRoot {", `ShellRoot {
    IpcHandler {
        target: "kos-startup-guard"
        // Arm a synthetic in-flight package load. Quickshell must drop the
        // marker while the ordinary component tree is destroyed, whether the
        // quit comes from Qt.quit() or the qs kill IPC command used by the
        // service's ExecStop.
        function armLoad(): void {
            WidgetCrashGuard.beginLoad("org.nextkde.test.crash-guard", "test-revision")
            // Keep the marker in flight while this harness opens a second IPC
            // connection for the quit/kill command.
            WidgetCrashGuard._settleTimer.running = false
        }
        function quitShell(): void {
            Qt.quit()
        }
    }`);
writeFileSync(join(shell, "shell.qml"), entrypoint);
let platformProcess;
let westonProcess;
let shellProcess;
let shellOutput = "";

function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitForFile(path, process_, deadlineMs) {
    const deadline = Date.now() + deadlineMs;
    while (Date.now() < deadline) {
        if (existsSync(path))
            return true;
        if (process_.exitCode !== null || process_.signalCode !== null)
            return false;
        await sleep(100);
    }
    return false;
}

async function stop(process_) {
    if (!process_ || process_.exitCode !== null || process_.signalCode !== null)
        return;
    process_.kill("SIGTERM");
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline && process_.exitCode === null
            && process_.signalCode === null)
        await sleep(100);
    if (process_.exitCode === null && process_.signalCode === null)
        process_.kill("SIGKILL");
}

function runtimeEnvironment() {
    return { ...process.env, XDG_RUNTIME_DIR: runtime, WAYLAND_DISPLAY: display };
}

function shellEnvironment() {
    return {
        ...runtimeEnvironment(),
        QT_QPA_PLATFORM: "wayland",
        QT_QUICK_BACKEND: "software",
        QT_FORCE_STDERR_LOGGING: "1",
        KOS_PLATFORM_SOCKET: platformSocket,
    };
}

function startShell() {
    shellProcess = spawn(quickshell, ["-p", shell, "--no-color"], {
        env: shellEnvironment(),
        stdio: ["ignore", "pipe", "pipe"],
    });
    shellOutput = "";
    shellProcess.stdout.on("data", (chunk) => { shellOutput += chunk; });
    shellProcess.stderr.on("data", (chunk) => { shellOutput += chunk; });
}

async function waitForConfiguration() {
    const deadline = Date.now() + 45000;
    while (Date.now() < deadline) {
        if (shellOutput.includes("Configuration Loaded"))
            return true;
        if (shellProcess.exitCode !== null || shellProcess.signalCode !== null)
            return false;
        await sleep(250);
    }
    return false;
}

async function waitForExit(process_, deadlineMs) {
    const deadline = Date.now() + deadlineMs;
    while (Date.now() < deadline && process_.exitCode === null
            && process_.signalCode === null)
        await sleep(100);
    return process_.exitCode !== null || process_.signalCode !== null;
}

function readCrashGuard() {
    try {
        return readFileSync(crashGuardState, "utf8");
    } catch {
        return "";
    }
}

function pendingMarker(contents) {
    const match = contents.match(/^pendingJson=(.*)$/m);
    return match ? match[1].trim() : "";
}

function callGuard(functionName) {
    return spawnSync(quickshell,
        ["-p", shell, "ipc", "call", "kos-startup-guard", functionName], {
        env: runtimeEnvironment(),
        encoding: "utf8",
        timeout: 10000,
    });
}

function armWidgetLoad() {
    const armed = callGuard("armLoad");
    if (armed.error || armed.status !== 0) {
        console.error(`could not arm a widget load marker\n${armed.stderr || ""}`);
        return false;
    }
    const contents = readCrashGuard();
    const marker = pendingMarker(contents);
    if (marker.length === 0 || marker === "{}") {
        console.error("the regression did not persist an in-flight load marker:\n"
            + (contents || `(missing ${crashGuardState})`));
        return false;
    }
    return true;
}

async function verifyIntentionalExit(label, request, requireSuccess = false) {
    if (request.error || (requireSuccess && request.status !== 0)
            || !await waitForExit(shellProcess, 5000)) {
        console.error(`${label} did not stop the shell cleanly\n`
            + `${request.stderr || ""}\n${shellOutput}`);
        return false;
    }
    if (shellProcess.exitCode !== 0 || shellProcess.signalCode !== null) {
        console.error(`${label} exited unsuccessfully (code ${shellProcess.exitCode}, `
            + `signal ${shellProcess.signalCode})\n${shellOutput}`);
        return false;
    }
    const contents = readCrashGuard();
    if (pendingMarker(contents) !== "{}") {
        console.error(`${label} left widget load markers behind:\n`
            + (contents || `(missing ${crashGuardState})`));
        return false;
    }
    return true;
}

async function main() {
    // A headless compositor with the software renderer: CI containers have no
    // GPU at all, and the GL renderer aborts before the shell can connect.
    const help = spawnSync(weston, ["--help"], { encoding: "utf8" });
    const helpText = (help.stdout || "") + (help.stderr || "");
    const renderer = helpText.includes("--renderer=pixman") ? "--renderer=pixman"
        : helpText.includes("--use-pixman") ? "--use-pixman" : null;

    const westonArguments = ["--backend=headless", `--socket=${display}`];
    if (renderer)
        westonArguments.push(renderer);
    console.log(`weston: ${westonArguments.join(" ")}`);

    platformProcess = spawn("python3", [join(repository, "tests/shell-startup/isolated-platform.py"),
        platformSocket, state], { stdio: ["ignore", "pipe", "pipe"] });
    if (!await waitForFile(platformSocket, platformProcess, 5000))
        throw new Error("isolated platform did not start");

    westonProcess = spawn(weston, westonArguments, {
        env: { ...process.env, XDG_RUNTIME_DIR: runtime },
        stdio: ["ignore", "pipe", "pipe"],
    });
    let westonOutput = "";
    westonProcess.stdout.on("data", (chunk) => { westonOutput += chunk; });
    westonProcess.stderr.on("data", (chunk) => { westonOutput += chunk; });

    const socketPath = join(runtime, display);
    if (!await waitForFile(socketPath, westonProcess, 15000)) {
        console.error(`weston never created ${socketPath}\n${westonOutput}`);
        await stop(westonProcess);
        return 1;
    }

    startShell();
    // "Configuration Loaded" is Quickshell's own success line: printed once
    // the whole configuration has been parsed and the object tree built.
    if (!await waitForConfiguration()) {
        console.error(`no "Configuration Loaded" from quickshell\n${shellOutput}`);
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }

    // A configuration that loads and then dies a moment later is still a
    // broken shell, so hold the session open and re-check before passing.
    await sleep(4000);
    if (shellProcess.exitCode !== null || shellProcess.signalCode !== null) {
        console.error(`quickshell died right after loading\n${shellOutput}`);
        await stop(westonProcess);
        return 1;
    }
    console.log("shell.qml loaded and stayed alive on headless weston");
    const phases = [...shellOutput.matchAll(/\[StartupReveal\] (\w+)/g)].map(match => match[1]);
    console.log(`StartupReveal: ${phases.join(" → ")}`);
    if (phases.join(",") !== "idle,fading,bar,dock,icons,done"
            || /TypeError|ReferenceError|is not a type|Cannot assign/.test(shellOutput)) {
        console.error(shellOutput);
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }

    // Quit through Qt.quit() with a widget load still in flight. WidgetCrashGuard
    // is a singleton whose own destruction handler never runs on this path, so
    // the ordinary desktop tree must clear the marker (clearPendingAll).
    if (!armWidgetLoad()) {
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }
    const qtQuit = callGuard("quitShell");
    if (!await verifyIntentionalExit("Qt.quit", qtQuit)) {
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }
    console.log("Qt.quit cleared in-flight widget load markers");

    // The systemd unit stops the Shell through `qs kill --pid`, so exercise the
    // same IPC path after a fresh startup. This is the production restart and
    // logout path; it must clear markers before systemd would send SIGTERM.
    startShell();
    if (!await waitForConfiguration()) {
        console.error(`no "Configuration Loaded" from restarted quickshell\n${shellOutput}`);
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }
    await sleep(1000);
    if (!armWidgetLoad()) {
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }
    const killed = spawnSync(quickshell, ["kill", "--pid", String(shellProcess.pid)], {
        env: runtimeEnvironment(),
        encoding: "utf8",
        timeout: 10000,
    });
    if (!await verifyIntentionalExit("qs kill", killed, true)) {
        await stop(shellProcess);
        await stop(westonProcess);
        return 1;
    }
    console.log("qs kill cleared in-flight widget load markers");
    await stop(westonProcess);
    return 0;
}

let exitCode = 1;
try {
    exitCode = await main();
} catch (error) {
    console.error(String((error && error.stack) || error));
} finally {
    await stop(shellProcess);
    await stop(westonProcess);
    await stop(platformProcess);
    try {
        rmSync(directory, { recursive: true, force: true });
    } catch {
        console.error(`left ${directory} for the system temp reaper`);
    }
}
process.exit(exitCode);
