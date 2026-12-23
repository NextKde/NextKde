#!/usr/bin/env python3
"""Exercise the real launcher controller, service and QS IPC with mock outputs.

The window is a nonvisual test object: no live shell, compositor or bus is used.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time


def main():
    source = Path(__file__).resolve().parent
    binary = shutil.which("quickshell") or shutil.which("qs")
    if not binary:
        raise RuntimeError("Quickshell is required")
    with tempfile.TemporaryDirectory(prefix="kos-launcher-route-") as temporary:
        directory = Path(temporary)
        shell = directory / "shell"
        modules = shell / "desktop/modules"
        launcher = modules / "applauncher"
        for name in ("applauncher", "common", "dock", "bar"):
            (modules / name).mkdir(parents=True)
        runtime = directory / "runtime"
        runtime.mkdir(mode=0o700)
        for filename in ("AppLauncher.qml", "AppLauncherService.qml"):
            shutil.copy2(source / filename, launcher / filename)
        shutil.copy2(source.parent / "bar/ControlCenterRouting.mjs",
                     modules / "bar/ControlCenterRouting.mjs")
        (launcher / "qmldir").write_text(
            "module qs.desktop.modules.applauncher\n"
            "AppLauncher AppLauncher.qml\nAppLauncherWindow AppLauncherWindow.qml\n"
            "singleton AppLauncherService AppLauncherService.qml\n"
            "singleton AppLauncherConfigService AppLauncherConfigService.qml\n")
        (launcher / "AppLauncherConfigService.qml").write_text("""pragma Singleton
import QtQuick
QtObject { property var appOverrides: ({}) }
""")
        (launcher / "AppLauncherWindow.qml").write_text("""import QtQuick
QtObject {
    property var screen: null
    property bool outputAvailable: false
    property bool open: false
    property bool visible: outputAvailable
    property bool panelVisible: open && outputAvailable
    property real width: screen?.width ?? 0
    property real height: screen?.height ?? 0
    property real launcherWidth: 700
    property real launcherHeight: 500
}
""")
        (modules / "common/qmldir").write_text(
            "module qs.desktop.modules.common\n"
            "singleton ScreenLifecycle ScreenLifecycle.qml\n")
        (modules / "common/ScreenLifecycle.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property var activeScreen: ({name:"DP-1",x:0,y:0,width:3072,height:1728})
    property var usableScreens: [activeScreen,{name:"HDMI-A-1",x:3072,y:0,width:1080,height:1920}]
    property bool outputAvailable: true
    function restore() {
        activeScreen={name:"DP-1",x:0,y:0,width:3072,height:1728}
        usableScreens=[activeScreen,{name:"HDMI-A-1",x:3072,y:0,width:1080,height:1920}]
        outputAvailable=true
    }
}
""")
        (modules / "dock/qmldir").write_text(
            "module qs.desktop.modules.dock\n"
            "singleton WindowService WindowService.qml\n")
        (modules / "dock/WindowService.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property var records: [{windowId:"application",screenName:"HDMI-A-1"}]
    property string activeWindowId: "application"
    signal globalPointerPressed(real x, real y, int button, real timestamp)
}
""")
        (shell / "shell.qml").write_text("""import QtQuick
import Quickshell
import Quickshell.Io
import qs.desktop.modules.applauncher
import qs.desktop.modules.common
import qs.desktop.modules.dock
ShellRoot {
    AppLauncher { id: launcher }
    IpcHandler {
        target: "launcher-test"
        function clearFocus(): void { WindowService.records=[]; WindowService.activeWindowId="" }
        function pointerAt(x: int, y: int): void { WindowService.globalPointerPressed(x,y,1,0) }
        function activeOn(name: string): void {
            WindowService.records=[{windowId:"application",screenName:name}]
            WindowService.activeWindowId="application"
        }
        function primaryOnly(): void { ScreenLifecycle.usableScreens=[ScreenLifecycle.activeScreen] }
        function noOutputs(): void {
            ScreenLifecycle.usableScreens=[]; ScreenLifecycle.activeScreen=null
            ScreenLifecycle.outputAvailable=false
        }
        function restoreOutputs(): void { ScreenLifecycle.restore() }
        function dockToggle(name: string): void { AppLauncherService.toggleOn(name) }
    }
    Component.onCompleted: Qt.callLater(function() {
        AppLauncherService.setDockPresentation(900,70,"bottom","#101010","#ffffff",
            "#ffffff","#ffffff",36,"DP-1",true)
        AppLauncherService.setDockPresentation(620,65,"left","#202020","#ffffff",
            "#ffffff","#ffffff",36,"HDMI-A-1",false)
        console.log("LAUNCHER_ROUTING_READY")
    })
}
""")
        env = dict(os.environ)
        for variable in ("WAYLAND_DISPLAY", "DISPLAY", "DBUS_SESSION_BUS_ADDRESS",
                         "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QML_IMPORT_PATH"):
            env.pop(variable, None)
        env.update(QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                   QSG_RHI_BACKEND="software", QT_FORCE_STDERR_LOGGING="1",
                   XDG_RUNTIME_DIR=str(runtime))
        for kind in ("CONFIG", "STATE", "CACHE", "DATA"):
            env[f"XDG_{kind}_HOME"] = str(directory / kind.lower())
        log_path = directory / "quickshell.log"
        with log_path.open("w") as log:
            child = subprocess.Popen([binary, "-p", str(shell)], env=env,
                                     stdout=log, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 6
                while "LAUNCHER_ROUTING_READY" not in log_path.read_text():
                    if child.poll() is not None or time.monotonic() > deadline:
                        raise AssertionError(log_path.read_text())
                    time.sleep(0.03)

                def call(method, *args, target="applauncher"):
                    result = subprocess.run(
                        [binary, "-p", str(shell), "ipc", "call", "--", target, method,
                         *map(str, args)], env=env, capture_output=True, text=True, timeout=5)
                    assert result.returncode == 0, result.stderr + result.stdout
                    return result.stdout.strip()

                def state():
                    return json.loads(call("snapshot"))

                def test(method, *args):
                    call(method, *args, target="launcher-test")

                test("pointerAt", 50, 50)
                call("toggle")
                current = state()
                assert current["open"] and current["mapped"]
                assert current["outputName"] == "HDMI-A-1"
                assert current["request"]["source"] == "active-window"
                assert current["geometry"]["outputWidth"] == 1080
                test("clearFocus")
                call("show")
                assert state()["open"] and state()["outputName"] == "HDMI-A-1", \
                    "repeated show must retain its output when launcher takes focus"
                call("toggle")
                assert not state()["open"]
                assert state()["request"]["source"] == "current-launcher"
                call("show")
                assert state()["open"] and state()["outputName"] == "DP-1"
                call("show")
                assert state()["open"], "show must be idempotent"
                call("hide")
                test("pointerAt", 3200, 100)
                call("show")
                assert state()["outputName"] == "HDMI-A-1"
                assert state()["request"]["source"] == "pointer"
                call("showOn", "DP-1")
                call("showOn", "DP-1")
                assert state()["open"] and state()["outputName"] == "DP-1"
                call("toggleOn", "DP-1")
                assert not state()["open"]
                call("toggleOn", "HDMI-A-1")
                assert state()["open"] and state()["outputName"] == "HDMI-A-1"
                call("toggleOn", "HDMI-A-1")
                assert not state()["open"]
                call("showOn", "DP-1")
                call("showOn", "missing")
                assert state()["open"] and state()["outputName"] == "DP-1"
                assert state()["request"]["error"] == "Output is unavailable"
                test("activeOn", "HDMI-A-1")
                call("showOn", "HDMI-A-1")
                test("primaryOnly")
                call("show")
                assert state()["outputName"] == "DP-1"
                assert state()["request"]["source"] == "primary"
                call("hide")
                test("noOutputs")
                call("show")
                assert not state()["open"] and not state()["mapped"]
                assert state()["request"]["error"] == "No output is available"
                test("restoreOutputs")
                call("showOn", "DP-1")
                test("dockToggle", "HDMI-A-1")
                assert state()["open"] and state()["outputName"] == "HDMI-A-1"
                test("dockToggle", "HDMI-A-1")
                assert not state()["open"], "existing Dock same-output toggle must close"
            finally:
                if child.poll() is None:
                    child.terminate()
                child.wait(timeout=5)
        text = log_path.read_text()
        assert "insufficiently annotated" not in text, text
        assert "LAUNCHER_ROUTING_READY" in text, text
    print("launcher routing: real Qt + QS IPC active/pointer/primary routing, "
          "idempotent show, second-toggle close, explicit output, hotplug and Dock passed")


if __name__ == "__main__":
    main()
