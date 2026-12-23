import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';

// Real SettingsBridge -> QProcess -> Quickshell IPC -> production StageModeService.
// Only the sidebar surface and KWin transport are mocked; all persisted state
// and effect requests stay inside this temporary session.
const binary = resolve(process.argv[2]);
const source = resolve(import.meta.dirname, '../../../../shell/desktop/modules/stage');
const scratch = mkdtempSync(join(tmpdir(), 'kos-settings-stage-'));
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const toolPath = spawnSync('bash', ['-c', 'command -v quickshell'], { encoding: 'utf8' }).stdout.trim();
assert.ok(toolPath);
const effectMock = `#!/usr/bin/env python3
import json, os, sys, time
p=os.environ['STAGE_TEST_STATE']; s=json.load(open(p))
a=sys.argv[1:]; cmd=os.path.basename(sys.argv[0]); rc=0; out=''
s['calls'].append([cmd]+a)
if cmd=='qdbus6':
    op=a[-2].split('.')[-1]; effect=a[-1]
    if op=='isEffectLoaded': out=str(s['loaded'][effect]).lower()
    elif op=='loadEffect':
        time.sleep(0.25)
        if s.get('failLoad')==effect: out='false'
        else: s['loaded'][effect]=True; out='true'
    elif op=='unloadEffect': s['loaded'][effect]=False
elif cmd=='kreadconfig6': out=s['config'].get(a[a.index('--key')+1], '__missing__')
else:
    key=a[a.index('--key')+1]
    if a[-1]=='--delete': s['config'].pop(key, None)
    else: s['config'][key]=a[-1]
json.dump(s, open(p,'w'))
if out: print(out)
sys.exit(rc)
`;

async function run(fail) {
    const directory = join(scratch, fail ? 'failed-effect' : 'show-hide');
    const shell = join(directory, 'shell');
    const module = join(shell, 'desktop/modules/stage');
    const bin = join(directory, 'bin');
    const runtime = join(directory, 'runtime');
    for (const path of [module, bin, runtime, join(directory, 'apps/settings'),
        join(shell, 'desktop/modules/common'), join(shell, 'desktop/modules/dock')])
        mkdirSync(path, { recursive: true, mode: 0o700 });
    for (const file of ['StageSidebar.qml', 'StageModeService.qml', 'stage-geometry.mjs', 'stage-effects.mjs'])
        copyFileSync(join(source, file), join(module, file));
    writeFileSync(join(module, 'qmldir'), `module qs.desktop.modules.stage
StageSidebar StageSidebar.qml
StageSidebarWindow StageSidebarWindow.qml
singleton StageModeService StageModeService.qml
singleton StageConfigService StageConfigService.qml
`);
    writeFileSync(join(module, 'StageSidebarWindow.qml'), `import QtQuick
QtObject { property var screen: null; property bool open: false; readonly property bool visible: open }
`);
    writeFileSync(join(module, 'StageConfigService.qml'), `pragma Singleton
import QtQuick
import Quickshell.Io
QtObject {
    id: root
    property string side: "left"
    property var jobs: []
    property var done: null
    property Process writer: Process {
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function(code) {
            const callback = root.done
            root.done = null
            if (callback) callback(code === 0)
            root.startNext()
        }
    }
    function startNext() {
        if (writer.running || !jobs.length) return
        const job = jobs.shift()
        done = job.done
        writer.command = job.argv
        writer.running = true
    }
    function enqueueBashChain(argv, callback) { jobs.push({argv, done:callback}); startNext() }
    function snapshotJson() { return JSON.stringify({revision:7, cardHeight:170}) }
    function set(key, value) { return snapshotJson() }
}
`);
    writeFileSync(join(shell, 'desktop/modules/common/qmldir'), 'module qs.desktop.modules.common\nsingleton ScreenLifecycle ScreenLifecycle.qml\n');
    writeFileSync(join(shell, 'desktop/modules/common/ScreenLifecycle.qml'), `pragma Singleton
import QtQuick
QtObject { property var activeScreen: null; property bool outputAvailable: false }
`);
    writeFileSync(join(shell, 'desktop/modules/dock/qmldir'), 'module qs.desktop.modules.dock\nsingleton WindowService WindowService.qml\n');
    writeFileSync(join(shell, 'desktop/modules/dock/WindowService.qml'), `pragma Singleton
import QtQuick
QtObject { property var records: [] }
`);
    writeFileSync(join(shell, 'shell.qml'), `import Quickshell
import qs.desktop.modules.stage
ShellRoot { StageSidebar {} }
`);
    const statePath = join(directory, 'effects.json');
    writeFileSync(statePath, JSON.stringify({ loaded:{stageanim13:false, kos_dock_window_animation:true},
        config:{}, calls:[], ...(fail ? { failLoad:'stageanim13' } : {}) }));
    for (const command of ['qdbus6', 'kwriteconfig6', 'kreadconfig6'])
        writeFileSync(join(bin, command), effectMock, { mode:0o755 });
    const argvLog = join(directory, 'ipc.jsonl');
    writeFileSync(join(bin, 'quickshell'), `#!/usr/bin/env python3
import json, os, sys
with open(os.environ['STAGE_TEST_IPC_LOG'], 'a') as log: log.write(json.dumps(sys.argv[1:])+'\\n')
os.execv(${JSON.stringify(toolPath)}, ['quickshell']+sys.argv[1:])
`, { mode:0o755 });
    writeFileSync(join(directory, 'apps/settings/main.qml'), `import QtQuick
Item {
    id: root
    property string phase: "config"
    Component.onCompleted: settingsBridge.stageConfigSnapshot()
    Connections {
        target: settingsBridge
        function onStageConfigChanged(config) {
            if (config.cardHeight !== 170) { console.log("BAD_CONFIG"); Qt.quit(); return }
            if (root.phase === "config") {
                root.phase = "enable"
                settingsBridge.stageSidebarSet(true)
            }
        }
        function onFgSchedSnapshotChanged(state) {
            console.log("STAGE_RESULT " + JSON.stringify({phase:root.phase,enabled:state.stageEnabled,error:settingsBridge.lastError}))
            if (root.phase === "enable") {
                if (${fail}) {
                    console.log(!state.stageEnabled && settingsBridge.lastError ? "STAGE_FAILED_SAFELY" : "BAD_FAILURE")
                    Qt.quit()
                } else if (state.stageEnabled) {
                    root.phase = "disable"
                    settingsBridge.stageSidebarSet(false)
                } else { console.log("BAD_ENABLE"); Qt.quit() }
            } else if (root.phase === "disable") {
                console.log(!state.stageEnabled && !settingsBridge.lastError ? "STAGE_SHOW_HIDE_PASS" : "BAD_DISABLE")
                Qt.quit()
            }
        }
    }
    Timer { interval:10000; running:true; onTriggered: { console.log("STAGE_TIMEOUT"); Qt.quit() } }
}
`);
    const env = { ...process.env, PATH:bin+':'+process.env.PATH, XDG_RUNTIME_DIR:runtime,
        XDG_CONFIG_HOME:join(directory, 'config'), XDG_CACHE_HOME:join(directory, 'cache'),
        XDG_STATE_HOME:join(directory, 'state'), KOS_SHELL_DIR:shell,
        QT_QPA_PLATFORM:'offscreen', QT_QUICK_BACKEND:'software', QSG_RHI_BACKEND:'software',
        QT_FORCE_STDERR_LOGGING:'1', STAGE_TEST_STATE:statePath, STAGE_TEST_IPC_LOG:argvLog };
    delete env.WAYLAND_DISPLAY;
    delete env.DISPLAY;
    delete env.DBUS_SESSION_BUS_ADDRESS;
    const quickshell = spawn(toolPath, ['-p', shell], { env });
    let shellLog = '';
    quickshell.stdout.on('data', chunk => shellLog += chunk);
    quickshell.stderr.on('data', chunk => shellLog += chunk);
    try {
        let ready = false;
        for (let i=0; i<50; i++) {
            await sleep(50);
            const snapshot = spawnSync(toolPath, ['-p',shell,'ipc','call','--','stage-sidebar','snapshot'],
                {env, encoding:'utf8', timeout:1000});
            if (snapshot.status === 0 && snapshot.stdout.includes('"enabled":false')) { ready=true; break }
        }
        assert.ok(ready, shellLog);
        const settings = spawn(binary, [], { env });
        let log = '';
        settings.stdout.on('data', chunk => log += chunk);
        settings.stderr.on('data', chunk => log += chunk);
        const code = await new Promise(resolve => settings.on('exit', resolve));
        assert.equal(code, 0, log);
        assert.ok(log.includes(fail ? 'STAGE_FAILED_SAFELY' : 'STAGE_SHOW_HIDE_PASS'), log+'\n'+shellLog);
        assert.ok(!log.includes('BAD_CONFIG'), log);
        const calls = readFileSync(argvLog, 'utf8').trim().split('\n').map(JSON.parse);
        assert.ok(calls.some(a => a.slice(-3).join(' ') === '-- stage-sidebar show'), JSON.stringify(calls));
        if (!fail) assert.ok(calls.some(a => a.slice(-3).join(' ') === '-- stage-sidebar hide'));
        assert.ok(calls.filter(a => a.at(-1) === 'snapshot').length >= 2, 'must confirm delayed effect completion');
        if (!fail) {
            const ipc = (...args) => {
                const reply = spawnSync(toolPath, ['-p',shell,'ipc','call','--','stage-sidebar',...args],
                    {env, encoding:'utf8', timeout:1000});
                assert.equal(reply.status, 0, reply.stderr);
                return JSON.parse(reply.stdout);
            };
            for (const enabled of [true, false]) {
                let state = ipc('setEnabled', String(enabled));
                for (let i=0; state.pending && i<30; i++) {
                    await sleep(50);
                    state = ipc('snapshot');
                }
                assert.equal(state.pending, false);
                assert.equal(state.enabled, enabled);
            }
        }
        const state = JSON.parse(readFileSync(statePath, 'utf8'));
        assert.equal(state.loaded.stageanim13, false);
        assert.equal(state.loaded.kos_dock_window_animation, true);
        if (!fail) assert.equal(readFileSync(join(directory, 'config/fg-sched/stage-mode'), 'utf8'), '0');
    } finally {
        quickshell.kill('SIGTERM');
        await new Promise(resolve => { if (quickshell.exitCode !== null) resolve(); else quickshell.on('exit', resolve) });
    }
}

try {
    await run(false);
    await run(true);
    console.log('stage settings bridge: real Qt show/hide, asynchronous confirmation and failed-effect rollback passed');
} finally { rmSync(scratch, {recursive:true, force:true}) }
