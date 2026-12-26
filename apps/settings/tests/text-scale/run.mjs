import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// Run the real SettingsBridge and ShellIpcClient. Only the Quickshell CLI is
// substituted, in an isolated checkout with its own navigation socket.
const root = mkdtempSync(join(tmpdir(), "kos-scale-"));
try {
    for (const path of ["apps/settings", "shell", "state/quickshell/kos/appearance", "runtime"])
        mkdirSync(join(root, path), { recursive: true, mode: 0o700 });
    const file = join(root, "state/quickshell/kos/appearance/config.json");
    writeFileSync(file, '{"version":"36","textScale":1.25}');
    writeFileSync(join(root, "shell/shell.qml"), "import QtQuick\nItem {}\n");
    writeFileSync(join(root, "apps/settings/main.qml"), `import QtQuick
Window {
    id: test
    property int step: 0
    function expect(scale, available) {
        if (settingsBridge.textScale !== scale || settingsBridge.textScaleAvailable !== available) {
            console.error("SCALE_FAIL", step, settingsBridge.textScale, settingsBridge.textScaleAvailable)
            Qt.quit()
        }
    }
    Component.onCompleted: {
        expect(1.25, false)
        settingsBridge.appearanceSnapshot()
        settingsBridge.appearanceSnapshot()
    }
    Connections {
        target: settingsBridge
        function onAppearanceSnapshotChanged(state) {
            switch (++test.step) {
            case 1: test.expect(1.25, false); break // loading, retry
            case 2:
                test.expect(1, true)
                Qt.callLater(function() {
                    settingsBridge.updateTextScale(1)
                    settingsBridge.updateTextScale(1.25)
                    settingsBridge.updateTextScale(1.1)
                    settingsBridge.updateTextScale(1.5)
                })
                break
            case 3: test.expect(1.25, true); break
            case 4:
                test.expect(1.5, true)
                Qt.callLater(function() { settingsBridge.appearanceSnapshot() })
                break
            case 5: test.expect(1.5, false); break // broken reply, retry
            case 6:
                test.expect(0.9, true)
                Qt.callLater(function() { settingsBridge.appearanceSnapshot() })
                break
            case 7:
                test.expect(1, false) // old Shell
                settingsBridge.updateTextScale(1.25)
                console.log("SCALE_REPLACE")
                break
            case 8:
                test.expect(1.1, true)
                Qt.callLater(function() {
                    settingsBridge.updateTextScale(1.25)
                    settingsBridge.updateTextScale(0.9)
                    settingsBridge.updateTextScale(1.5)
                })
                break
            case 9: test.expect(1.1, false); break // write reply lost during a burst
            case 10: test.expect(1.1, true); break // read before replaying 1.5
            case 11:
                test.expect(1.5, true)
                Qt.callLater(function() { settingsBridge.updateTextScale(1.25) })
                break
            case 12: test.expect(1.5, false); break
            case 13:
                test.expect(1.25, true) // applied before disconnect, no second write
                Qt.callLater(function() { settingsBridge.updateTextScale(0.9) })
                break
            case 14: test.expect(1.25, false); break // Shell is starting
            case 15: test.expect(1.25, true); break
            case 16:
                test.expect(0.9, true)
                Qt.callLater(function() { settingsBridge.appearanceSnapshot() })
                break
            case 17: test.expect(0.9, false); break // invalid scale in a "ready" reply
            case 18:
                test.expect(0.9, true)
                console.log("SCALE_PASS")
                Qt.quit()
            }
        }
    }
}
`);
    const snapshot = { globalBlurStrength: 0, globalLiquidStrength: 1, shellStyle: "macos",
        barIntegratedWithDock: false, dockWindowAnimationStyle: "genie" };
    const replies = [{ textScale: 1, textScaleReady: false }, 1, 1.25, 1.5, null, 0.9, {}, 1.1,
        null, 1.1, 1.5, null, 1.25, { textScale: 1, textScaleReady: false }, 1.25, 0.9, 2.8, 0.9];
    const fake = join(root, "quickshell");
    writeFileSync(fake, `#!/bin/sh
[ "$5" = appearance-settings ] || exit 2
printf '%s %s\\n' "$6" "$7" >> "$KOS_SCALE_LOG"
case $(wc -l < "$KOS_SCALE_LOG") in
${replies.map((value, index) => {
        const fields = typeof value === "number" ? { textScale: value, textScaleReady: true } : value;
        return `  ${index + 1}) echo '${value === null ? "broken" : JSON.stringify({ ...snapshot, ...fields })}' ;;`;
    }).join("\n")}
  *) exit 3 ;;
esac
`);
    chmodSync(fake, 0o755);
    const calls = join(root, "calls");
    // Smoke mode suppresses background update checks. The screenshot timer
    // provides a deadline; the test window exits before it fires.
    const child = spawn(process.argv[2], ["--smoke-test", "--screenshot", join(root, "timeout.png")], {
        timeout: 18000,
        env: { ...process.env, PATH: root + ":" + process.env.PATH, KOS_SCALE_LOG: calls,
            KOS_SHELL_DIR: join(root, "shell"), KOS_SCREENSHOT_DELAY_MS: "15000",
            XDG_RUNTIME_DIR: join(root, "runtime"), XDG_STATE_HOME: join(root, "state"),
            XDG_CONFIG_HOME: join(root, "config"), XDG_CACHE_HOME: join(root, "cache"),
            XDG_DATA_HOME: join(root, "data"), QT_FORCE_STDERR_LOGGING: "1",
            QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software" },
    });
    let log = "";
    let replaced = false;
    for (const stream of [child.stdout, child.stderr])
        stream.on("data", chunk => {
            log += chunk;
            if (!replaced && log.includes("SCALE_REPLACE")) {
                replaced = true;
                const replacement = join(root, "state/config.new");
                writeFileSync(replacement, '{"textScale":1.1}');
                renameSync(replacement, file);
            }
        });
    assert.equal(await new Promise(resolve => child.once("close", resolve)), 0, log);
    assert.match(log, /SCALE_PASS/);
    assert.doesNotMatch(log, /SCALE_FAIL|ReferenceError|TypeError|Binding loop/);
    assert.deepEqual(readFileSync(calls, "utf8").trim().split("\n").map(s => s.trim()),
        ["snapshot", "snapshot", "updateTextScale 1.25", "updateTextScale 1.5",
            "snapshot", "snapshot", "snapshot", "snapshot",
            "updateTextScale 1.25", "snapshot", "updateTextScale 1.5",
            "updateTextScale 1.25", "snapshot", "updateTextScale 0.9", "snapshot",
            "updateTextScale 0.9", "snapshot", "snapshot"]);
} finally {
    rmSync(root, { recursive: true, force: true });
}
