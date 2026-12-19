import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawn, spawnSync } from "node:child_process";

const binary = process.argv[2];
const quickshell = process.argv[3] || "quickshell";
assert(binary, "usage: bridge.mjs <kos-settings binary> [quickshell binary]");
const directory = mkdtempSync(join(tmpdir(), "kos-notification-bridge-"));
const shellDir = join(directory, "shell");
const dataHome = join(directory, "data-home");
mkdirSync(shellDir);
mkdirSync(dataHome);
mkdirSync(join(directory, "apps/settings"), { recursive: true });

// Minimal valid PCM WAV + bogus non-audio file for import validation tests.
const wavHeader = Buffer.alloc(44);
wavHeader.write("RIFF", 0);
wavHeader.writeUInt32LE(36, 4);
wavHeader.write("WAVE", 8);
wavHeader.write("fmt ", 12);
wavHeader.writeUInt32LE(16, 16);
wavHeader.writeUInt16LE(1, 20);
wavHeader.writeUInt16LE(1, 22);
wavHeader.writeUInt32LE(44100, 24);
wavHeader.writeUInt32LE(88200, 28);
wavHeader.writeUInt16LE(2, 32);
wavHeader.writeUInt16LE(16, 34);
wavHeader.write("data", 36);
wavHeader.writeUInt32LE(0, 40);
const validWavPath = join(directory, "tone.wav");
const bogusWavPath = join(directory, "not-audio.wav");
writeFileSync(validWavPath, wavHeader);
writeFileSync(bogusWavPath, "plain text pretending to be wav");

writeFileSync(join(shellDir, "shell.qml"), `import QtQuick
import Quickshell
import Quickshell.Io
Scope {
    id: fixture
    property bool badges: true
    property bool sound: false
    property bool blocked: false
    property string customSoundPath: ""
    property string customSoundName: ""
    property real soundVolume: 0.7
    property int previewCount: 0
    IpcHandler {
        id: handler
        target: "notification-settings"
        function snapshot(): string { return JSON.stringify({ready:true,
            sources:[{key:"desktop:mail", appName:"邮件"}], blockedKeys:fixture.blocked ? ["desktop:mail"] : [],
            showNotificationBadges:fixture.badges, soundEnabled:fixture.sound,
            customSoundPath:fixture.customSoundPath, customSoundName:fixture.customSoundName,
            soundVolume:fixture.soundVolume, previewCount:fixture.previewCount,
            bannersEnabled:true, showPreview:true, saveError:""}) }
        function setPreference(key: string, value: bool): string {
            if (key === "invalid") return "invalid JSON"
            if (key === "soundEnabled") fixture.sound = value
            else fixture.badges = value
            return snapshot()
        }
        function setBlocked(key: string, value: bool): string { fixture.blocked=value; return snapshot() }
        function setCustomSound(path: string, name: string): string {
            fixture.customSoundPath = path
            fixture.customSoundName = name
            return snapshot()
        }
        function setSoundVolume(vol: real): string {
            fixture.soundVolume = vol
            return snapshot()
        }
        function previewSound(): string {
            fixture.previewCount++
            return JSON.stringify({ok: true})
        }
    }
}
`);
writeFileSync(join(directory, "apps/settings/main.qml"), `import QtQuick
import QtQuick.Controls
ApplicationWindow {
    visible:true; width:320; height:200
    property int step:0
    function assert(value, message) { if (!value) throw new Error(message) }
    Connections {
        target: settingsBridge
        function onNotificationSnapshotChanged(state) {
            if (step === 0) {
                assert(state.ready && state.sources[0].appName === "邮件", "snapshot preserves policy and app list: " + JSON.stringify(state) + " / " + settingsBridge.lastError)
                assert(state.showNotificationBadges, "initial badge state")
                step++
                settingsBridge.setNotificationPreference("showNotificationBadges", false)
            } else if (step === 1) {
                assert(!state.showNotificationBadges, "preference round trip")
                assert(!state.soundEnabled, "sound defaults off")
                step++
                settingsBridge.setNotificationPreference("soundEnabled", true)
            } else if (step === 2) {
                assert(state.soundEnabled, "sound preference round trip")
                step++
                settingsBridge.setNotificationBlocked("desktop:mail", true)
            } else if (step === 3) {
                assert(state.blockedKeys[0] === "desktop:mail", "application policy round trip")
                step++
                settingsBridge.importNotificationSound("file://${bogusWavPath}")
            } else if (step === 4) {
                assert(state.ready === undefined && settingsBridge.lastError.length > 0, "bogus audio rejected with error")
                step++
                settingsBridge.importNotificationSound("file://${validWavPath}")
            } else if (step === 5) {
                assert(state.customSoundName === "tone.wav" && state.customSoundPath.indexOf("/kos/notification-sounds/custom-") >= 0, "valid audio imported into managed dir: " + JSON.stringify(state))
                step++
                settingsBridge.setNotificationSoundVolume(0.85)
            } else if (step === 6) {
                assert(Math.abs(state.soundVolume - 0.85) < 0.01, "volume updated")
                settingsBridge.previewNotificationSound()
                step++
                previewWaitTimer.start()
            } else if (step === 7) {
                assert(state.customSoundPath === "" && state.customSoundName === "", "custom sound cleared")
                assert(state.previewCount === 1, "preview sound invoked")
                step++
                settingsBridge.setNotificationPreference("invalid", false)
            } else {
                assert(state.ready === undefined && settingsBridge.lastError.length > 0, "invalid reply releases page with error")
                console.log("NOTIFICATION_BRIDGE_PASS")
                Qt.quit()
            }
        }
    }
    Timer {
        id: previewWaitTimer
        interval: 250
        repeat: false
        onTriggered: settingsBridge.clearNotificationSound()
    }
    Component.onCompleted: settingsBridge.notificationSnapshot()
    Timer { running:true; interval:10000; onTriggered: { throw new Error("bridge timeout"); Qt.quit() } }
}
`);
const env = {...process.env, XDG_DATA_HOME:dataHome, QT_QPA_PLATFORM:"offscreen", QT_QUICK_BACKEND:"software", QT_FORCE_STDERR_LOGGING:"1", QT_LOGGING_RULES:"qml.debug=true;default.debug=true", KOS_SHELL_DIR:shellDir};
let child, launchError, log = "";
try {
    child = spawn(quickshell, ["-p", shellDir, "--no-color"], { env });
    child.on("error", error => { launchError = error; });
    child.stdout.on("data", data => { log += data; });
    child.stderr.on("data", data => { log += data; });
    const deadline = Date.now() + 5000;
    while (!launchError && !log.includes("Configuration Loaded") && Date.now() < deadline)
        await new Promise(resolve => setTimeout(resolve, 25));
    assert(!launchError, "Quickshell fixture failed to start: " + launchError + "\n" + log);
    assert(log.includes("Configuration Loaded"), log);
    const result = spawnSync(binary, [], {env, encoding:"utf8", timeout:12000});
    const output = (result.stdout || "") + (result.stderr || "");
    assert.equal(result.status, 0, output + "\n" + log);
    assert.match(output, /NOTIFICATION_BRIDGE_PASS/);
    assert.doesNotMatch(output, /ReferenceError|TypeError|Failed to load/);
    console.log("Notification settings bridge: snapshot, badges, app policy and invalid reply passed");
} finally {
    child?.kill("SIGTERM");
    rmSync(directory, { recursive:true, force:true });
}
