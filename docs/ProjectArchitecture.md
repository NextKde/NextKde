# Project architecture

KOS is organized by runtime boundary and lifecycle, not by the command used
to reach a feature. The core produces one Quickshell process, one C++ platform
daemon, one Go data daemon, one settings app, and KWin effects and decoration.
Calendar (including tasks), Calculator and Weather share the independent kos-apps
repository; ListenFree retains its own repository. The compatibility app installer
selects Flatpak bundles approved by the signed catalog by default, with source builds explicitly selected
through `--backend=source`. ListenFree is explicitly selected. It does not
migrate legacy players or change MIME/default-app associations.

```text
NextKde/
├── shell/                    Quickshell configuration root
│   ├── shell.qml
│   ├── desktop/              UI feature modules
│   └── native/               shell-owned QML native plugins (SurfaceShape, Spatial3D)
├── apps/                     settings, lockscreen and retained sddm theme
├── widgets/                  bundled desktop and Dock widget packages
├── shared/
│   ├── qml/                  portable controls
│   └── contracts/            platform JSONL contract and data schemas
├── services/                 long-running process owners
│   ├── ai/                   portable C++ local inference library (kos-ai)
│   └── data-service/         Go metrics/history/desktop service
├── platform/                 kos-platform C++/Qt daemon
├── kwin/                     project-owned KWin plugins, bridge script, and glass
├── packaging/                systemd, desktop files, and the nix packages
├── tools/kosctl              lifecycle entry point
├── tools/lib/                shared paths, utility discovery and authorization
├── tools/lib/dependencies/   mode selection, package recipes and provisioning
├── tools/lib/build/          CMake caches, core compilation and KWin builds
├── tools/lib/diagnostics/    read-only build, desktop and KWin probes
├── tools/lib/deployment/     user files, Fcitx5, KWin plugins, Plasma and lock screen
├── tools/lib/runtime/        user units, Shell and Settings launchers
├── tools/lib/nix/            flake builds, user deployment and status
└── docs/                     architecture and operational docs
```

## Dependency direction

```text
apps/settings ── Shell IPC ──► Quickshell
Quickshell ── JSONL sockets ──► kos-platform / kos-data-service
kos-platform ── D-Bus/argv ──► KDE, KWin, NetworkManager, PipeWire, BlueZ
kos-platform ── bounded JSONL ──► kos-ai-worker ──► kos-ai ──► ONNX Runtime / OpenCV
```

`apps/settings` never imports `shell/desktop`; it uses the narrow
`IpcHandler` endpoints exposed by the shell. Shell QML does not parse system
command output. It consumes `PlatformClient.qml` and `DataClient.qml`, which
queue requests and correlate responses by `requestId`.

`shared/qml` contains portable Qt Quick controls and shell-specific adapters.
The `colorize` JS algorithms are portable; Shell adapters use Quickshell image quantization.
Standalone applications must avoid importing Shell-specific adapters. Shared components
must not import `shell/desktop` feature modules. `shared/contracts` is the source of truth for protocol
versions, error codes, and default shortcut definitions.

## Runtime products

| Product | Lifecycle | Responsibility |
| --- | --- | --- |
| Quickshell (`qs -c kos`) | interactive | visual shell surfaces and presentation models |
| `kos-platform` | systemd `--user` resident | live desktop integration, privileged adapters, and bounded AI worker supervision |
| `kos-ai-worker` | lazily started child process | isolated local model download, CPU inference, and depth cache; exits after 15 idle seconds |
| `kos-data-service` | systemd `--user` resident | telemetry, activity ledger, desktop snapshots, weather cache |
| `kos-settings` | on demand | settings UI; communicates with Shell IPC only |
| Independent `kos-calendar`, `kos-calculator`, `kos-weather`, `listenfree` | on demand; externally built/installed | Qt Quick applications owned by their repositories; Calendar includes integrated Reminders; ListenFree is explicitly selected |
| Independent `kos-pim-service` | D-Bus activated; externally built/installed | Calendar-owned storage and reminders; core widgets read its bounded identity-bound summaries without activating it |
| KWin effect `.so` files | KWin managed | compositor effects, independent plugin IDs |

The old `helpers/` category is intentionally gone. A short-lived utility is
either a `tools/` script or an internal operation in `kos-platform`; a
long-running owner belongs in `services/`. This avoids duplicated lifecycle,
logging, and IPC code while preserving host boundaries that cannot be merged.

## State and installation

The [CLI](../tools/kosctl) dispatches version, source selection and window button commands before
loading the Bash modules. Other commands load [fixed module groups](KosctlModularizationPlan.md#command-boundaries)
before their first write. The [dependency manager](../tools/lib/dependencies/manager.sh) reports the
selected backend to `doctor`. Only native install and plugin rebuild commands load a package recipe,
and only when an automatic adapter matches. Only native builds prepare a writable scratch directory.
The [flake module](../tools/lib/nix/flake.sh) deploys the selected Nix output through the shared
user deployment code. NixOS configuration owns system plugins.

For source installs, `./tools/kosctl install` checks the desktop and builds before staging KWin plugins.
The previous plugin manifest and required deployment inputs are checked before user files change.
[User deployment](../tools/lib/deployment/core.sh) installs under `~/.local`, copies the Shell to
`~/.config/quickshell/kos` and enables the units without restarting them. The [plugin publisher](../tools/lib/deployment/kwin-files.sh)
checks the staged content, publishes new files under `/usr` and updates its manifest. `kwin-rebuild`
ends here. A full install continues with [window defaults](../tools/lib/deployment/kwin.sh),
[Plasma takeover](../tools/lib/deployment/plasma.sh) and the installation record.
The [optional lock screen](../tools/lib/deployment/lockscreen.sh) shares the Plasma shell package.

Installation and removal omit `kwriteconfig6 --notify` entirely. It is a flag, so appending `false`
still sends a configuration change notification. KWin picks up new binaries on login or reboot.
`./tools/kosctl start` explicitly restarts user services. The [launch module](../tools/lib/runtime/launch.sh)
runs the source Shell with `run` or the deployed configuration with `run installed`. `dev` requires both
service sockets. `dev settings` requires the platform socket and sets `KOS_SHELL_DIR` to the same
checkout as the Settings QML.

Every launch mode shares one pinned state directory
(`$XDG_STATE_HOME/quickshell/kos`), so user data such as dock pins and launcher
icons is independent of how the shell was started. The data service keeps its
existing state root under
`$XDG_STATE_HOME/quickshell/shell-data-service` so an architecture migration
does not erase preferences or history. `kosctl uninstall` removes binaries,
units, and shell files but leaves those state directories intact.

### systemd user units

[Service management](../tools/lib/runtime/services.sh) registers three `systemd --user` units, generated from
`packaging/systemd/` (and, for `kos-data.service`, from
`services/data-service/systemd/kos-data.service.in` — the unit lives next
to the service it starts) into `~/.config/systemd/user/`. All three are
`PartOf=graphical-session.target` (so logout stops them cleanly) and
`WantedBy=graphical-session.target` (so each login starts them again —
`default.target` would only start them once at boot).

| Unit | Description | ExecStart |
| --- | --- | --- |
| `kos-shell.service` | Quickshell desktop shell: the dock, launcher, bar, notifications, and every visual surface. `--no-duplicate` exits if an instance is already running; `-c kos` loads `~/.config/quickshell/kos`. `KillMode=process` stops only the main `qs` process so desktop apps it launched via `QProcess::startDetached()` survive a restart, and `QS_DISABLE_FILE_WATCHER=1` disables hot-reload of the installed config. | `/usr/bin/qs --no-duplicate -c kos` |
| `kos-platform.service` | C++ platform daemon: KWin bridge, live window events, thumbnails, and privileged host adapters. Loads the bridge QtScript from `~/.local/share/kos/platform/kwin/window-bridge.js`. | `~/.local/libexec/kos-platform daemon` |
| `kos-data.service` | Go data daemon: telemetry, activity ledger, and desktop-directory snapshots served on `$XDG_RUNTIME_DIR/kos-data.sock`. | `~/.local/libexec/kos-data-service` |

`kos-shell.service` stops by running `qs kill --pid "$MAINPID"` and then waiting
for that PID to exit. The explicit wait covers Quickshell 0.3.0, whose kill
command returns before the process is gone. This runs ordinary QML destruction
handlers before systemd's fallback SIGTERM; it is also the path used by
`systemctl restart` and logout. `TimeoutStopSec=10s` bounds the ExecStop step;
if the IPC stop fails or hangs, systemd falls back to SIGTERM, which cannot run
QML teardown. An actual process crash never reaches the handler, so the widget
crash guard still pauses packages that really fail.

The shell requires the platform daemon (`Requires=kos-platform.service`) and
wants the data daemon (`Wants=kos-data.service`). All three wait on
`plasma-kwin_wayland.service` because Plasma marks `graphical-session.target`
active before the Wayland socket is ready; starting earlier aborts with
`could not connect to display`. Inspect them with
`systemctl --user status kos-shell kos-platform kos-data` and
`journalctl --user -u kos-shell.service -f`.

### Optional application contract

Applications are optional companions, not dependencies of the Quickshell
desktop path. When an application platform has a top-level CMake build, every
application option must default to `OFF`; its documented build preset or
command enables only the requested application and its direct dependencies.
Building, installing, or running the Shell must neither build nor install an
optional application.

An application-owned service must be activated on demand by that application
or through D-Bus activation. It must not install a session autostart entry by
default. Calendar and its integrated tasks therefore use the D-Bus-activated PIM service;
Music keeps playback in its application process.

Optional services are enhancements, never a single point of failure for an
existing Shell feature. Shell weather remains an operation set in core
`kos-data-service`, with its own Open-Meteo policy and persisted cache. The
independent Weather application instead owns its private `kos-weather-backend`;
it neither installs nor activates a core data service. Shell consumers retain
complete conditions while the core service reconnects and expose unavailable/error state.

`apps/settings/` is the first application. The gear exposed by the top bar or
Dock-hosted status area starts its process through `DesktopAppLauncher`; it
never loads Settings UI into the Quickshell process.

Calendar (including tasks), Calculator, Weather and ListenFree are maintained in independent
NextKde repositories, including their runtime, PIM and app-specific tests; see
[applications](../apps/README.md). They never import `shell/desktop`.
Calendar owns the versioned PIM D-Bus service; Weather owns its private backend;
ListenFree exposes ordinary MPRIS integration. Extracted application sources are
not retained in core. Core reads [widget summaries](app-store/WidgetIntegration.md) through
the platform daemon. The [signed catalog](app-store/SignedCatalog.md) pins
package hashes and requires developer signatures for entries with a publisher.

## Code-review rules

Shell QML and Settings must not directly execute desktop-integration or
system-control commands, or access desktop integration APIs. Reject changes
that invoke `qdbus6`, `kwriteconfig6`, `nmcli`, `wpctl`, `bluetoothctl`,
`systemctl`, `gio`, or similar host commands from QML. Add a bounded, versioned operation to
`shared/contracts/platform.v1.md` and implement it in `kos-platform`; use
`PlatformClient.qml` from Shell QML and an `IpcHandler` endpoint from Settings.
The review must also cover the unavailable-daemon path and document the user
visible fallback or retry behavior.

Existing atomic writes of a module's own configuration under
`Quickshell.stateDir` are a narrow legacy exception, not a pattern for new
desktop integration. Keep them local to configuration persistence and plan
their service-owned replacement separately.

## Testing layers

Tests use CTest `LABELS` to describe their runtime dependencies.
`tools/run-tests.sh` configures and builds the suite; CI uses `--build-only`
then runs each group independently so one failure does not suppress the rest.
Run desktop integration checks in a virtual machine.

| Label | What it covers | Needs | Runs in CI |
|---|---|---|---|
| `data` | service and application core tests | compiler, Go, optional application dependencies | registered tests; optional suites are not guaranteed |
| `platform` | daemon startup, isolated D-Bus integration and protocol contracts | node, python, private D-Bus sessions | yes |
| `logic` | shell computations, source contracts and translation catalogs | node, python, some offscreen QML | yes |
| `ui` | QML behavior and desktop flows | QML runtime; desktop flows need a compositor | only tests also labelled `headless`; add that label to every suite that runs without a compositor |
| `headless` | Settings, shared controls, Dock, notification, glass, lyrics and lockscreen regressions | offscreen Qt, KDE QML modules and private D-Bus sessions | yes |

```sh
# Run these in the test VM:
./tools/run-tests.sh                    # data (default)
./tools/run-tests.sh --layer platform
./tools/run-tests.sh --layer headless
./tools/run-tests.sh --all              # includes compositor-dependent flows
```

`.github/ci-tests.json` lists the tests that must register in the CI environment.
`tools/ci/ci_tests.py inventory` compares that list with CTest discovery after the
build. Missing dependencies, disabled tests, missing executables and incorrect
labels fail the check. Newly registered tests with the selected labels also run
automatically; add mandatory tests to the manifest to guard their registration.

Each group writes its own JUnit XML and log. `tools/ci/ci_tests.py report` compares
those results with the discovered inventory, reports passed/failed/skipped/missing
counts in the Actions summary, and fails for incomplete or skipped coverage.
Actions uploads the inventory, reports and build diagnostics even after a failure.
A green run covers these groups, not compositor integration, ListenFree or every
optional application suite.

The `kos-data-service.go` test needs `GOCACHE` pointed at a warm cache to stay
fast: compiling the Go standard library cold takes well over a minute, against
about a second warm. `services/data-service/CMakeLists.txt` passes an absolute
`GOCACHE`, so exporting one from a wrapper script has no effect — CI caches
`.build/tests/services/data-service/go-test-cache`, which is the directory the
ctest entry point actually uses.

KWin compatibility uses three complete SDK jobs (6.6, 6.7 and 6.8). Each builds and
links the root plugins and Glass, runs offline bridge regressions and checks official API headers.
Container GPU skips require VM coverage. Live compositor loading, rendering and platform-specific
installation checks remain separate VM acceptance; see [Releasing](Releasing.md).

## Change strategy

Directory moves, platform daemon, Shell client migration, data-service
migration, build/install tooling, and documentation are separate commits. Each
stage is buildable or has an explicit external prerequisite called out in its
commit validation. This keeps rollback and review boundaries clear during the
one-time cutover.

Changes to `data` or `platform` layer tests must keep those layers green, and
a pull request that touches them should say which layers were run.
