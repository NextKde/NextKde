import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// Run the real SettingsBridge on a kwinrc like the one Plasma keeps. Changing
// one effect parameter must leave everything KWin stores there as it is.
const root = mkdtempSync(join(tmpdir(), "kos-glass-debug-"));
try {
    for (const path of ["apps/settings", "shell", "runtime", "config"])
        mkdirSync(join(root, path), { recursive: true, mode: 0o700 });
    writeFileSync(join(root, "shell/shell.qml"), "import QtQuick\nItem {}\n");
    writeFileSync(join(root, "apps/settings/main.qml"), `import QtQuick
Window {
    id: test
    property int step: 0
    function expect(controls, key, value) {
        const actual = controls.find(control => control.key === key).value
        if (actual !== value) console.error("GLASS_FAIL", key, typeof actual, actual)
    }
    Component.onCompleted: settingsBridge.updateGlassDebugValue("Brightness", 1.25)
    Connections {
        target: settingsBridge
        function onGlassDebugSnapshotChanged(controls) {
            test.expect(controls, "Brightness", 1.25)
            test.expect(controls, "NoiseStrength", 7)
            test.expect(controls, "BlurDocks", true)
            test.expect(controls, "BlurMenus", false)
            if (++test.step === 1) {
                test.expect(controls, "WindowClasses", "quickshell\\nfirefox, kitty")
                Qt.callLater(() => settingsBridge.updateGlassDebugValue("WindowClasses", "kitty"))
                return
            }
            test.expect(controls, "WindowClasses", "kitty")
            console.log("GLASS_PASS")
            Qt.quit()
        }
    }
}
`);
    const fake = join(root, "quickshell");
    writeFileSync(fake, `#!/bin/sh
echo '${JSON.stringify({ globalBlurStrength: 0, globalLiquidStrength: 1, shellStyle: "macos",
        barIntegratedWithDock: false, dockWindowAnimationStyle: "genie" })}'
`);
    chmodSync(fake, 0o755);
    const tiles = '{"layoutDirection":"horizontal","tiles":[{"width":0.25},{"width":0.75}]}';
    const kwinrc = windowClasses => `[$Version]
update_info=kwin.upd:replace-scalein-with-scale

[Desktops]
Id_1=0fd36c1b-8a8e-4a3e-8f1c-6e2b0e5c8a11
Name_1=工作, 邮件
Number=2

[Effect-blurplus]
BlurDocks=true
BlurMenus=false
${windowClasses ? "" : "Brightness=1.25\n"}NoiseStrength=7
WindowClasses=${windowClasses || "kitty"}

[Tiling][0fd36c1b-8a8e-4a3e-8f1c-6e2b0e5c8a11][eDP-1]
tiles=${tiles}

[org.kde.kdecoration2]
ButtonsOnLeft=XIA
theme[$e]=$HOME/theme
`;
    const file = join(root, "config/kwinrc");
    writeFileSync(file, kwinrc("quickshell\\nfirefox, kitty"));
    const run = spawnSync(process.argv[2],
        ["--smoke-test", "--screenshot", join(root, "timeout.png")], {
            timeout: 15000, encoding: "utf8",
            env: { ...process.env, PATH: root + ":" + process.env.PATH,
                KOS_SHELL_DIR: join(root, "shell"), KOS_SCREENSHOT_DELAY_MS: "12000",
                XDG_RUNTIME_DIR: join(root, "runtime"), XDG_STATE_HOME: join(root, "state"),
                XDG_CONFIG_HOME: join(root, "config"), XDG_CACHE_HOME: join(root, "cache"),
                XDG_DATA_HOME: join(root, "data"), QT_FORCE_STDERR_LOGGING: "1",
                QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software" },
        });
    const log = run.stdout + run.stderr;
    assert.equal(run.status, 0, log);
    assert.match(log, /GLASS_PASS/);
    assert.equal(readFileSync(file, "utf8"), kwinrc(""));
    assert.doesNotMatch(log, /GLASS_FAIL|ReferenceError|TypeError/);
    console.log("Glass debug: one changed parameter leaves the rest of kwinrc alone");
} finally {
    rmSync(root, { recursive: true, force: true });
}
