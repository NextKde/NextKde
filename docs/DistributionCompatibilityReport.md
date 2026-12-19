# Arch Linux Plasma Wayland compatibility report

[简体中文](DistributionCompatibilityReport.zh-CN.md) · [Compatibility policy](DistributionCompatibilityPolicy.md) · [Installation guide](GettingStarted.md)

Recorded on 2026-12-12 for the Arch Linux guest used for Phase 4 verification. This report
records the scope that was actually checked. It does not turn a successful build or service
start into an unqualified desktop compatibility claim.

## Scope and evidence boundary

The target was an Arch Linux rolling x86_64 guest running Plasma Wayland. The checkout used
revision `261a9f9e7227aac7fdabebcba5d60fe1c9da6bd8`, with the installed revision record marking
the source tree as dirty because it contained the working changes under test.

The report separates these results.

| Scope | Result | Evidence boundary |
| --- | --- | --- |
| Dependency configuration | `Passed` | CMake configured the core and KWin-related projects with the required interfaces |
| Source installation | `Passed` | `kosctl install --deps=manual` completed for the recorded checkout |
| User services and Shell initialization | `Passed` | The three services were active and their logs contained the expected initialization messages |
| KWin SDK and installed plugin ABI | `Passed` for the checked plugins | ABI matching was checked separately from whether each plugin was loaded or active |
| Desktop and Settings | Passed | Visible after waking and unlocking the session |
| Fcitx5 | Passed | Unicode candidate selection in GTK 3 via XWayland/XIM |
| Automated layers | Passed | platform 27/27, logic 87/87, data 7/7 |
| Removal | Passed in isolation | User files and Plasma selection only |

Under the policy, this evidence does not justify marking the whole Arch combination
`Officially Tested`. The verified claims are limited to the scopes listed above.

## Arch environment and source revision

| Item | Recorded value |
| --- | --- |
| Distribution | Arch Linux rolling |
| Architecture | x86_64 |
| Plasma | 6.8.2 |
| KWin | 6.8.2 |
| Qt | 6.12.0 |
| Quickshell | 0.3.2 |
| Session | Plasma Wayland |
| Wayland display | `wayland-1` |
| Session D-Bus | `/run/user/1000/bus` |
| OpenGL renderer | llvmpipe, LLVM 23.1.4, 256 bits |
| Virtual display | SPICE with virtio-vga 2D display |
| Installed source root | `/home/nextkde/verify/firefish-distribution-support` |
| Installed revision | `261a9f9e7227aac7fdabebcba5d60fe1c9da6bd8` |
| Recorded dependency mode | `manual` |

The installed record was `/home/nextkde/.local/share/kos/release.json`. It recorded version
`0.1.0-dev`, the revision above, `dirty: true` and `dependencyMode: manual`.

## Dependency diagnosis and installation

The following commands were run in the guest checkout.

```sh
./tools/kosctl doctor --deps=manual
./tools/kosctl install --deps=manual
```

Manual mode completed without distribution-specific package queries or automatic package
installation. CMake found the required interfaces for Qt 6, KF6, KWin, KDecoration3, Wayland,
Vulkan, OpenGL, GTK 3, GTK 4, Fontconfig, LibArchive, ECM, `pkg-config`, Wayland scanner,
Fcitx5Core and Fcitx5ModuleDBus.

The diagnostic reported three optional runtime integrations as unavailable.

- `bluetoothctl`
- `brightnessctl`
- `cliphist` clipboard history

These warnings affect their corresponding integrations. They did not establish a core build or
desktop incompatibility.

## Build and deployment result

The normal source installation path completed in explicit manual dependency mode. The installed
record preserved that mode for later operations. The deployment retained the existing privileged
boundary for system KWin plugin writes while manual mode avoided package-manager provisioning.

This result verifies the dependency-based path on the recorded Arch guest. It does not verify
every optional integration or every KWin effect in the current session.

## User services and Plasma Wayland session

All three KOS user services were active after installation.

| Service | Result |
| --- | --- |
| `kos-platform.service` | `Passed`, active |
| `kos-data.service` | `Passed`, active |
| `kos-shell.service` | `Passed`, active |

The session provided Plasma Wayland, a session D-Bus at `/run/user/1000/bus` and a Wayland
display at `wayland-1`. These checks establish the service and session prerequisites used by the
default startup path.

## Settings process

The Settings process was running as `kos-settings`. Its QML entry point came from the installed
path `/home/nextkde/.local/share/kos/settings/main.qml`.

## Desktop after reboot

Installation finished at 22:19. The guest booted at 22:23 and the Shell logged
`Configuration Loaded` at 22:23:43. The first black captures were inconclusive.
After waking Virtual-1 and unlocking the Plasma session, Spectacle showed the top bar,
Dock, wallpaper and Settings theme page. A temporary text file appeared as a desktop
icon and was removed after inspection.

## Fcitx5 status

The Fcitx5 process was present as `/usr/bin/fcitx5`. The inspected installation contained the
Fcitx5 libraries, the KDE Input Method Panel applet, panel helpers and the addon metadata for the
Wayland and Wayland input-method frontends.

`fcitx5-diagnose` reported 20 enabled addons, including KDE Input Method Panel, Wayland and
Wayland Input Method Frontend. It found the addon libraries and reported no
`~/.config/fcitx5/crash.log`. The current input-method configuration contained `keyboard-us`.

| Check | Status | Boundary |
| --- | --- | --- |
| Fcitx5 process | `Passed` | `/usr/bin/fcitx5` was running |
| Fcitx5 addon libraries and metadata | `Passed` | Required inspected files were installed and enabled |
| KDE Input Method Panel installation | `Passed` | The Plasma applet and panel helpers were present |
| Candidate interaction | Passed | GTK 3 entry via XWayland/XIM |

With the NextKDE popup enabled temporarily, Ctrl+Alt+Shift+U followed by `smile`
opened Unicode search. The Shell reported five visible candidates. Enter committed
the selection and the count returned to zero with the panel hidden. The popup was
then switched back off. Native Wayland input and Pinyin remain untested.

The diagnostic was launched from an SSH shell. Its empty `DISPLAY`, empty `WAYLAND_DISPLAY`,
missing input-method environment variables and unidentified desktop environment describe that
diagnostic context. The log message
`Input method is trying to show itself but without a context. Aborting.` occurred without an
input context. It is recorded as a log observation and does not by itself show that the #518
Fcitx fix failed.

## KWin ABI and plugin compatibility

The running compositor reported KWin 6.8.2, Qt 6.12.0, Wayland operation mode, the `kos_decoration`
decoration plugin, OpenGL ES compositing and the llvmpipe renderer. The SDK and installed plugin
checks reported ABI `6.8.2` for the checked plugins.

The columns below intentionally separate ABI compatibility, installation, loading and current
activation.

| Plugin | ABI relation | Installed | Loaded in the current session | Current active state |
| --- | --- | --- | --- | --- |
| `kos_bridge` | Matched | Yes | Yes | Yes |
| `kos_context_menu_input` | Matched | Yes | Yes | Yes |
| `glass` | Matched | Yes | Yes | No, absent from the current active list |
| `kos_dock_window_animation` | Matched | Yes | No | Unconfirmed |
| `stageanim13` | Matched | Yes | No | Unconfirmed |
| `kos_decoration` | Matched for the running decoration plugin | Yes | Used by the running KWin decoration path | Decoration role is active |

The current active list included `kos_context_menu_input`, `kscreen` and `kos_bridge`. The
additional loaded effects included `shakecursor`, `outputlocator`, `colorpicker`, `zoom`,
`screenedge`, `glass`, `windowview`, `tileseditor`, `overview`, `highlightwindow`, `systembell`,
`kscreen` and `kos_bridge` as reported by the session inspection.

`kosctl doctor` separately reported that `kos_dock_window_animation` and `stageanim13` matched
the target KWin ABI and were not loaded in the current session. KWin also logged a metadata warning
that the `stageanim13` plugin explicitly states an `Id` in its embedded metadata. That warning is
recorded separately from ABI compatibility and is not evidence of an ABI mismatch.

KWin listed both unloaded effects but returned `false` for each via
`qdbus6 org.kde.KWin /Effects isEffectSupported EFFECT_ID`. This limits animation
coverage to discovery on this llvmpipe session. Neither effect was forced to load.

## Coredump records

Coredumps were queried and retained in the report even though the current KOS user services were
active. The records below were classified by command and boot ID.

| PID | Command | Time or boot | Classification |
| --- | --- | --- | --- |
| 14273 | `quickshell --path /tmp/kos-status-panels-eechk3nl --no-color` | 2026-12-12 00:25:58, boot `32fe27e...` | `Historical record`, temporary status-panel session, outside the current KOS services |
| 35552 | `quickshell --path /tmp/kos-status-panels-5odhw9k_ --no-color` | 2026-12-12 21:34:44, boot `44b7787...` | `Historical record`, temporary status-panel session, outside the current KOS services |
| 2349 | `plasmashell --version` | 2026-12-12 22:30:03, current boot | `Historical record`, independent version command with signal 6 |
| 4889 | `plasmashell --version` | 2026-12-12 22:41:03, current boot | `Historical record`, independent version command with signal 6 |

The current boot ID was `efd30183-d2bc-4457-95c8-7fcf242d3966`. Previously observed records for
PIDs 35826, 35828, 36090, 36092 and 4768 were retained as `Historical or unclassified record`
because their ownership was not established in the current investigation. The available evidence
does not attribute these records to `kos-shell.service`, and an active service must not be used to
hide them.

## Test recovery and removal

Both platform failures and 63 logic failures occurred before Node.js 26.13.1-2
could start. The guest has OpenSSL 3.6.5-1. We extracted only `libcrypto.so.4`
and `libssl.so.4` from the pacman-verified OpenSSL 4.1.1-1 package into
`~/.local/opt/nk-node/lib`. The guest's private `bin/node` launcher prepends
that directory to `LD_LIBRARY_PATH` and executes `/usr/bin/node`, preserving
Node's executable path for child tests. System Node still needs those libraries.
Repeat the three passing layers on this guest with

```sh
export PATH="$HOME/.local/opt/nk-node/bin:$PATH"
cmake -S . -B .build/tests -DKOS_NODE_EXECUTABLE="$(command -v node)"
./tools/run-tests.sh --layer platform
./tools/run-tests.sh --layer logic
./tools/run-tests.sh --layer data
```

In a Bubblewrap sandbox with a copied home fixture and no session bus,
`kosctl uninstall` cleared the Plasma ShellPackage override and removed the
copied shell package, units and release record while retaining a state marker.
Live service removal and privileged plugin removal remain untested.

## Other Linux distributions

This run covers Arch only. Other distributions outside the maintained set use the [manual workflow](GettingStarted.md#other-linux-distributions).

## Reproduction commands and evidence references

Run the following from the matching checkout and the logged-in desktop user session.

```sh
./tools/kosctl doctor --deps=manual
./tools/kosctl install --deps=manual
systemctl --user is-active kos-platform.service kos-data.service kos-shell.service
fcitx5-diagnose
fcitx5-remote -n
```

For a new KWin plugin build, verify the SDK and installed plugin ABI first, install through the
normal privileged path, then log out and back in or reboot. Do not hot-replace a KWin plugin in a
running compositor.

Temporary screenshots, logs and session probes are under `tmp/distribution-phase4/` and are not
part of the durable documentation tree.
