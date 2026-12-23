import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
const shell = fileURLToPath(new URL('../../../', import.meta.url));
const fixture = mkdtempSync(join(tmpdir(),'kos-widget-config-'));
try {
    for (const name of ['desktop','Kos']) symlinkSync(join(shell,name),join(fixture,name),'dir');
    for (const name of ['config','state','runtime']) mkdirSync(join(fixture,name),{mode:0o700});
    writeFileSync(join(fixture,'shell.qml'),`import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.deskcenter
import "desktop/modules/deskcenter/WidgetLayout.mjs" as Layout
Scope {
    function check(value, message) { if (!value) throw new Error("CONFIG_FAIL " + message) }
    Timer { interval: 200; running: true; onTriggered: {
        try {
            const service = DeskCenterConfigService
            const grid = Layout.gridMetrics(296.6, 0.5, 1080, 1920, {left:20,right:20,top:56,bottom:96}, 10)
            const placed = Layout.packWidgets([{id:"clock",columns:1,rows:1,priority:100},
                {id:"weather",columns:4,rows:4,priority:90},
                {id:"system",columns:4,rows:4,priority:80}], grid.columns,grid.rows,
                {system:{x:1,y:1}})
            check(placed.length === 3 && placed[0].id === "clock", "actual Qt JS layout engine")
            if (Quickshell.env("TEST_STAGE") === "create") {
                check(service.widgetScale === 0.5, "default 50%")
                service.configureReferenceGrid({name:"DP-1",width:3072})
                service.configureReferenceGrid({name:"HDMI-A-1",width:1080})
                check(service.referenceOutput === "DP-1" && service.referenceCellSize === 296.6, "hotplug reference")
                service.setSize("calendar", "small")
                check(service.sizeFor("calendar", "DP-1") === "small", "legacy global size")
                service.setSize("weather", "small", "HDMI-A-1")
                service.toggleExpanded("weather", "HDMI-A-1")
                check(service.isExpanded("weather","HDMI-A-1"), "expanded")
                check(service.sizeFor("weather","DP-1") === "medium", "independent size")
                service.toggleExpanded("weather", "HDMI-A-1")
                check(service.sizeFor("weather","HDMI-A-1") === "small", "collapse restores summary size")
                service.toggleExpanded("weather", "HDMI-A-1")
                service.setWidgetVisible("system",false,"DP-1")
                check(service.isWidgetVisible("system","HDMI-A-1"), "independent visibility")
                service.moveWidget("system",0,"HDMI-A-1")
                check(service.orderedIds("HDMI-A-1")[0] === "system", "local order")
                check(service.orderedIds("DP-1")[0] === "clock", "global order preserved")
                service.setPosition("system",2,4,5,11,"HDMI-A-1")
                const snapshot = JSON.stringify(service.snapshot().profiles)
                service.registerOutputLayout("HDMI-A-1",{width:1080,height:1920})
                service.unregisterOutputLayout("HDMI-A-1")
                check(JSON.stringify(service.snapshot().profiles) === snapshot, "runtime hotplug does not rewrite profile")
                service.setWidgetScale(0.75)
                service.setWidgetScale(0.5)
                service.setWidgetScale(0.75)
            } else {
                check(service.widgetScale === 0.75, "scale survives restart")
                check(service.referenceOutput === "DP-1" && service.referenceCellSize === 296.6, "reference survives restart")
                check(service.sizeFor("calendar","DP-1") === "small", "global legacy size survives")
                check(service.isExpanded("weather","HDMI-A-1"), "expanded per-screen state survives")
                check(service.sizeFor("weather","DP-1") === "medium", "other screen stays medium")
                check(!service.isWidgetVisible("system","DP-1"), "per-screen hidden survives")
                check(service.isWidgetVisible("system","HDMI-A-1"), "other screen visible")
                check(service.orderedIds("HDMI-A-1")[0] === "system", "local order survives")
                check(service.positionsFor("HDMI-A-1").system.x === 1, "normalized position survives")
            }
            console.log("WIDGET_CONFIG_PASS " + Quickshell.env("TEST_STAGE"))
            // The create fixture is terminated by the parent immediately after
            // this marker, exercising systemd-style SIGTERM without Qt.quit().
            if (Quickshell.env("TEST_STAGE") !== "create") Qt.quit()
        } catch (error) { console.error(error); Qt.exit(1) }
    } }
}`);
    for (const stage of ['create','reload']) {
        const {output, code, signal} = await new Promise((resolve,reject) => {
            const child = spawn('quickshell',['--path',fixture,'--no-color'],{
                env:{...process.env,TEST_STAGE:stage,QT_QPA_PLATFORM:'offscreen',QT_QUICK_BACKEND:'software',
                    XDG_CONFIG_HOME:join(fixture,'config'),XDG_STATE_HOME:join(fixture,'state'),XDG_RUNTIME_DIR:join(fixture,'runtime'),
                    KOS_PLATFORM_SOCKET:join(fixture,'absent-platform.sock'),KOS_DATA_SOCKET:join(fixture,'absent-data.sock')}});
            let output = '', terminated = false;
            const timer = setTimeout(() => {child.kill('SIGKILL');reject(new Error(output || 'Config fixture timed out'));},10000);
            function receive(data) {
                output += data.toString();
                if (stage === 'create' && output.includes('WIDGET_CONFIG_PASS create') && !terminated) {
                    terminated = true;
                    child.kill('SIGTERM');
                }
            }
            child.stdout.on('data',receive);
            child.stderr.on('data',receive);
            child.on('error',error => {clearTimeout(timer);reject(error);});
            child.on('close',(code,signal) => {clearTimeout(timer);resolve({output,code,signal});});
        });
        assert.ok(code === 0 || stage === 'create' && signal === 'SIGTERM',output);
        assert.doesNotMatch(output,/CONFIG_FAIL|ReferenceError|TypeError|Binding loop|Cannot assign|Unable to assign|is not a type/);
        assert.match(output,/WIDGET_CONFIG_PASS/);
        console.log(output.split('\n').filter(line=>line.includes('WIDGET_CONFIG_PASS')).join('\n'));
    }
} finally { rmSync(fixture,{recursive:true,force:true}); }
