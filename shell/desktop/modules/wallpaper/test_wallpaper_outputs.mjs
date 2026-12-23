import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
const shell=fileURLToPath(new URL('../../../',import.meta.url));
const fixture=mkdtempSync(join(tmpdir(),'kos-wallpaper-outputs-'));
try {
    for (const name of ['desktop','Kos']) symlinkSync(join(shell,name),join(fixture,name),'dir');
    for (const name of ['config','state','runtime']) mkdirSync(join(fixture,name),{mode:0o700});
    writeFileSync(join(fixture,'shell.qml'),`import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.wallpaper
import qs.desktop.modules.deskcenter
Scope {
    property Component imageTypeCheck: Component { WallpaperImageLayer {} }
    property Component themeTypeCheck: Component { ThemeWallpaperLayer {} }
    Item {
        width: 300; height: 200
        DepthWallpaperLayer {
            id: mainDepth
            configuredOutput: "DP-1"
            property int syncCalls: 0
            function syncMeshRenderer() { syncCalls++ }
        }
        DepthWallpaperLayer {
            id: sideDepth
            configuredOutput: "HDMI-A-1"
            property int syncCalls: 0
            function syncMeshRenderer() { syncCalls++ }
        }
    }
    SpatialWallpaperState {
        id: activationFixture
        outputName: "DP-1"
        initialized: true
        // Simulate only the external worker transport; execute the actual
        // prepare/generation/commit bindings and methods in Qt.
        function requestDepthIfNeeded() {
            requestedPath = imagePath
            requestInFlight = true
        }
    }
    Timer {
        interval: 800
        running: Quickshell.env("TEST_STAGE") === "create"
        onTriggered: {
            try {
                check(activationFixture.enabled && activationFixture.prepared && activationFixture.ready,
                    "prepared assets survive queued enable bindings and timers")
                console.log("SPATIAL_ACTIVATION_RETAINED_PASS")
            } catch (error) {console.error(error);Qt.exit(1)}
        }
    }
    function check(value,message) { if (!value) throw new Error("OUTPUT_FAIL "+message) }
    Timer { interval:300; running:true; onTriggered: {
        try {
            const first={name:"DP-1",x:0,y:0,width:3072,height:1728}
            const second={name:"HDMI-A-1",x:-1080,y:0,width:1080,height:1920}
            ScreenLifecycle.activeScreen=first
            ScreenLifecycle.usableScreens=[first,second]
            ScreenLifecycle.outputAvailable=true
            const main=WallpaperService.stateFor("DP-1")
            const side=WallpaperService.stateFor("HDMI-A-1")
            const mainPreview=WallpaperPreviewService.stateFor("DP-1")
            const sidePreview=WallpaperPreviewService.stateFor("HDMI-A-1")
            const mainSpatial=SpatialWallpaperService.stateFor("DP-1")
            const sideSpatial=SpatialWallpaperService.stateFor("HDMI-A-1")
            if (Quickshell.env("TEST_STAGE") === "create") {
                main.chooseImage("/fixture-main.png",true)
                const mainBefore = mainDepth.syncCalls
                const sideBefore = sideDepth.syncCalls
                side.chooseImage("/fixture-side.png",true)
                check(sideDepth.syncCalls > sideBefore, "side renderer listens to its own spatial state")
                check(mainDepth.syncCalls === mainBefore, "side renderer update leaves main renderer untouched")
                main.setFitMode("crop")
                side.setFitMode("fit")
                main.setTransition("left")
                side.setTransition("fade")
                side.setSlideshow(true,15,JSON.stringify(["/fixture-side.png","/fixture-side-next.png"]),"")
                main.setSpatialEnabled(false)
                AppearanceConfigService.spatialServiceEnabled = true
                check(activationFixture.prepareForEnable(), "spatial preparation starts")
                activationFixture.generationFinished("/fixture-main.png", "/fixture-depth.png",
                    "/fixture-background.png", "/fixture-matte.png", "/fixture-influence.png")
                check(activationFixture.prepared && activationFixture.ready, "generated assets ready before presentation")
                activationFixture.presentationReady()
                check(activationFixture.enabled && activationFixture.prepared && activationFixture.ready,
                    "activation commit retains prepared/ready depth assets")
                check(activationFixture.depthPath === "/fixture-depth.png"
                    && activationFixture.backgroundPath === "/fixture-background.png"
                    && activationFixture.mattePath === "/fixture-matte.png"
                    && activationFixture.influencePath === "/fixture-influence.png",
                    "activation preserves all generated textures")
                side.setSpatialEnabled(false)
                check(main.wallpaperUrl.toString()==="/fixture-main.png","main image independent")
                check(side.wallpaperUrl.toString()==="/fixture-side.png","side image independent")
                side.advanceSlideshow()
                check(side.wallpaperUrl.toString()==="/fixture-side-next.png","side slideshow advances")
                check(main.wallpaperUrl.toString()==="/fixture-main.png","side slideshow leaves main")
                check(sidePreview.beginSession("/preview-side.png",JSON.stringify({mode:"image",images:["/preview-side.png"]})),"side preview begin")
                check(!mainPreview.active && sidePreview.active,"preview only selected output")
                sidePreview.imageReady("/preview-side.png","HDMI-A-1")
                check(!sidePreview.pending && sidePreview.presented,"side preview needs only side ready")
                sidePreview.finish(false)
                check(side.wallpaperUrl.toString()==="/fixture-side-next.png","cancel restores side")
                check(sidePreview.beginSession("/apply-side.png",JSON.stringify({mode:"image",images:["/apply-side.png"]})),"second preview")
                sidePreview.imageReady("/apply-side.png","HDMI-A-1")
                sidePreview.finish(true)
                check(side.wallpaperUrl.toString()==="/apply-side.png","apply only side")
                check(main.wallpaperUrl.toString()==="/fixture-main.png","side apply leaves main")
                side.chooseTheme("starfield")
                check(side.mode==="theme" && main.mode==="image","theme selection independent")
                main.reportImageReady("DP-1","/fixture-main.png")
                main.reportTransitionSettled("DP-1","/fixture-main.png")
                check(main.allOutputsReady() && main.allOutputsSettled(),"proxy readiness independent")
                const epoch=sideSpatial.requestEpoch
                mainSpatial.cancelPreparation()
                check(sideSpatial.requestEpoch===epoch,"spatial cancel does not invalidate side")
                ScreenLifecycle.usableScreens=[first]
                check(!sidePreview.available,"unplugged side preview unavailable")
                check(side.mode==="theme" && side.fitMode==="fit","hotplug preserves side profile")
            } else {
                check(main.wallpaperUrl.toString()==="/fixture-main.png","main image survives restart")
                check(main.fitMode==="crop" && main.transition==="left","main presentation survives")
                check(side.mode==="theme" && side.themeId==="starfield","side theme survives restart")
                check(side.fitMode==="fit" && side.transition==="fade","side presentation survives")
                check(main.config.spatialEnabled && !side.config.spatialEnabled,"spatial flags isolated and persisted")
                check(!mainPreview.active && !sidePreview.active,"preview drafts never persist")
            }
            console.log("WALLPAPER_OUTPUTS_PASS "+Quickshell.env("TEST_STAGE"))
            if (Quickshell.env("TEST_STAGE") !== "create") Qt.quit()
        } catch(error) {console.error(error);Qt.exit(1)}
    } }
}`);
    for (const stage of ['create','reload']) {
        const result=spawnSync('quickshell',['--path',fixture,'--no-color'],{encoding:'utf8',timeout:stage==='create'?1200:12000,killSignal:'SIGTERM',
            env:{...process.env,TEST_STAGE:stage,QT_QPA_PLATFORM:'offscreen',QT_QUICK_BACKEND:'software',
                XDG_CONFIG_HOME:join(fixture,'config'),XDG_STATE_HOME:join(fixture,'state'),XDG_RUNTIME_DIR:join(fixture,'runtime'),
                KOS_PLATFORM_SOCKET:join(fixture,'absent-platform.sock'),KOS_DATA_SOCKET:join(fixture,'absent-data.sock')}});
        const output=(result.stdout||'')+(result.stderr||'');
        if (stage === 'create') assert.equal(result.signal,'SIGTERM',output);
        else assert.equal(result.status,0,output);
        assert.doesNotMatch(output,/OUTPUT_FAIL|ReferenceError|TypeError|Binding loop|Cannot assign|Unable to assign|is not a type/);
        assert.match(output,/WALLPAPER_OUTPUTS_PASS/);
        if (stage === "create") assert.match(output,/SPATIAL_ACTIVATION_RETAINED_PASS/);
        console.log(output.split('\n').filter(line=>line.includes('WALLPAPER_OUTPUTS_PASS')).join('\n'));
    }
} finally {rmSync(fixture,{recursive:true,force:true});}
