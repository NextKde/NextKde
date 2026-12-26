// Drives the real settings bridge against a stand-in tools/kosctl: what a failed
// rebuild leaves on the page, and what cancelling or closing the window stops.
import assert from 'node:assert/strict';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';

const binary = resolve(process.argv[2]);
const directory = mkdtempSync(join(tmpdir(), 'kos-kwin-rebuild-'));
const write = (path, text, mode) => {
    writeFileSync(join(directory, path), text);
    if (mode) chmodSync(join(directory, path), mode);
};
// A zombie nobody has reaped yet counts as gone.
function alive(pid) {
    try { return !/^\d+ \(.*\) [ZX]/s.test(readFileSync(`/proc/${pid}/stat`, 'utf8')); }
    catch { return false; }
}
function rebuild(script, whenStarted = '') {
    rmSync(join(directory, 'compiler.pid'), {force: true});
    write('tools/kosctl', `#!/usr/bin/env bash\nset -eu\n[[ $1 == kwin-rebuild ]]\n${script}`, 0o755);
    write('apps/settings/main.qml', `import QtQuick
Item {
    id: probe
    property bool acted: false
    Connections {
        target: settingsBridge
        function onKwinRebuildLogChanged() {
            if (probe.acted || settingsBridge.kwinRebuildLog.indexOf("started") < 0) return
            probe.acted = true
            ${whenStarted}
        }
        function onKwinRebuildRunningChanged() {
            if (settingsBridge.kwinRebuildRunning) return
            console.log("RESULT " + JSON.stringify({summary: settingsBridge.kwinRebuildSummary,
                failed: settingsBridge.kwinRebuildFailed, log: settingsBridge.kwinRebuildLog}))
            Qt.quit()
        }
    }
    Component.onCompleted: settingsBridge.rebuildKwinPlugins()
    Timer { interval: 8000; running: true; onTriggered: { console.log("REBUILD_TIMEOUT"); Qt.quit() } }
}`);
    const run = spawnSync(binary, [], {encoding: 'utf8', timeout: 25000,
        env: {...process.env, PATH: `${join(directory, 'bin')}:${process.env.PATH}`,
            QT_FORCE_STDERR_LOGGING: '1', QT_QPA_PLATFORM: 'offscreen', QT_QUICK_BACKEND: 'software',
            KOS_SHELL_DIR: join(directory, 'shell'), XDG_DATA_HOME: join(directory, 'data'),
            XDG_CONFIG_HOME: join(directory, 'config'), XDG_CACHE_HOME: join(directory, 'cache')}});
    assert.equal(run.status, 0, run.stderr);
    assert.doesNotMatch(run.stderr, /REBUILD_TIMEOUT/, run.stderr);
    const match = run.stderr.match(/RESULT (\{.*\})/);
    return match ? JSON.parse(match[1]) : null;
}
const compiler = 'sleep 60 & echo $! > compiler.pid; echo started; wait';
const compilerPid = () => {
    assert.ok(existsSync(join(directory, 'compiler.pid')), 'the stand-in compiler ran');
    return Number(readFileSync(join(directory, 'compiler.pid'), 'utf8'));
};

try {
    for (const path of ['bin', 'shell', 'tools', 'apps/settings'])
        mkdirSync(join(directory, path), {recursive: true});
    write('shell/shell.qml', 'import QtQuick\nItem {}');
    write('bin/kdialog', '#!/bin/sh\nexit 1\n', 0o755);

    const failed = rebuild('echo "KWin headers are missing" >&2; exit 3');
    assert.equal(failed.summary, 'Rebuild failed. The log shows why.');
    assert.equal(failed.failed, true);
    assert.match(failed.log, /KWin headers are missing/);

    const done = rebuild('echo installed');
    assert.match(done.summary, /^KWin plugins rebuilt\./);
    assert.equal(done.failed, false);

    const cancelled = rebuild(compiler, 'settingsBridge.cancelKwinRebuild()');
    assert.equal(cancelled.summary, 'Rebuild cancelled.');
    assert.equal(cancelled.failed, false);
    assert.equal(alive(compilerPid()), false, 'cancelling stops what kosctl started');

    // kosctl holds off the signal while it replaces the installed plugins.
    const late = rebuild(`trap '' TERM; echo started; sleep 1; echo installed`,
        'settingsBridge.cancelKwinRebuild()');
    assert.match(late.summary, /^KWin plugins rebuilt\./, 'a finished installation is not "cancelled"');
    assert.match(late.log, /installed/);

    assert.equal(rebuild(compiler, 'Qt.quit()'), null);
    assert.equal(alive(compilerPid()), false, 'closing the window stops the rebuild');
    rebuild(`trap '' TERM; echo started; sleep 1; touch installed`, 'Qt.quit()');
    assert.ok(existsSync(join(directory, 'installed')), 'closing the window lets the installation finish');
    console.log('kwin rebuild bridge: failure log, cancel, late cancel and closing the window passed');
} finally { rmSync(directory, {recursive: true, force: true}); }
