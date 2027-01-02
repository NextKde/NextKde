#!/usr/bin/env python3
"""Smoke test: start the kos-platform daemon, talk to it, stop it cleanly.

Registered by platform/CMakeLists.txt as the "kos-platform.startup" test. It
runs the freshly built binary on a private session bus, so beyond
dbus-run-session and a Python interpreter it needs nothing from the machine.
"""
import json
import os
from pathlib import Path
import selectors
import shutil
import socket
import subprocess
import sys
import tempfile
import time


def fail(message, output=""):
    if output:
        print(output.rstrip())
    print("FAIL: " + message)
    sys.exit(1)


def main():
    if len(sys.argv) != 2:
        print("usage: test_platform_startup.py <kos-platform-binary>")
        return 1

    binary = os.path.abspath(sys.argv[1])
    runtime = tempfile.mkdtemp(prefix="p-")
    sock_path = os.path.join(runtime, "kos-platform.sock")

    # A Unix socket path is capped at ~108 bytes; a deep scratch directory
    # makes the daemon fail with QLocalServer "Name error" before READY.
    if len(sock_path.encode()) >= 100:
        shutil.rmtree(runtime, ignore_errors=True)
        print("FAIL: scratch path too long for a Unix socket: " + sock_path)
        return 1

    env = dict(os.environ,
               QT_QPA_PLATFORM="offscreen",
               QT_QUICK_BACKEND="software",
               XDG_RUNTIME_DIR=runtime,
               XDG_DATA_HOME=os.path.join(runtime, "data"),
               XDG_STATE_HOME=os.path.join(runtime, "state"))

    proc = subprocess.Popen(["dbus-run-session", "--", binary, "daemon"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, env=env)
    try:
        output = ""
        deadline = time.monotonic() + 15
        sel = selectors.DefaultSelector()
        sel.register(proc.stdout, selectors.EVENT_READ)
        ready = False
        while time.monotonic() < deadline and not ready:
            for key, _ in sel.select(timeout=1):
                line = key.fileobj.readline()
                if line == "":
                    break
                output += line
                if "READY" in line:
                    ready = True
                    break
            if proc.poll() is not None and not ready:
                break
        sel.close()

        if not ready:
            fail("daemon never reported READY", output)

        client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        for _ in range(50):
            try:
                client.connect(sock_path)
                break
            except OSError:
                time.sleep(0.1)
        else:
            fail("could not connect to " + sock_path, output)

        client.sendall(b'{"version":1,"requestId":"1",'
                       b'"operation":"platform.ping","payload":{}}\n')
        client.settimeout(10)
        buf = b""
        while b"\n" not in buf:
            chunk = client.recv(4096)
            if not chunk:
                break
            buf += chunk
        client.close()
        if b"\n" not in buf:
            fail("no newline-terminated reply from platform.ping", output)

        reply = json.loads(buf.decode().splitlines()[0])
        for key, value in (("version", 1), ("requestId", "1"), ("ok", True)):
            if reply.get(key) != value:
                fail("unexpected platform.ping reply: " + buf.decode().strip(),
                     output)
        if reply.get("result", {}).get("ready") is not True:
            fail("platform.ping did not report ready: " + buf.decode().strip(),
                 output)
        capabilities = reply.get("result", {}).get("capabilities", [])
        for capability in ("input.clipboard-anchor", "wallpaper.preview.desktop",
                           "wallpaper.palette.set",
                           "wallpaper.plasma.proxy",
                           "wallpaper.plasma.restore"):
            if capability not in capabilities:
                fail("platform.ping missing capability " + capability + ": "
                     + buf.decode().strip(), output)

        # This test has a private bus with no plasmashell. A successful
        # no-op mirror still establishes which socket owns the shell image.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as owner, \
                socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as stranger:
            for peer in (owner, stranger):
                peer.settimeout(5)
                peer.connect(sock_path)

            def palette_call(peer, op, payload, expected):
                body = {"version": 1, "requestId": "palette", "operation": op,
                        "payload": payload}
                peer.sendall(json.dumps(body).encode() + b"\n")
                with peer.makefile("rb") as stream:
                    result = json.loads(stream.readline())
                if result.get("ok") is not expected:
                    fail(f"{op} did not return {expected}: {result}", output)
                if not expected and result.get("error", {}).get("code") != "wallpaper-palette-rejected":
                    fail(f"unexpected palette rejection: {result}", output)

            operation_name = "wallpaper.palette.set"
            pair = {"rgb": "ee2200a0beff"}
            palette_call(owner, operation_name, pair, False)
            palette_call(owner, "wallpaper.plasma.proxy",
                         {"accent": "#ee2200", "dark": False, "screenCount": 1}, True)
            for invalid in ({}, {"rgb": None}, {"rgb": 1234}, {"rgb": "abcdef"},
                            {"rgb": "g00000000000"}, {"rgb": "0123456789012"},
                            {"rgb": "000000000000", "path": "/never"}):
                palette_call(owner, operation_name, invalid, False)
            palette_call(owner, operation_name, pair, True)
            palette_call(stranger, operation_name, pair, False)
            palette_call(stranger, operation_name, {"rgb": ""}, False)
            palette_call(owner, operation_name, {"rgb": ""}, True)
            palette_call(owner, operation_name, pair, True)
            palette_call(owner, "wallpaper.plasma.restore", {"screenCount": 1}, True)
            palette_call(owner, operation_name, pair, False)

        state = Path(env["XDG_STATE_HOME"]) / "quickshell" / "appearance"
        state.mkdir(parents=True)
        # The same decoded string can also be legitimate, including U+FFFD.
        malformed = b'{"family":"A\xffB"}'
        (state / "bad.json").write_bytes(malformed)
        (state / "valid.json").write_text('{"family":"A\ufffdB"}', encoding="utf-8")

        theme = os.path.join(env["XDG_DATA_HOME"], "plasma/shells/org.kos.desktop/contents/lockscreen")
        os.makedirs(theme, exist_ok=True)
        with open(os.path.join(theme, "LockScreen.qml"), "w") as handle:
            handle.write("import QtQuick\nItem {}\n")
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as weather:
            weather.settimeout(5)
            weather.connect(sock_path)
            with weather.makefile("rb") as stream:
                for tag, temperature in (("valid", "0°"), ("missing", "--°")):
                    payload = {"weatherTemperature": temperature, "weatherApparent": temperature,
                               "weatherCity": "", "weatherCondition": "", "weatherSymbol": "",
                               "weatherHumidity": "--"}
                    request = {"version": 1, "requestId": tag, "operation": "lockscreen.weather-publish",
                               "payload": payload}
                    weather.sendall((json.dumps(request) + "\n").encode())
                    response = json.loads(stream.readline())
                    if not response.get("ok") or not response["result"].get("published"):
                        fail("weather publication failed: " + str(response), output)
                    with open(os.path.join(theme, "LockFeed.qml"), encoding="utf-8") as handle:
                        feed = handle.read()
                    timestamp = int(feed.split("property double generatedAt: ")[1].splitlines()[0])
                    if (tag == "missing" and timestamp != 0) or (tag == "valid" and timestamp <= 0):
                        fail("unexpected timestamp for " + temperature + ": " + feed, output)

        # Pipeline requests across feature modules on one connection. Rejected
        # payloads must keep their domain error, request id and framing; an
        # unrelated request must remain usable after every rejection.
        cases = [
            ("audio.output.set-default", {}, "invalid-audio-output"),
            ("audio.application.set-volume", {}, "invalid-audio-stream"),
            ("network.details", {}, "invalid-device"),
            ("network.scan", {"device": "../../net"}, "invalid-device"),
            ("bluetooth.connect", {"address": "bad"}, "invalid-address"),
            ("settings.open", {"module": "unsupported"}, "invalid-settings-module"),
            ("theme.sync-dock-animation", {"style": "unsupported"}, "invalid-style"),
            ("kwin.layout.update", {}, "invalid-payload"),
            ("kwin.layout.update", {"outputName": "test-output",
                "outputRect": {"x": 0, "y": 0, "width": 800, "height": 600},
                "dockRect": {"x": 200, "y": 540, "width": 400, "height": 60},
                "barReservedHeight": 0, "workspaceGap": 0,
                "dockPosition": "bottom", "dockReserved": "false"}, "invalid-payload"),
            ("application.launch", {}, "invalid-desktop-id"),
            ("file.copy", {}, "invalid-path"),
            ("state.read", {}, "invalid-state-path"),
            ("state.read", {"dir": "appearance", "file": "bad.json", "strictUtf8": True},
             "invalid-state-file"),
            ("state.read", {"dir": "appearance", "file": "valid.json", "strictUtf8": True}, None),
            ("state.read", {"dir": "appearance", "file": "bad.json"}, None),
            ("clipboard.set", {}, "invalid-clipboard-request"),
            ("display.unknown-operation", {}, "unknown-operation"),
            ("system.timezone", {}, None),
            ("platform.ping", {}, None),
        ]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as routed:
            routed.settimeout(5)
            routed.connect(sock_path)
            routed.sendall(b"".join((json.dumps({"version": 1,
                "requestId": "route-" + str(index), "operation": operation,
                "payload": payload}) + "\n").encode()
                for index, (operation, payload, _) in enumerate(cases)))
            with routed.makefile("rb") as stream:
                for index, (operation, _, code) in enumerate(cases):
                    response = json.loads(stream.readline())
                    if (response.get("version") != 1
                            or response.get("requestId") != "route-" + str(index)
                            or response.get("ok") is not (code is None)):
                        fail("invalid routed reply for " + operation + ": " + str(response), output)
                    if code is not None:
                        error = response.get("error", {})
                        if error.get("code") != code or error.get("retryable") is not False:
                            fail("domain error changed for " + operation + ": " + str(response), output)
                    if operation == "state.read" and code is None:
                        if response.get("result") != {"exists": True, "data": '{"family":"A\ufffdB"}'}:
                            fail("unexpected UTF-8 response: " + str(response), output)
                    if operation == "system.timezone" and not isinstance(
                            response.get("result", {}).get("timeZone"), str):
                        fail("system.timezone omitted its zone ID: " + str(response), output)

        # A failed lookup must never grant permission to create a new profile.
        def read_state(name):
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                client.settimeout(5)
                client.connect(sock_path)
                client.sendall((json.dumps({"version": 1, "requestId": "lookup",
                    "operation": "state.read", "payload": {"dir": "appearance",
                    "file": name, "strictUtf8": True}}) + "\n").encode())
                with client.makefile("rb") as stream:
                    reply = json.loads(stream.readline())
                if reply.get("requestId") != "lookup":
                    fail("invalid state lookup reply: " + str(reply), output)
                return reply

        missing = read_state("missing.json")
        if missing.get("ok") is not True or missing.get("result") != {"exists": False, "data": ""}:
            fail("missing state changed: " + str(missing), output)
        (state / "pending.json").symlink_to("missing.json")
        failures = [read_state("pending.json")]
        state.chmod(0o400)
        try:
            # A privileged CI worker can still search the directory.
            visible = os.access(state, os.X_OK)
            reply = read_state("valid.json")
            if visible:
                if reply.get("ok") is not True or reply.get("result", {}).get("exists") is not True:
                    fail("visible state not found: " + str(reply), output)
            else:
                failures.append(reply)
        finally:
            state.chmod(0o700)
        for reply in failures:
            err = reply.get("error", {})
            if (reply.get("ok") is not False or err.get("code") != "state-read-failed"
                    or err.get("retryable") is not True):
                fail("state lookup failure treated as first run: " + str(reply), output)

        # This probe answers asynchronously, so give it its own exchange: in
        # the ordered batch above a late reply would overtake the next request.
        # The private test bus has no KWin, so the probe must say "unknown"
        # instead of claiming the effect is missing; otherwise the Shell would
        # show a false fallback notification.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as effects:
            effects.settimeout(5)
            effects.connect(sock_path)
            effects.sendall(b'{"version":1,"requestId":"effects-status",'
                            b'"operation":"kwin.effects.status","payload":{}}\n')
            with effects.makefile("rb") as stream:
                response = json.loads(stream.readline())
        if (response.get("requestId") != "effects-status"
                or response.get("ok") is not True
                or response.get("result", {}).get("available") is not False):
            fail("kwin.effects.status did not report an unknown compositor: "
                 + str(response), output)

        # Malformed replies must obey the same write cap as events and normal
        # replies. Keep each input batch small and never drain this peer's
        # output: the total input stays below the separate 1 MiB read cap.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as stalled:
            stalled.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
            stalled.settimeout(2)
            stalled.connect(sock_path)
            stalled.sendall(b"invalid\n")
            line = b""
            while b"\n" not in line:
                line += stalled.recv(4096)
            if json.loads(line.splitlines()[0]).get("error", {}).get("code") != "invalid-json":
                fail("malformed request reply changed", output)
            kicked = False
            for _ in range(1200):
                try:
                    stalled.sendall(b"x\n" * 128)
                except (BrokenPipeError, ConnectionResetError):
                    kicked = True
                    break
                time.sleep(0.002)
            if not kicked:
                fail("non-reading malformed-request client was not disconnected", output)

        # Deferred abort must leave the daemon and other clients usable.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as healthy:
            healthy.settimeout(5)
            healthy.connect(sock_path)
            healthy.sendall(b'{"version":1,"requestId":"after-backpressure",'
                            b'"operation":"platform.ping","payload":{}}\n')
            with healthy.makefile("rb") as stream:
                response = json.loads(stream.readline())
            if not response.get("ok"):
                fail("daemon unhealthy after backpressure disconnect", output)

        # An absent positioning bridge is a supported, bounded fallback.
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as anchor_client:
            anchor_client.settimeout(2)
            anchor_client.connect(sock_path)
            anchor_client.sendall((json.dumps({"version": 1, "requestId": "anchor",
                "operation": "input.clipboard-anchor", "payload": {}}) + "\n").encode())
            with anchor_client.makefile("rb") as stream:
                response = json.loads(stream.readline())
            if not response.get("ok") or response.get("result", {}).get("available") is not False:
                fail("missing anchor bridge did not fall back: " + str(response), output)

        # A missing target must fail before contacting KWin; a valid target on
        # this private bus must also fail safely (there is no injection effect).
        for payload, code in [({}, "invalid-paste-target"),
                              ({"expectedWindowId": "not-a-window"}, "invalid-paste-target"),
                              ({"expectedWindowId": "11111111-1111-1111-1111-111111111111"},
                               "input-bridge-unavailable")]:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as paste_client:
                paste_client.settimeout(10)
                paste_client.connect(sock_path)
                paste_client.sendall((json.dumps({"version": 1, "requestId": "paste",
                    "operation": "input.paste", "payload": payload}) + "\n").encode())
                with paste_client.makefile("rb") as stream:
                    response = json.loads(stream.readline())
                if response.get("ok") or response.get("error", {}).get("code") != code:
                    fail("unguarded paste request did not fail safely: " + str(response), output)

        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            fail("daemon ignored SIGTERM", output)
        if proc.returncode not in (0, -15):
            fail("daemon exited with " + str(proc.returncode), output)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        shutil.rmtree(runtime, ignore_errors=True)

    print("PASS: kos-platform started, answered platform.ping and stopped cleanly")
    return 0


if __name__ == "__main__":
    sys.exit(main())
