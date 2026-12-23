import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawn } from 'node:child_process';
import { resolveOutput } from './ControlCenterRouting.mjs';

const screens = [{name:'DP-1',x:0,y:0,width:3072,height:1728},
    {name:'HDMI-A-1',x:3072,y:0,width:1080,height:1920}];
const records = [{windowId:'active',screenName:'HDMI-A-1'}];
assert.deepEqual(resolveOutput(screens,records,'active',{x:20,y:20},'DP-1'),
    {outputName:'HDMI-A-1',source:'active-window'});
assert.deepEqual(resolveOutput(screens,[],'',{x:3080,y:100},'DP-1'),
    {outputName:'HDMI-A-1',source:'pointer'});
assert.deepEqual(resolveOutput(screens,[],'',null,'DP-1'),{outputName:'DP-1',source:'primary'});
assert.equal(resolveOutput(screens,records,'active',null,'DP-1','missing').outputName,'');
assert.equal(resolveOutput(screens,records,'active',null,'DP-1','DP-1').source,'explicit');
assert.equal(resolveOutput(screens.slice(0,1),records,'active',null,'DP-1').outputName,'DP-1');
assert.equal(resolveOutput([],records,'active',null,'DP-1').source,'none');
assert.equal(resolveOutput([{name:'left',x:-1080,y:-50,width:1080,height:1920}],[], '',
    {x:-1,y:0},'').outputName,'left');

const directory = mkdtempSync(join(tmpdir(),'kos-control-route-'));
const shell = join(directory,'shell');
const bar = join(shell,'desktop/modules/bar');
for (const path of [bar,join(shell,'desktop/modules/common'),join(shell,'desktop/modules/dock'),
    join(shell,'desktop/modules/platform'),join(directory,'runtime')]) mkdirSync(path,{recursive:true,mode:0o700});
for (const file of ['ControlCenterService.qml','ControlCenterRouting.mjs'])
    copyFileSync(join(import.meta.dirname,file),join(bar,file));
writeFileSync(join(bar,'qmldir'),'module qs.desktop.modules.bar\nsingleton ControlCenterService ControlCenterService.qml\n');
writeFileSync(join(shell,'desktop/modules/common/qmldir'),'module qs.desktop.modules.common\nsingleton ScreenLifecycle ScreenLifecycle.qml\n');
writeFileSync(join(shell,'desktop/modules/common/ScreenLifecycle.qml'),`pragma Singleton
import QtQuick
QtObject {
    property var activeScreen: ({name:"DP-1",x:0,y:0,width:3072,height:1728})
    property var usableScreens: [activeScreen,{name:"HDMI-A-1",x:3072,y:0,width:1080,height:1920}]
}
`);
writeFileSync(join(shell,'desktop/modules/dock/qmldir'),'module qs.desktop.modules.dock\nsingleton WindowService WindowService.qml\n');
writeFileSync(join(shell,'desktop/modules/dock/WindowService.qml'),`pragma Singleton
import QtQuick
QtObject {
    property var records: [{windowId:"application",screenName:"HDMI-A-1"}]
    property string activeWindowId: "application"
    signal globalPointerPressed(real x, real y, int button, real timestamp)
}
`);
writeFileSync(join(shell,'desktop/modules/platform/qmldir'),'module qs.desktop.modules.platform\nsingleton PlatformClient PlatformClient.qml\n');
writeFileSync(join(shell,'desktop/modules/platform/PlatformClient.qml'),`pragma Singleton
import QtQuick
QtObject {
    property var socket: ({connected:false})
    signal transportChanged(bool connected)
    function request(operation, params, callback) { if(callback) callback({ok:false}) }
}
`);
writeFileSync(join(shell,'shell.qml'),`import QtQuick
import Quickshell
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
ShellRoot {
    component Host: QtObject {
        property string outputName: ""
        property bool handlesGlobalShortcut: true
        property int toggles: 0
        property bool open: false
        property bool queued: false
        function toggleControlCenterFromShortcut() { toggles++; if(queued) { queued=false; open=false } else open=!open }
        function closeControlCenter() { open=false; queued=false }
        function controlCenterState() { return {outputName,open,queued,visible:open,eligible:handlesGlobalShortcut} }
    }
    Host { id: primary; outputName:"DP-1" }
    Host { id: secondary; outputName:"HDMI-A-1" }
    Host { id: duplicate; outputName:"HDMI-A-1" }
    Host { id: dock; outputName:"HDMI-A-1" }
    function check(condition, description) { if(!condition) throw Error(description) }
    Component.onCompleted: Qt.callLater(function() {
        try {
            ControlCenterService.registerPopupHost(primary)
            ControlCenterService.registerPopupHost(secondary)
            ControlCenterService.registerPopupHost(duplicate)
            check(ControlCenterService.requestToggle(""),"active secondary accepted")
            check(secondary.open && secondary.toggles===1 && primary.toggles===0 && duplicate.toggles===0,"one secondary handler only")
            check(ControlCenterService.lastToggleRequest.source==="active-window","active route")
            WindowService.records=[]; WindowService.activeWindowId=""
            WindowService.globalPointerPressed(100,100,1,0)
            ControlCenterService.requestToggle("")
            check(!secondary.open && secondary.toggles===2 && primary.toggles===0,"second shortcut closes secondary after focus loss despite primary pointer")
            check(ControlCenterService.lastToggleRequest.source==="current-control-center","current popup owns second toggle")
            WindowService.globalPointerPressed(3200,100,1,0)
            ControlCenterService.requestToggle("")
            check(secondary.open && ControlCenterService.lastToggleRequest.source==="pointer","pointer secondary fallback")
            ControlCenterService.requestToggle("DP-1")
            check(primary.open && !secondary.open,"explicit primary closes other output")
            check(!ControlCenterService.requestToggle("missing") && primary.open,"invalid output cannot open primary")
            primary.handlesGlobalShortcut=false; secondary.handlesGlobalShortcut=false
            duplicate.handlesGlobalShortcut=false
            ControlCenterService.registerPopupHost(dock)
            WindowService.records=[{windowId:"application",screenName:"HDMI-A-1"}]
            WindowService.activeWindowId="application"
            ControlCenterService.requestToggle("")
            check(dock.open && dock.toggles===1 && secondary.toggles===3,"integrated dock owns exactly one handler")
            ScreenLifecycle.usableScreens=[{name:"DP-1",x:0,y:0,width:3072,height:1728}]
            check(!ControlCenterService.requestToggle("HDMI-A-1"),"hot-unplug explicit output rejected")
            primary.handlesGlobalShortcut=true
            ControlCenterService.requestToggle("")
            check(primary.open && !dock.open && ControlCenterService.lastToggleRequest.source==="primary","new screen wrappers fall back by connector name")
            ControlCenterService.closeControlCenters()
            check(!primary.open && !secondary.open && !dock.open,"all panels close")
            primary.queued=true
            WindowService.globalPointerPressed(3200,100,1,0)
            ControlCenterService.requestToggle("")
            check(!primary.queued && !primary.open,"second shortcut cancels pending popup")
            check(ControlCenterService.lastToggleRequest.source==="current-control-center","pending popup owns second toggle")
            ControlCenterService.unregisterPopupHost(duplicate)
            check(JSON.parse(ControlCenterService.popupSnapshotJson()).panels.length===3,"diagnostic registration cleaned")
            console.log("CONTROL_ROUTE_PASS " + ControlCenterService.popupSnapshotJson())
        } catch(error) { console.log("CONTROL_ROUTE_FAIL " + error) }
    })
}
`);

let log='';
let child;
try {
    const env={...process.env,QT_QPA_PLATFORM:'offscreen',QT_QUICK_BACKEND:'software',
        QSG_RHI_BACKEND:'software',QT_FORCE_STDERR_LOGGING:'1',XDG_RUNTIME_DIR:join(directory,'runtime'),
        XDG_CONFIG_HOME:join(directory,'config'),XDG_CACHE_HOME:join(directory,'cache'),
        XDG_STATE_HOME:join(directory,'state')};
    delete env.WAYLAND_DISPLAY; delete env.DISPLAY; delete env.DBUS_SESSION_BUS_ADDRESS;
    child=spawn('quickshell',['-p',shell],{env});
    const result=await new Promise(resolve=>{
        const timer=setTimeout(()=>resolve(false),5000);
        const collect=chunk=>{
            log+=chunk;
            if(log.includes('CONTROL_ROUTE_PASS')||log.includes('CONTROL_ROUTE_FAIL')) {
                clearTimeout(timer); resolve(log.includes('CONTROL_ROUTE_PASS'));
            }
        };
        child.stdout.on('data',collect); child.stderr.on('data',collect);
        child.on('exit',()=>{clearTimeout(timer);resolve(false)});
    });
    assert.ok(result,log);
    console.log('control center routing: geometry cases and real Qt dual-output/duplicate-host/dock/hotplug regression passed');
} finally {
    if(child && child.exitCode===null) {
        child.kill('SIGTERM');
        await new Promise(resolve=>child.on('exit',resolve));
    }
    rmSync(directory,{recursive:true,force:true});
}
