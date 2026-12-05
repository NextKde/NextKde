#!/usr/bin/env python3
"""Measure completed native panel captures, not the requested timer interval.

Run after logging into the updated KWin session, with an active maximized window.
Use --titlebar for an ordinary KOS-decorated window instead.
Requires the distribution's python-dbus package. No window state is changed.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

import dbus


def rss_kib(name):
    result = subprocess.run(
        ["ps", "-C", name, "-o", "rss="], capture_output=True, text=True, check=False
    )
    try:
        return sum(int(value) for value in result.stdout.split()) or None
    except ValueError:
        return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=float, default=10.0)
    parser.add_argument("--fps", type=int, choices=range(1, 61))
    parser.add_argument("--segments", type=int, choices=range(16, 321))
    parser.add_argument("--titlebar", action="store_true", help="measure an ordinary KOS title bar")
    args = parser.parse_args()
    if not 1.0 <= args.seconds <= 120.0:
        parser.error("--seconds must be between 1 and 120")
    config = Path(os.environ.get("XDG_CONFIG_HOME", str(Path.home() / ".config"))) / "kos/window-integration.json"
    settings = json.loads(config.read_text()) if config.is_file() else {}
    expected_fps = args.fps or settings.get("adaptivePanelFps", 20)
    expected_segments = args.segments or settings.get("adaptivePanelSegments", 32)
    bus = dbus.SessionBus()
    interface = dbus.Interface(
        bus.get_object("org.kos.TitlebarBlend", "/org/kos/TitlebarBlend"),
        "org.kos.TitlebarBlend",
    )

    method = interface.titlebarSnapshot if args.titlebar else interface.snapshot

    def sample():
        value = json.loads(str(method(timeout=1.0)))
        if not value.get("available") or (not args.titlebar and not value.get("maximized")):
            requirement = "KOS-decorated" if args.titlebar else "fully maximized"
            raise RuntimeError(f"Keep an opaque, {requirement} window active during measurement")
        if (value.get("segments") != expected_segments
                or value.get("targetFps") != expected_fps or "sampleSerial" not in value):
            raise RuntimeError("The updated native plugin is not loaded; log out and back in first")
        return value

    first = sample()
    memory_before = {name: rss_kib(name) for name in ("kwin_wayland", "plasmashell")}
    start = time.monotonic()
    last = first
    unique = {int(first["sampleSerial"])}
    while time.monotonic() - start < args.seconds:
        time.sleep(0.01)
        last = sample()
        unique.add(int(last["sampleSerial"]))
    elapsed = time.monotonic() - start
    completed = int(last["sampleSerial"]) - int(first["sampleSerial"])
    fps = completed / elapsed
    memory_after = {name: rss_kib(name) for name in memory_before}
    print(json.dumps({
        "seconds": round(elapsed, 3), "completed_captures": completed,
        "native_capture_fps": round(fps, 3), "observed_unique_samples": len(unique),
        "consumer": "titlebar" if args.titlebar else "panel",
        "target_fps": expected_fps, "segments": last["segments"], "rss_before_kib": memory_before,
        "rss_after_kib": memory_after,
        "note": "Native capture rate only; Plasma presentation and long-term leaks need separate checks",
    }, indent=2))
    return 0 if fps >= expected_fps * 0.95 else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (RuntimeError, dbus.DBusException, ValueError, KeyError) as error:
        raise SystemExit(str(error)) from error
