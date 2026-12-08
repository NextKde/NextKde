import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

test("KosFloatPanel resets motion state on external unmap and output loss so show() reopens", () => {
    const repoRoot = fileURLToPath(new URL("../..", import.meta.url));
    const tmpDir = mkdtempSync(join(tmpdir(), "kos-float-panel-loss-"));
    try {
        const qsRoot = join(tmpDir, "shell");
        const commonDir = join(qsRoot, "desktop/modules/common");
        const kosUiDir = join(qsRoot, "Kos/Ui");
        const kosUiFoundationDir = join(kosUiDir, "foundation");

        mkdirSync(commonDir, { recursive: true });
        mkdirSync(kosUiFoundationDir, { recursive: true });

        const patchedPanelQml = readFileSync(
            join(repoRoot, "shell/desktop/modules/common/KosFloatPanel.qml"),
            "utf8"
        )
            .replace(/^import Quickshell\.Wayland$/m, "import QtQuick.Window")
            .replace(/^\s*WlrLayershell\.[^\n]*\n(\s*\?\s*[^\n]*\n)?/gm, "")
            .replace(/^\s*exclusionMode:[^\n]*\n/gm, "")
            .replace(/^\s*anchors\s*\{[^\n]*\n/gm, "")
            .replace(/^\s*mask:\s*[^\n]*\n/gm, "")
            .replace(/^\s*Region\s*\{[^\n]*\n/gm, "")
            .replace(/^\s*BackgroundEffect\.blurRegion:[\s\S]*?:\s*null\s*\n/gm, "")
            .replace(/\bPanelWindow\s*\{/, "Window {\n        width: 1280\n        height: 720");
        writeFileSync(join(commonDir, "KosFloatPanel.qml"), patchedPanelQml);
        symlinkSync(
            join(repoRoot, "shell/desktop/modules/common/PopupMotion.qml"),
            join(commonDir, "PopupMotion.qml")
        );

        writeFileSync(join(commonDir, "qmldir"), [
            "module qs.desktop.modules.common",
            "KosFloatPanel 1.0 KosFloatPanel.qml",
            "PopupMotion 1.0 PopupMotion.qml",
            "singleton AppearanceConfigService 1.0 AppearanceConfigService.qml",
            "singleton AppearanceTokens 1.0 AppearanceTokens.qml",
            "singleton ScreenLifecycle 1.0 ScreenLifecycle.qml",
            "singleton WallpaperColorSource 1.0 WallpaperColorSource.qml",
            "KosCardShadow 1.0 KosCardShadow.qml",
            "LiquidGlassPanel 1.0 LiquidGlassPanel.qml",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "AppearanceConfigService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject { property bool reduceMotion: false }",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "AppearanceTokens.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    readonly property bool resolvedAppearanceIsDark: true",
            "    readonly property var shape: ({ cornerExponent: 2.0 })",
            "    readonly property var motion: ({",
            "        popupAnimatesOnShow: true,",
            "        popupStartScale: 0.94,",
            "        popupAnchorOffset: 8,",
            "        popupOpenDuration: 150,",
            "        popupCloseDuration: 120,",
            "        enterCurve: Easing.OutCubic,",
            "        exitCurve: Easing.InCubic,",
            "        base: ({ duration: 150 }),",
            "    })",
            "    readonly property var glass: ({ materialOpacity: 0.9, ambientMultiplier: 1.0 })",
            "    readonly property var colors: ({ surfaceContainer: '#202020' })",
            "    readonly property var surface: QtObject {",
            "        function pick(a, b) { return a }",
            "    }",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "ScreenLifecycle.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property var activeScreen: null",
            "    property bool outputAvailable: true",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "WallpaperColorSource.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property color primary: '#336699'",
            "    property color secondary: '#224466'",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "KosCardShadow.qml"), [
            "import QtQuick",
            "Item {",
            "    property bool castEnabled: true",
            "    property real cardWidth: 0",
            "    property real cardHeight: 0",
            "    property real cornerRadius: 0",
            "    property real cornerExponent: 2",
            "    property real offsetX: 0",
            "    property real offsetY: 0",
            "    property real softness: 0",
            "    property color shadowColor: 'transparent'",
            "    property real debugMode: 0",
            "    property real margin: 24",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "LiquidGlassPanel.qml"), [
            "import QtQuick",
            "Item {",
            "    property real radius: 0",
            "    property real cornerExponent: 2",
            "    property int materialDepth: 1",
            "    property string material: 'thick'",
            "    property color baseColor: '#202020'",
            "    property real surfaceOpacity: 1",
            "    property real tonalOpacity: 1",
            "    property color ambientPrimary: '#336699'",
            "    property color ambientSecondary: '#224466'",
            "    property real ambientStrength: 0.3",
            "    property bool useKwinEffect: true",
            "    property bool blurOverrideEnabled: false",
            "    property real blurStrength: 0.3",
            "    property bool scrimEnabled: false",
            "    property string scrimLevel: 'custom'",
            "    property real scrimCap: 0.8",
            "    property real scrimDecay: 1.0",
            "    property bool scrimFixed: true",
            "    property bool scrimGraphite: true",
            "    property bool scrimPearl: false",
            "    property int scrimTintOverride: 0",
            "    property var blurRegion: null",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(kosUiDir, "qmldir"), [
            "module Kos.Ui",
            "SpringMotion 1.0 foundation/SpringMotion.qml",
        ].join("\n") + "\n");

        writeFileSync(join(kosUiFoundationDir, "qmldir"), [
            "module Kos.Ui.foundation",
            "SpringMotion 1.0 SpringMotion.qml",
        ].join("\n") + "\n");

        writeFileSync(join(kosUiFoundationDir, "SpringMotion.qml"), [
            "import QtQuick",
            "QtObject {",
            "    property real target: 0",
            "    property real value: 0",
            "    property real response: 0.28",
            "    property bool enabled: true",
            "    function snap() { value = target }",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(qsRoot, "shell.qml"), `
import QtQuick
import Quickshell
import qs.desktop.modules.common

ShellRoot {
    id: root
    property int step: 0
    property bool failed: false

    function check(cond, msg) {
        if (!cond) {
            failed = true
            console.error("FAIL:", msg)
            Qt.quit()
        }
    }

    KosFloatPanel {
        id: panel
        modal: false
        Item { width: 240; height: 120 }
    }

    Timer {
        interval: 40
        repeat: true
        running: true
        onTriggered: {
            if (root.step === 0) {
                panel.show()
                root.check(panel.visible === true, "panel opens initially")
                root.check(panel.requestedOpen === true, "requestedOpen becomes true after show()")
            } else if (root.step === 1) {
                // Simulate external compositor close (e.g. KWin closing surface on output loss)
                panel.visible = false
                root.check(panel.visible === false, "panel becomes invisible after external unmap")
                root.check(panel.requestedOpen === false, "requestedOpen resets after external unmap")
            } else if (root.step === 2) {
                // Subsequent show() must reopen cleanly
                panel.show()
                root.check(panel.visible === true, "panel reopens after external unmap")
                root.check(panel.requestedOpen === true, "requestedOpen is true on reopen")
            } else if (root.step === 3) {
                // Simulate hide() called when window was already unmapped
                panel.visible = false
                panel.hide()
                root.check(panel.requestedOpen === false, "hide() while unmapped keeps requestedOpen false")
            } else if (root.step === 4) {
                panel.show()
                root.check(panel.visible === true && panel.requestedOpen === true, "panel opens before output loss")
            } else if (root.step === 5) {
                // Simulate ScreenLifecycle.outputAvailable -> false during sleep/hotplug
                ScreenLifecycle.outputAvailable = false
                root.check(panel.visible === false, "panel hides when outputAvailable becomes false")
                root.check(panel.requestedOpen === false, "requestedOpen resets when outputAvailable becomes false")
            } else if (root.step === 6) {
                ScreenLifecycle.outputAvailable = true
                panel.show()
                root.check(panel.visible === true && panel.requestedOpen === true, "panel reopens cleanly after output recovery")
                if (!root.failed)
                    console.info("FLOAT_PANEL_OUTPUT_LOSS_PASS")
                Qt.quit()
            }
            root.step++
        }
    }
}
`);

        const result = spawnSync("quickshell", ["-p", qsRoot], {
            encoding: "utf8",
            timeout: 15000,
            env: {
                ...process.env,
                QT_QPA_PLATFORM: "offscreen",
                QT_QUICK_BACKEND: "software",
                WAYLAND_DISPLAY: "",
                DISPLAY: "",
                XDG_CONFIG_HOME: join(tmpDir, "config"),
                XDG_STATE_HOME: join(tmpDir, "state"),
                XDG_RUNTIME_DIR: join(tmpDir, "runtime"),
            },
        });
        const output = (result.stdout || "") + (result.stderr || "");
        assert.equal(result.error, undefined, String(result.error));
        assert.equal(result.status, 0, output);
        assert.doesNotMatch(output, /FAIL:|ReferenceError|TypeError|Binding loop|Failed to compile|Failed to instantiate/, output);
        assert.match(output, /FLOAT_PANEL_OUTPUT_LOSS_PASS/, output);
    } finally {
        rmSync(tmpDir, { recursive: true, force: true });
    }
});
