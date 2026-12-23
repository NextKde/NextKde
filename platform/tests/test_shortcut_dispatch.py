#!/usr/bin/env python3
"""KGlobalAccel signal -> platform QAction -> real QS IPC on a private bus.

The mock registry implements only the KDE registration API. Qt/KF6, the
platform daemon, the subprocess launch and QS IpcHandler dispatch are real.
No key is injected and no process can see the user's session bus or shell.
"""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time


def registry():
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib

    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    owner = dbus.service.BusName("org.kde.kglobalaccel", bus=bus)

    class Component(dbus.service.Object):
        @dbus.service.signal("org.kde.kglobalaccel.Component", signature="ssx")
        def globalShortcutPressed(self, component, action, timestamp):
            pass

        @dbus.service.method("org.kos.TestShortcuts", in_signature="s", out_signature="")
        def activate(self, action):
            self.globalShortcutPressed("kos-platform", action, 0)

    class Registry(dbus.service.Object):
        @dbus.service.method("org.kde.KGlobalAccel", in_signature="as", out_signature="")
        def doRegister(self, action):
            pass

        @dbus.service.method("org.kde.KGlobalAccel", in_signature="s", out_signature="o")
        def getComponent(self, name):
            return "/component/kos_platform"

        @dbus.service.method("org.kde.KGlobalAccel", in_signature="asa(ai)u", out_signature="a(ai)")
        def setShortcutKeys(self, action, keys, flags):
            # Emulate KDE refusing an active conflicting binding.
            return [] if action[1] == "test.conflict" and flags & 4 else keys

        @dbus.service.method("org.kde.KGlobalAccel", in_signature="asaiu", out_signature="ai")
        def setShortcut(self, action, keys, flags):
            return [] if action[1] == "test.conflict" and flags & 4 else keys

        @dbus.service.method("org.kde.KGlobalAccel", in_signature="as", out_signature="")
        def setInactive(self, action):
            pass

    objects = (owner, Registry(bus, "/kglobalaccel"), Component(bus, "/component/kos_platform"))
    print("REGISTRY_READY", flush=True)
    GLib.MainLoop().run()


def wait_until(probe, message, timeout=10):
    deadline = time.monotonic() + timeout
    last = None
    while time.monotonic() < deadline:
        try:
            last = probe()
            if last:
                return last
        except (OSError, subprocess.SubprocessError, json.JSONDecodeError):
            pass
        time.sleep(0.05)
    raise AssertionError(message + ": " + str(last))


def run(binary):
    with tempfile.TemporaryDirectory(prefix="kos-keys-") as scratch:
        root = Path(scratch)
        runtime = root / "run"
        runtime.mkdir(mode=0o700)
        config = root / "QS user's test shell"
        config.mkdir()
        (config / "shell.qml").write_text('''import Quickshell
import Quickshell.Io
Scope {
    id: root
    property int delivered: 0
    IpcHandler {
        target: "shortcut-test"
        function show(): void { root.delivered++ }
        function toggle(): void { root.delivered++ }
        function count(): string { return String(root.delivered) }
    }
}
''')
        env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime),
                   XDG_CONFIG_HOME=str(root / "config"), XDG_STATE_HOME=str(root / "state"),
                   XDG_DATA_HOME=str(root / "data"), XDG_CACHE_HOME=str(root / "cache"),
                   QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                   QT_LOGGING_RULES="*.debug=true;*.info=true;*.warning=true", QT_FORCE_STDERR_LOGGING="1",
                   KOS_PLATFORM_KWIN_SCRIPT=str(root / "missing-kwin-script"))
        env.pop("DISPLAY", None)
        env.pop("WAYLAND_DISPLAY", None)
        logs, children = [], []
        try:
            for label, argv in [("registry", [sys.executable, __file__, "--registry"]),
                                ("shell", ["qs", "-p", str(config)]),
                                ("platform", [binary, "daemon"])]:
                output = open(root / (label + ".log"), "w+")
                logs.append((label, output))
                children.append(subprocess.Popen(argv, env=env, stdout=output, stderr=subprocess.STDOUT))
                if label == "registry":
                    wait_until(lambda: "REGISTRY_READY" in (root / "registry.log").read_text(),
                               "fake KDE registry never started")

            def ipc(method):
                return subprocess.check_output(["qs", "-p", str(config), "ipc", "call", "--",
                                               "shortcut-test", method], env=env, text=True, timeout=2).strip()

            wait_until(lambda: ipc("count") == "0", "QS IPC fixture never started")
            platform_socket = runtime / "kos-platform.sock"
            wait_until(lambda: platform_socket.exists(), "platform socket never appeared")

            def apply(entries):
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                    client.settimeout(5)
                    client.connect(str(platform_socket))
                    client.sendall((json.dumps({"version": 1, "requestId": "test",
                        "operation": "shortcuts.apply", "payload": {"shortcuts": entries}}) + "\n").encode())
                    with client.makefile("rb") as stream:
                        return json.loads(stream.readline())

            # KShell quoting must preserve an apostrophe and spaces in paths.
            quoted = "'" + str(config).replace("'", "'\\''") + "'"
            entry = {"id": "test.show", "description": "test show", "combo": "Win+B",
                     "exec": "qs --path " + quoted + " ipc call -- shortcut-test show"}
            response = apply([entry])
            assert response.get("ok"), response
            subprocess.check_call(["gdbus", "call", "--session", "--dest", "org.kde.kglobalaccel",
                "--object-path", "/component/kos_platform", "--method", "org.kos.TestShortcuts.activate",
                "test.show"], env=env, stdout=subprocess.DEVNULL)
            wait_until(lambda: ipc("count") == "1", "KDE activation did not reach real QS show()")

            # Legacy commands remain accepted, with the stored action argv
            # replaced on reapply instead of retaining the first registration.
            entry["exec"] = "qs --path " + quoted + " ipc call shortcut-test toggle"
            assert apply([entry]).get("ok")
            subprocess.check_call(["gdbus", "call", "--session", "--dest", "org.kde.kglobalaccel",
                "--object-path", "/component/kos_platform", "--method", "org.kos.TestShortcuts.activate",
                "test.show"], env=env, stdout=subprocess.DEVNULL)
            wait_until(lambda: ipc("count") == "2", "updated legacy callback did not reach QS toggle()")

            for command in ["qs ipc call -- shortcut-test", "qs ipc call -- -- show",
                            "qs ipc call shortcut-test -- show", "qs ipc call -- shortcut-test show; id"]:
                assert not apply([dict(entry, exec=command)]).get("ok"), command
            conflict = apply([dict(entry, id="test.conflict", combo="Win+K")])
            assert not conflict.get("ok"), "KDE rejected key reported success"
            assert "未被 KDE 注册" in conflict.get("error", {}).get("message", ""), conflict
            wait_until(lambda: "IPC delivered test.show" in (root / "platform.log").read_text(),
                       "platform did not report callback completion")
            platform_log = (root / "platform.log").read_text()
            assert "different thread" not in platform_log, platform_log
            print("PASS: private KDE signal -> QAction -> QS show/toggle; argv updates, conflicts and unsafe input")
        except Exception:
            for label, output in logs:
                output.flush()
                print(label + ":\n" + (root / (label + ".log")).read_text())
            raise
        finally:
            for child in reversed(children):
                child.terminate()
                try:
                    child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
            for _, output in logs:
                output.close()


if __name__ == "__main__":
    if "--registry" in sys.argv:
        registry()
    elif "--private-session" in sys.argv:
        run(os.path.abspath(sys.argv[-1]))
    else:
        try:
            import dbus
            import gi
        except ImportError:
            print("SKIP: python dbus/gi not installed")
            sys.exit(77)
        if not shutil.which("qs") or not shutil.which("gdbus"):
            print("SKIP: qs/gdbus not installed")
            sys.exit(77)
        sys.exit(subprocess.call(["dbus-run-session", "--", sys.executable, __file__,
                                  "--private-session", sys.argv[-1]]))
