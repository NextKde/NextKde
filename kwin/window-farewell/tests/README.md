# Window farewell effect: functional test

Exercises the `kos_farewell` KWin effect and the platform daemon's
`session.farewell` trigger inside a throwaway nested compositor on a private
session bus: no live session is touched, nothing is installed.

## Build

```sh
# effect (standalone; this is also how the top-level build adds it)
cmake -S kwin/window-farewell -B /tmp/kos-farewell-build -G Ninja
ninja -C /tmp/kos-farewell-build

# platform daemon (only its target, for the trigger channel assertions)
cmake -S platform -B /tmp/kos-platform-build -G Ninja -DBUILD_TESTING=OFF
ninja -C /tmp/kos-platform-build kos-platform
```

## Run

```sh
# deterministic virtual output (used for the timing assertions)
kwin/window-farewell/tests/run_nested.sh

# same test with the nested compositor as a window inside the live session
MODE=window kwin/window-farewell/tests/run_nested.sh
```

Environment: `BUILD` (effect build dir, default `/tmp/kos-farewell-build`),
`DAEMON` (platform daemon binary, default `/tmp/kos-platform-build/kos-platform`),
`STAGE` (scratch dir, default `/tmp/kos-farewell-stage`), `KOS_QUICKSHELL`
(quickshell binary; auto-detected).

Output: each `PASS`/`FAIL` line on stdout, the full sample log in
`tests/result.json`, and the nested compositor log with the effect's own
`kwin_effect_kos_farewell` lines in `$STAGE/kwin.log`. The script exits non-zero
when the driver fails or KWin dies mid-animation with a crash marker.

`MODE=window` is an integration smoke: a nested compositor that lives inside the
live session only repaints as fast as the host schedules its frames, so the
timing tolerances are asserted in the default virtual-output mode.

## What it asserts

* snapshot filter: app windows on the current desktop only; minimized windows
  and layer-shell surfaces (the Shell's panels and its farewell overlay, whose
  `Window::isPlaceable()` is false) are never faded
* stacking order top-to-bottom, cross-checked against KWin's own
  `workspace.stackingOrder` from a throwaway KWin script
* 260ms per window, stagger `min(90, 720/(n-1))`, total `stagger*(n-1)+260`
  (440ms for 3 windows, 980ms for 9), and the 1200ms ceiling is unreachable
* opacity samples reach zero in stagger order, the fade settles at `durationMs`
  and the windows stay hidden until the compositor exits
* `preview` fades out, holds 420ms and fades every window back in over 380ms;
  `restore()` cancels a hidden state in 220ms
* daemon: `platform.ping` lists `session.farewell`; `session.farewell` with the
  effect returns `{played: true, durationMs, windowCount}`, without it returns
  `{played: false}`, and `{kind: "restore"}` forwards to the effect's rollback
* safety: the effect survives window deletion, `unloadEffect`, reload and a
  compositor exit in the middle of a fade-out; KWin exits 0 with no crash marker

Registered as the `kos-farewell.functional` CTest when the top-level tree is
configured with quickshell, kwin_wayland and dbus-run-session available:

```sh
cmake -S . -B build -G Ninja \
    -DKOS_FAREWELL_QUICKSHELL="$HOME/.local/bin/quickshell"
ctest --test-dir build -R kos-farewell.functional
```
