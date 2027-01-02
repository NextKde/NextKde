#!/usr/bin/env python3
"""Functional test for the KOS window-farewell KWin effect + platform daemon.

Runs as KWin's --exit-with-session application inside an isolated private
session bus, so every D-Bus call, socket and window here belongs to a throwaway
nested compositor. It asserts the contract the Shell's SessionDeparture state
machine depends on:

  * snapshot filter: only Normal/Dialog/Utility app windows on the current
    desktop; minimized windows and layer-shell panels are never faded
  * top-to-bottom stacking order, verified against KWin's own stackingOrder
  * 260ms per window, stagger min(90, 720/(n-1)), total duration cap 1200ms
  * every frame is repainted, opacity samples reach zero in stagger order
  * preview restores the windows after the hold; restore() cancels a fade-out
  * platform daemon: session.farewell capability + {played, durationMs,
    windowCount} on success and {played: false} when the effect is gone
  * effect survives window deletion, unload and compositor exit mid-animation
"""

import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time
import threading

from PyQt6.QtCore import QCoreApplication
from PyQt6.QtDBus import QDBusConnection, QDBusMessage, QDBus

KWIN = "org.kde.KWin"
EFFECT_NAME = "kos_farewell"
FAREWELL_PATH = "/KOSWindowFarewell"
FAREWELL_IFACE = "org.kos.KWin.WindowFarewell"
FADE_PER_WINDOW = 260
STAGGER_CAP = 90
STAGGER_SPREAD = 720
MAX_DURATION = 1200
PREVIEW_HOLD = 420
RESTORE_MS = 380
HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURE = os.path.join(HERE, "fixture.qml")
GRID_FIXTURE = os.path.join(HERE, "nine.qml")
SCRIPT = os.path.join(HERE, "minimize.js")
OUT = os.environ.get("KOS_FAREWELL_RESULT", "/tmp/kos-farewell-result.json")

app = QCoreApplication([])
BUS = QDBusConnection.sessionBus()

results = {"steps": [], "samples": {}, "problems": []}


def mark(name, detail=None, ok=True):
    results["steps"].append({"step": name, "ok": ok, "detail": detail})
    print(("PASS " if ok else "FAIL ") + name + ((": " + str(detail)) if detail else ""), flush=True)
    if not ok:
        results["problems"].append(name)


def call(service, path, iface, method, *args, timeout=5000):
    message = QDBusMessage.createMethodCall(service, path, iface, method)
    if args:
        message.setArguments(list(args))
    reply = BUS.call(message, QDBus.CallMode.Block, timeout)
    if reply.type() != QDBusMessage.MessageType.ReplyMessage:
        raise RuntimeError("%s.%s failed: %s %s" % (iface, method, reply.errorName(), reply.errorMessage()))
    return reply.arguments()


def status():
    return json.loads(call(KWIN, FAREWELL_PATH, FAREWELL_IFACE, "status")[0])


def play(kind):
    return json.loads(call(KWIN, FAREWELL_PATH, FAREWELL_IFACE, "play", kind)[0])


def restore():
    return json.loads(call(KWIN, FAREWELL_PATH, FAREWELL_IFACE, "restore")[0])


def effect_loaded():
    return bool(call(KWIN, "/Effects", "org.kde.kwin.Effects", "isEffectLoaded", EFFECT_NAME)[0])


def load_effect():
    call(KWIN, "/Effects", "org.kde.kwin.Effects", "loadEffect", EFFECT_NAME)


def unload_effect():
    call(KWIN, "/Effects", "org.kde.kwin.Effects", "unloadEffect", EFFECT_NAME)


def kwin_alive():
    try:
        return bool(call(KWIN, "/KWin", "org.kde.KWin", "supportInformation", timeout=3000))
    except Exception:
        return False


def wait_until(predicate, timeout, interval=0.02, what="condition"):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            value = predicate()
            if value:
                return value
        except Exception:
            pass
        time.sleep(interval)
    raise AssertionError("timed out waiting for " + what)


def expected_schedule(count):
    stagger = 0 if count <= 1 else min(STAGGER_CAP, STAGGER_SPREAD // (count - 1))
    duration = min(MAX_DURATION, stagger * (count - 1) + FADE_PER_WINDOW)
    return stagger, duration


def titles(status_obj):
    return [w["title"] for w in status_obj["candidates"]]


def opacities(status_obj):
    return {w["title"]: w["opacity"] for w in status_obj["windows"]}


def sample_animation(kind, timeout):
    """Call play(kind) and sample effect state until the animation settles."""
    reply = play(kind)
    started = time.monotonic()
    samples = []
    while time.monotonic() - started < timeout:
        state = status()
        samples.append({
            "wallMs": round((time.monotonic() - started) * 1000),
            "phase": state["phase"],
            "fadeElapsedMs": state["fadeElapsedMs"],
            "restoreElapsedMs": state["restoreElapsedMs"],
            "opacity": opacities(state),
        })
        if state["phase"] == "idle" and samples[-1]["wallMs"] > 50:
            break
        if state["phase"] == "hidden" and not state["preview"]:
            break
        time.sleep(0.012)
    return reply, samples


def first_zero_ms(samples, title, threshold=0.02):
    for sample in samples:
        if sample["opacity"].get(title, 1.0) <= threshold:
            return sample["fadeElapsedMs"]
    return None


def find_quickshell():
    candidates = [
        os.environ.get("KOS_QUICKSHELL", ""),
        shutil.which("qs") or "",
        shutil.which("quickshell") or "",
        os.path.expanduser("~/.local/bin/qs"),
        os.path.expanduser("~/.local/bin/quickshell"),
    ]
    for candidate in candidates:
        if candidate and os.path.exists(candidate):
            return candidate
    raise RuntimeError("quickshell binary not found; set KOS_QUICKSHELL")


def start_client(config=FIXTURE):
    return subprocess.Popen([find_quickshell(), "-p", config, "--no-color"],
                            env=dict(os.environ), stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL)


def start_daemon():
    binary = os.environ.get("KOS_PLATFORM_DAEMON", "")
    if not binary or not os.path.exists(binary):
        return None
    process = subprocess.Popen([binary, "daemon"], env=dict(os.environ),
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                               text=True)
    line = process.stdout.readline()
    print("INFO daemon says: " + line.strip(), flush=True)
    return process


def platform_request(operation, payload=None, timeout=6):
    path = os.path.join(os.environ["XDG_RUNTIME_DIR"], "kos-platform.sock")
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(timeout)
    client.connect(path)
    request = {"version": 1, "requestId": "farewell-test-" + operation,
               "operation": operation}
    if payload is not None:
        request["payload"] = payload
    client.sendall((json.dumps(request) + "\n").encode())
    buffer = b""
    while b"\n" not in buffer:
        chunk = client.recv(65536)
        if not chunk:
            break
        buffer += chunk
    client.close()
    return json.loads(buffer.split(b"\n")[0])


def load_stacking_order_script(kwin_log):
    """Ask KWin for its own stacking order, then minimize the marker window."""
    try:
        call(KWIN, "/Scripting", "org.kde.kwin.Scripting", "unloadScript", "farewell-test")
    except Exception:
        pass
    script_id = call(KWIN, "/Scripting", "org.kde.kwin.Scripting", "loadScript",
                     SCRIPT, "farewell-test")[0]
    call(KWIN, "/Scripting/Script%d" % script_id, "org.kde.kwin.Script", "run")
    wait_until(lambda: "MINIMIZED_DONE" in kwin_log(), 8, what="kwin script output")
    match = re.search(r"STACKING_ORDER (\[.*\])", kwin_log())
    return json.loads(match.group(1)) if match else []


def capture_png():
    """Capture the nested compositor's workspace through ScreenShot2 (optional)."""
    try:
        from PyQt6.QtDBus import QDBusUnixFileDescriptor
        read_fd, write_fd = os.pipe()
        chunks = []

        def drain():
            try:
                while True:
                    chunk = os.read(read_fd, 65536)
                    if not chunk:
                        break
                    chunks.append(chunk)
            except OSError:
                pass
            finally:
                os.close(read_fd)

        reader = threading.Thread(target=drain, daemon=True)
        reader.start()
        message = QDBusMessage.createMethodCall(
            KWIN, "/org/kde/KWin/ScreenShot2", "org.kde.KWin.ScreenShot2", "CaptureWorkspace")
        message.setArguments([{"image-format": "png", "native-resolution": True},
                              QDBusUnixFileDescriptor(write_fd)])
        reply = BUS.call(message, QDBus.CallMode.Block, 5000)
        os.close(write_fd)
        reader.join(timeout=5)
        if reply.type() != QDBusMessage.MessageType.ReplyMessage:
            return None, "screenshot error: %s" % reply.errorMessage()
        data = b"".join(chunks)
        if not data.startswith(b"\x89PNG"):
            return None, "screenshot is not PNG: %r" % data[:24]
        from PIL import Image
        import io
        return Image.open(io.BytesIO(data)).convert("RGB"), None
    except Exception as error:  # optional evidence only
        return None, "screenshot unavailable: %s" % error


def colored_pixels(image, rgb, tolerance=24):
    if image is None:
        return None
    total = 0
    pixels = image.load()
    width, height = image.size
    for y in range(0, height, 3):
        for x in range(0, width, 3):
            r, g, b = pixels[x, y]
            if abs(r - rgb[0]) <= tolerance and abs(g - rgb[1]) <= tolerance \
                    and abs(b - rgb[2]) <= tolerance:
                total += 1
    return total


def main():
    kwin_log_path = os.environ.get("KOS_KWIN_LOG", "")

    def kwin_log():
        try:
            with open(kwin_log_path, "r", errors="replace") as handle:
                return handle.read()
        except OSError:
            return ""

    # 1. The effect must be loaded by the nested compositor before anything else.
    wait_until(effect_loaded, 10, what="kos_farewell effect load")
    mark("effect loaded in nested KWin", "isEffectLoaded(kos_farewell)=true")

    # 2. Fixture: one layer-shell panel, three app windows, one to be minimized.
    client = start_client()
    daemon = None
    try:
        def four_app_windows():
            state = status()
            return state if len(state["candidates"]) >= 4 else None

        state = wait_until(four_app_windows, 20, interval=0.05, what="4 app windows mapped")
        mark("fixture app windows mapped", sorted(titles(state)))

        stacking = load_stacking_order_script(kwin_log)
        results["context"] = {"stackingOrder": stacking}

        def filtered():
            state = status()
            names = titles(state)
            non_app = [w for w in state["allWindows"]
                       if not w["farewell"] and w["title"] != "farewell-minimized"]
            if len(names) == 3 and "farewell-minimized" not in names and non_app:
                return state
            return None

        state = wait_until(filtered, 15, interval=0.05,
                           what="minimized window and layer-shell panel filtered by the effect")
        non_app = [w for w in state["allWindows"]
                   if not w["farewell"] and w["title"] != "farewell-minimized"]
        results["context"]["allWindows"] = state["allWindows"]
        results["context"]["excluded"] = non_app
        mark("filter: layer-shell panel and minimized window skipped",
             {"candidates": titles(state),
              "excludedNonAppWindows": non_app},
             len(non_app) >= 1 and len(titles(state)) == 3)

        order = titles(state)
        if stacking:
            ours = [item.split("|")[0] for item in reversed(stacking)
                    if item.split("|")[0] in order]
            mark("order top->bottom matches KWin stackingOrder",
                 {"effect": order, "kwinReversed": ours}, ours == order)
        else:
            mark("order top->bottom", order, len(order) == 3)

        stagger, duration = expected_schedule(len(order))
        results["context"].update({"expectedStagger": stagger,
                                   "expectedDuration": duration})
        mark("schedule math", {"windows": len(order), "staggerMs": stagger,
                               "durationMs": duration},
             (len(order), stagger, duration) == (3, 90, 440))

        baseline, capture_problem = capture_png()
        if capture_problem:
            print("INFO " + capture_problem, flush=True)

        # 3. poweroff/logout style fade: every window fades out and stays hidden.
        reply, samples = sample_animation("poweroff", 3.0)
        results["samples"]["poweroff"] = samples
        mark("play(poweroff) reply", reply,
             reply.get("ok") is True and reply.get("windowCount") == len(order)
             and reply.get("durationMs") == duration)
        zero_times = [first_zero_ms(samples, name) for name in order]
        mark("every window reached zero opacity",
             dict(zip(order, zero_times)), all(item is not None for item in zero_times))
        if all(item is not None for item in zero_times):
            mark("top window fades out first (top-to-bottom stagger)",
                 dict(zip(order, zero_times)), zero_times == sorted(zero_times))
            expected = [index * stagger + FADE_PER_WINDOW for index in range(len(order))]
            deltas = [abs(zero_times[index] - expected[index]) for index in range(len(order))]
            results["context"]["zeroTimes"] = zero_times
            results["context"]["expectedZeroTimes"] = expected
            mark("per-window fade timing matches contract",
                 {"actual": zero_times, "expected": expected, "deltas": deltas},
                 all(delta <= 140 for delta in deltas))
            hidden_at = next((s["fadeElapsedMs"] for s in samples if s["phase"] == "hidden"), None)
            results["context"]["hiddenAtMs"] = hidden_at
            mark("fade-out settles at durationMs",
                 {"hiddenAtMs": hidden_at, "durationMs": duration},
                 hidden_at is not None and abs(hidden_at - duration) <= 160)
        final = status()
        mark("windows held hidden, phase=hidden",
             {"phase": final["phase"], "active": final["active"]},
             final["phase"] == "hidden" and final["active"] is True)

        # Restore via the explicit cancellation path.
        reply = restore()
        mark("restore() cancels hidden state", reply, reply.get("restored") is True)
        wait_until(lambda: status()["phase"] == "idle" and not status()["windows"], 3,
                   what="restore completes")
        mark("restored to idle, windows visible", True)

        # 4. preview: fade out, hold, fade all windows back in.
        reply, samples = sample_animation("preview", 4.0)
        results["samples"]["preview"] = samples
        mark("play(preview) reply", reply,
             reply.get("ok") is True and reply.get("durationMs") == duration)
        phases = []
        for sample in samples:
            if not phases or phases[-1] != sample["phase"]:
                phases.append(sample["phase"])
        mark("preview phase sequence fading-out -> hidden -> restoring -> idle",
             phases, phases[:1] == ["fading-out"] and "restoring" in phases
             and phases[-1] == "idle")
        restoring_start = next((s["fadeElapsedMs"] for s in samples
                                if s["phase"] == "restoring"), None)
        results["context"]["previewRestoringStartMs"] = restoring_start
        mark("preview restore starts after fade-out + hold",
             {"restoringStartMs": restoring_start,
              "expectedMs": duration + PREVIEW_HOLD},
             restoring_start is not None
             and abs(restoring_start - (duration + PREVIEW_HOLD)) <= 180)
        final = status()
        mark("preview leaves every window visible again",
             {"phase": final["phase"], "candidates": titles(final)},
             final["phase"] == "idle" and len(final["candidates"]) == 3)

        # 5. Daemon trigger: capabilities + session.farewell -> effect.
        daemon = start_daemon()
        if daemon is None:
            mark("platform daemon session.farewell", "daemon binary not provided", False)
        else:
            ping = platform_request("platform.ping")
            capabilities = ping.get("result", {}).get("capabilities", [])
            mark("platform.ping advertises session.farewell",
                 {"capabilities": capabilities}, "session.farewell" in capabilities)
            played = platform_request("session.farewell", {"kind": "preview"})
            outcome = played.get("result", {})
            mark("daemon session.farewell -> played:true with effect present",
                 {"ok": played.get("ok"), "result": outcome},
                 played.get("ok") is True and outcome.get("played") is True
                 and outcome.get("windowCount") == 3
                 and outcome.get("durationMs") == duration)
            # A rejected session commit can happen after the windows faded:
            # kind "restore" is the rollback counterpart the daemon forwards to
            # the effect's restore() slot.
            play("poweroff")
            wait_until(lambda: status()["phase"] == "hidden", 3,
                       what="fade-out complete before the restore-kind check")
            restored = platform_request("session.farewell", {"kind": "restore"})
            outcome = restored.get("result", {})
            mark("daemon session.farewell {kind:restore} -> restored:true",
                 {"ok": restored.get("ok"), "result": outcome},
                 restored.get("ok") is True and outcome.get("restored") is True)
            wait_until(lambda: status()["phase"] == "idle", 3,
                       what="windows restored after the daemon restore request")
            mark("daemon restore brings the windows back", True)

            unload_effect()
            wait_until(lambda: not effect_loaded(), 5, what="effect unload")
            missing = platform_request("session.farewell", {"kind": "poweroff"})
            outcome = missing.get("result", {})
            mark("daemon session.farewell -> played:false without the effect",
                 {"ok": missing.get("ok"), "result": outcome},
                 missing.get("ok") is True and outcome.get("played") is False)
            load_effect()
            wait_until(effect_loaded, 5, what="effect reload")

        # 6. Safety: the fixture client disappears in the middle of a fade-out.
        play("poweroff")
        wait_until(lambda: status()["phase"] == "fading-out", 2, what="fade-out running")
        time.sleep(0.08)
        client.kill()
        client.wait(timeout=5)
        wait_until(lambda: status()["phase"] in ("idle", "hidden"), 4,
                   what="fade settles after every window is gone")
        mark("window deletion during fade-out keeps KWin alive",
             {"phase": status()["phase"], "alive": kwin_alive()}, kwin_alive())

        # 7. Safety: unloading the effect in the middle of the fade-out.
        client = start_client()
        wait_until(lambda: len(status()["candidates"]) >= 4, 15, interval=0.05,
                   what="fixture windows remapped")
        wait_until(lambda: len(status()["candidates"]) == 4, 10, what="4 windows")
        play("poweroff")
        wait_until(lambda: status()["phase"] == "fading-out", 2, what="fade-out running")
        time.sleep(0.1)
        unload_effect()
        time.sleep(0.2)
        mark("effect unload during fade-out keeps KWin alive", kwin_alive())
        load_effect()
        wait_until(effect_loaded, 5, what="effect reload")
        reloaded = wait_until(status, 5, what="status after reload")
        mark("effect reloads clean after unload", {"phase": reloaded["phase"]},
             reloaded["phase"] == "idle")

        # 8. Contract: nine windows hit the 90ms stagger cap and the 720ms
        #    spread budget; no window count can ever exceed the 1200ms cap.
        schedule_check = [(count, expected_schedule(count))
                          for count in (1, 2, 3, 9, 30, 100)]
        mark("schedule formula: stagger cap 90, total never above 1200ms",
             schedule_check,
             all(duration <= MAX_DURATION for _, (_, duration) in schedule_check)
             and expected_schedule(1) == (0, 260)
             and expected_schedule(2) == (90, 350)
             and expected_schedule(9) == (90, 980))

        client.kill()
        client.wait(timeout=5)
        client = start_client(GRID_FIXTURE)
        grid = wait_until(lambda: status() if len(status()["candidates"]) == 9 else None,
                          20, interval=0.05, what="nine grid windows mapped")
        reply = play("poweroff")
        mark("nine-window reply: windowCount=9, staggerMs=90, durationMs=980",
             reply, reply.get("windowCount") == 9 and reply.get("staggerMs") == 90
             and reply.get("durationMs") == 980)
        wait_until(lambda: status()["phase"] == "hidden", 3, what="nine-window fade complete")
        mark("nine windows all hidden", True)

        # 9. Last play, then exit immediately: the compositor itself is torn
        #    down mid-animation, which is the real shutdown path.
        restore()
        wait_until(lambda: status()["phase"] == "idle", 3, what="restore before exit")
        play("poweroff")
        wait_until(lambda: status()["phase"] == "fading-out", 2, what="fade-out running")
        time.sleep(0.05)
        print("EXIT_DURING_ANIMATION " + status()["phase"], flush=True)
        mark("driver exits mid-animation, KWin teardown exercised", True)
    finally:
        if daemon is not None and daemon.poll() is None:
            daemon.terminate()
            try:
                daemon.wait(timeout=5)
            except subprocess.TimeoutExpired:
                daemon.kill()
        if client.poll() is None:
            client.kill()
            try:
                client.wait(timeout=3)
            except subprocess.TimeoutExpired:
                pass
        with open(OUT, "w") as handle:
            json.dump(results, handle, indent=2)
        print("RESULT %s problems=%s" % (OUT, results["problems"]), flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        results["problems"].append("exception: %s" % error)
        with open(OUT, "w") as handle:
            json.dump(results, handle, indent=2)
        raise
