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
    property int unavailableReplies: 0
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
            case 1:
                test.expect(1.25, false)
                if (!settingsBridge.lastError) console.error("SCALE_FAIL", "missing profile error")
                break
            case 2:
                test.expect(1, true)
                if (settingsBridge.lastError) console.error("SCALE_FAIL", "stale profile error")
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
            case 8: console.error("SCALE_FAIL", "legacy refresh reset appearance"); break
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
                console.log("SCALE_BACKGROUND")
                break
            default: console.error("SCALE_FAIL", "background read reset appearance")
            }
        }
        function onDesktopFontSnapshotReceived(state) {
            if (test.step === 7) {
                test.expect(1.1, true)
                ++test.step
                Qt.callLater(function() {
                    settingsBridge.updateTextScale(1.25)
                    settingsBridge.updateTextScale(0.9)
                    settingsBridge.updateTextScale(1.5)
                })
            } else if (test.step === 18 && !settingsBridge.textScaleAvailable) {
                test.expect(0.9, false)
                // Reactivate after the initial failure and all three retries.
                if (++test.unavailableReplies === 4)
                    Qt.callLater(function() { settingsBridge.refreshTextScale() })
            } else if (test.step === 18 && test.unavailableReplies === 4) {
                test.expect(1.5, true)
                console.log("SCALE_PASS")
                Qt.quit()
            } else {
                console.error("SCALE_FAIL", "unexpected font reply", test.step)
            }
        }
    }
}
`);
    const snapshot = { globalBlurStrength: 0, globalLiquidStrength: 1, shellStyle: "macos",
        barIntegratedWithDock: false, dockWindowAnimationStyle: "genie" };
    const replies = [{ textScale: 1, textScaleReady: false, profileLoaded: false },
        1, 1.25, 1.5, null, 0.9, {}, 1.1,
        null, 1.1, 1.5, null, 1.25, { textScale: 1, textScaleReady: false }, 1.25, 0.9, 2.8, 0.9,
        null, null, null, null, 1.5];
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
    const args = ["--smoke-test", "--screenshot", join(root, "timeout.png")];
    const options = {
        timeout: 18000,
        env: { ...process.env, PATH: root + ":" + process.env.PATH, KOS_SCALE_LOG: calls,
            KOS_SHELL_DIR: join(root, "shell"), KOS_SCREENSHOT_DELAY_MS: "15000",
            XDG_RUNTIME_DIR: join(root, "runtime"), XDG_STATE_HOME: join(root, "state"),
            XDG_CONFIG_HOME: join(root, "config"), XDG_CACHE_HOME: join(root, "cache"),
            XDG_DATA_HOME: join(root, "data"), QT_FORCE_STDERR_LOGGING: "1",
            QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software" },
    };
    const child = spawn(process.argv[2], args, options);
    let log = "";
    let replaced = false;
    let background = false;
    for (const stream of [child.stdout, child.stderr])
        stream.on("data", chunk => {
            log += chunk;
            if (!replaced && log.includes("SCALE_REPLACE")) {
                replaced = true;
                const replacement = join(root, "state/config.new");
                writeFileSync(replacement, '{"textScale":1.1}');
                renameSync(replacement, file);
            }
            if (!background && log.includes("SCALE_BACKGROUND")) {
                background = true;
                const replacement = join(root, "state/config.new");
                // Several directory invalidations should produce one refresh.
                for (const scale of [1, 1.1, 1.5]) {
                    writeFileSync(replacement, JSON.stringify({textScale: scale}));
                    renameSync(replacement, file);
                }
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
            "updateTextScale 0.9", "snapshot", "snapshot", "snapshot",
            "snapshot", "snapshot", "snapshot", "snapshot"]);

    const good = { ...snapshot, textScaleReady: true };
    const loading = { textScale: 1, textScaleReady: false };
    writeFileSync(file, '{"version":38,"textScale":1.5}');
    // Return the newer family before releasing the older scale snapshot.
    // No file notification can help when the profile directory is read-only.
    writeFileSync(calls, "");
    writeFileSync(join(root, "apps/settings/main.qml"), `import QtQuick
Window {
    id: test
    property int step: 0
    Component.onCompleted: {
        if (settingsBridge.textScale !== 1) console.error("BAD_SEED")
        settingsBridge.appearanceSnapshot()
    }
    Connections {
        target: settingsBridge
        function onAppearanceSnapshotChanged(state) {
            if (++test.step === 1) {
                Qt.callLater(function() {
                    settingsBridge.updateTextScale(1.25)
                    settingsBridge.updateDesktopFontFamily("New")
                })
                return
            }
            if (state.desktopFontFamily !== "New") console.error("FONT_ROLLBACK")
            if (test.step === 2) {
                console.log("FAMILY_CONFIRMED")
                return
            }
            if (settingsBridge.textScale === 1.25 && settingsBridge.textScaleAvailable)
                console.log("FAMILY_PASS")
            Qt.quit()
        }
    }
}
`);
    const prior = { ...good, textScale: 1, desktopFontFamily: "Old" };
    const current = { ...good, textScale: 1.25, desktopFontFamily: "New" };
    writeFileSync(fake, `#!/bin/sh
[ "$5" = appearance-settings ] || exit 2
printf '%s %s\\n' "$6" "$7" >> "$KOS_SCALE_LOG"
case "$6" in
  updateTextScale)
    tries=0
    while [ ! -f "$KOS_SCALE_LOG.release" ]; do
        tries=$((tries+1)); [ "$tries" -lt 150 ] || exit 4
        sleep 0.02
    done
    if [ "$KOS_READY" = true ]; then echo '${JSON.stringify({ ...prior, textScale: 1.25 })}'
    else echo '${JSON.stringify({ ...prior, ...loading })}'; fi ;;
  updateDesktopFontFamily) echo '${JSON.stringify(current)}' ;;
  snapshot)
    if [ -f "$KOS_SCALE_LOG.release" ]; then echo '${JSON.stringify(current)}'
    else echo '${JSON.stringify(prior)}'; fi ;;
  *) exit 3 ;;
esac
`);
    // Both a valid reply and a late loading snapshot can predate the
    // setter that just confirmed the family. Neither can replace it.
    for (const available of [true, false]) {
        writeFileSync(calls, "");
        rmSync(calls + ".release", { force: true });
        const crossed = spawn(process.argv[2], args, {
            ...options, env: { ...options.env, KOS_READY: String(available) },
        });
        let overlap = "";
        for (const stream of [crossed.stdout, crossed.stderr])
            stream.on("data", chunk => {
                overlap += chunk;
                if (overlap.includes("FAMILY_CONFIRMED"))
                    writeFileSync(calls + ".release", "");
            });
        assert.equal(await new Promise(resolve => crossed.once("close", resolve)), 0, overlap);
        assert.match(overlap, /FAMILY_PASS/);
        assert.doesNotMatch(overlap, /FONT_ROLLBACK|BAD_SEED|ReferenceError|TypeError|Binding loop/);
        const operations = readFileSync(calls, "utf8").trim().split("\n").map(s => s.trim());
        assert.equal(operations[0], "snapshot");
        assert.deepEqual(operations.slice(1, 3).sort(), ["updateDesktopFontFamily New", "updateTextScale 1.25"]);
        assert.deepEqual(operations.slice(3), ["snapshot"]);
    }

    // Keep a real picker open while a background-only refresh fails. Calling
    // accepted() also checks the guard if a pending activation reaches QML.
    writeFileSync(join(root, "apps/settings/main.qml"), `import QtQuick
import QtQuick.Controls
import "${new URL("../../pages", import.meta.url).href}" as Pages
ApplicationWindow {
    id: test
    visible: true; width: 720; height: 800
    property int fullReplies: 0
    property var picker
    property var confirm
    Pages.FontSettingsPage {
        id: page
        width: parent.width
        bridge: settingsBridge
        colors: ({dark: false, primaryText: "black", secondaryText: "gray", card: "white", accent: "blue"})
        backend: QtObject {
            readonly property bool available: false
            readonly property string error: ""
            function refresh() {}
            function fontFamilies() { return ["Old", "New"] }
            function fontStyles() { return ["Regular"] }
            function fontStyleName(font) { return "Regular" }
        }
    }
    Connections {
        target: settingsBridge
        function onAppearanceSnapshotChanged(state) {
            ++test.fullReplies
            Qt.callLater(function() {
                if (test.fullReplies === 1) {
                    if (!page.desktopFontAvailable || settingsBridge.textScaleAvailable)
                        console.error("PICKER_FAIL legacy Shell")
                    settingsBridge.appearanceSnapshot()
                } else if (test.fullReplies === 2) {
                    test.picker = page.data.find(item => item.objectName === "font-picker")
                    test.confirm = test.picker.footer.contentChildren.find(
                        item => item.objectName === "font-picker-confirm")
                    test.picker.openedChanged.connect(function() {
                        if (!test.picker.opened) return
                        if (!test.confirm.enabled || !settingsBridge.textScaleAvailable)
                            console.error("PICKER_FAIL initial selection")
                        settingsBridge.refreshTextScale()
                        settingsBridge.updateGlassDebugValue("RefractionStrength", 2)
                    })
                    page.chooseDesktopFont()
                    test.picker.selectFamily("New")
                } else {
                    if (test.fullReplies === 3 && page.desktopFontFamily === "New")
                        console.log("PICKER_PASS")
                    Qt.quit()
                }
            })
        }
        function onGlassDebugSnapshotChanged() { console.log("GLASS_CONFIRMED") }
        function onTextScaleChanged() {
            if (!test.picker) return
            Qt.callLater(function() {
                const ready = settingsBridge.textScaleAvailable
                if (!test.picker.opened || test.confirm.enabled !== ready
                        || page.desktopFontFamily !== (ready ? "External" : "Old")
                        || test.picker.desktopFamily !== "New")
                    console.error("PICKER_FAIL", ready, test.confirm.enabled, page.desktopFontFamily)
                if (ready) {
                    test.picker.accept()
                } else {
                    test.picker.accepted()
                    // Reactivating during retry must not request a full preview reset.
                    settingsBridge.refreshTextScale()
                }
            })
        }
    }
}
`);
    writeFileSync(fake, `#!/bin/sh
[ "$5" = appearance-settings ] || exit 2
if [ "$6" = updateGlassPresetParameter ]; then
    echo '${JSON.stringify(prior)}'
    exit 0
fi
printf '%s %s\\n' "$6" "$7" >> "$KOS_SCALE_LOG"
case $(wc -l < "$KOS_SCALE_LOG") in
  1) echo '${JSON.stringify({ ...snapshot, desktopFontFamily: "Old" })}' ;;
  2) echo '${JSON.stringify(prior)}' ;;
  3) tries=0
     while [ ! -f "$KOS_SCALE_LOG.glass" ]; do
         tries=$((tries+1)); [ "$tries" -lt 150 ] || exit 4
         sleep 0.02
     done
     echo '${JSON.stringify({ ...prior, ...loading, desktopFontFamily: "Pending" })}' ;;
  4) echo '${JSON.stringify({ ...prior, desktopFontFamily: "External" })}' ;;
  5) echo '${JSON.stringify(current)}' ;;
  *) exit 3 ;;
esac
`);
    writeFileSync(calls, "");
    const picker = spawn(process.argv[2], args, options);
    let trace = "";
    for (const stream of [picker.stdout, picker.stderr])
        stream.on("data", chunk => {
            trace += chunk;
            if (trace.includes("GLASS_CONFIRMED")) writeFileSync(calls + ".glass", "");
        });
    assert.equal(await new Promise(resolve => picker.once("close", resolve)), 0, trace);
    assert.doesNotMatch(trace, /PICKER_FAIL|ReferenceError|TypeError|Binding loop|QProcess: Destroyed/);
    assert.match(trace, /GLASS_CONFIRMED/);
    assert.match(trace, /PICKER_PASS/);
    assert.deepEqual(readFileSync(calls, "utf8").trim().split("\n").map(s => s.trim()),
        ["snapshot", "snapshot", "snapshot", "snapshot", "updateDesktopFontFamily New"]);
} finally {
    rmSync(root, { recursive: true, force: true });
}
