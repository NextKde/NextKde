# Development plan for modularizing kosctl

[简体中文](KosctlModularizationPlan.zh-CN.md) · [Requirements and acceptance criteria](KosctlModularizationRequirements.md) · [Development guide](Development.md)

**All six phases are implemented in the working tree. Verification is pending review.**
The baseline is `261a9f9e` plus the distribution changes. The [verification record](#verification-and-rollback)
distinguishes earlier checks from the remaining work on this revision.

## Command boundaries

The follow-up to [#524](https://github.com/NextKde/NextKde/issues/524) keeps the six directories.
The entry point loads a fixed set of modules for each command before it writes files. Missing,
empty, unreadable or malformed required scripts stop the command and identify the path. An unrelated broken
module should leave diagnostics, development and recovery available.

| Command | Modules and inputs |
| --- | --- |
| `doctor` | Report the selected backend and check interfaces through diagnostics and shared CMake configuration. Skip package recipes, deployment and authorization. |
| `build` | Use core build and CMake helpers. Only plugin builds need KWin build and SDK helpers. |
| `install` | Pass the source or Nix layout explicitly to user deployment. Native installation passes the Quickshell executable checked after provisioning. |
| `kwin-rebuild` | Load the native build and plugin file publisher. Leave desktop, window defaults and services alone. On NixOS direct the user to the flake. |
| `start`, `run`, `dev` | Start checks the session and restarts installed services. Run and dev use the launcher independently of the installer. |
| `uninstall`, `uninstall lockscreen` | Recovery needs no build or package modules. Independent skin removal loads only the common, Plasma and lock screen helpers. |
| `nix-status` | Read local state using the common and flake helpers, including from a read-only store. |

The modules share a Bash process. `run_dependency_command` owns the `deps` associative array and the
staged plugin paths, digests and modes for one command. The manager records the requested mode,
effective backend, selection reason and system identity. Falling back to manual setup preserves an
automatic preference. The build keeps its ABI and clean flag local.

## Phase 1. Shared utilities and dependency adapters (R1–R3, R6)

The [entry point](../tools/kosctl) dispatches update, version and window button commands before loading
[common helpers](../tools/lib/common.sh). Operations that can write system packages or plugins load
[authorization](../tools/lib/privilege.sh). The [dependency manager](../tools/lib/dependencies/manager.sh)
loads at most one adapter for a native install or plugin rebuild. Debian and Ubuntu share [APT](../tools/lib/dependencies/debian.sh).
Manual mode and NixOS skip all four adapters. The [Nix package](../packaging/nix/kosctl.nix) copies the module tree alongside the entry point.

Adapters declare `adapter_core_packages`, `adapter_kwin_packages`, `adapter_fcitx_packages` and
`adapter_install_command` as arrays. The Fcitx5 group may be empty. The manager checks the selected
adapter's arrays and query functions before provisioning. The [test fixture](../tools/tests/kosctl_fixture.py)
reads the same arrays through Bash, preserving package alternatives and argument boundaries.

1. Inventory commands, early dispatch, environment overrides and shared variables. Capture CLI behavior for missing and damaged records, explicit overrides and invalid options.
2. Adapt fixtures such as the [dependency mode tests](../tools/tests/test_kosctl_dependency_modes.py) that copy or extract code from a single file. Copy the entry point and modules with their relative paths intact. Redirect system paths only in test copies. Pass the existing implementation first.
3. Extract paths and authorization helpers, then mode reading, selection, package lists and provisioning. Preserve the mode context of `run_dependency_command` in the manager. Share APT logic and handle manual mode without an empty adapter.
4. Stub commands for current recipes, unknown systems, multiple or missing tools, manual mode and retries after failed provisioning. Compare queries, authorization counts and call order. Exercise invocation from another directory, missing modules and the update agent.

**Exit criteria.** Pass dependency mode, build dependency, Debian, Fedora, openSUSE and update agent regressions. An unmatched system with DNF must issue no Fedora package queries.

## Phase 2. Diagnostics and plugin compatibility (R2, R4)

[Doctor](../tools/lib/diagnostics/doctor.sh) combines three independent checks.

- [Build probes](../tools/lib/diagnostics/build.sh) use a temporary directory and call the shared `configure_projects`.
- [Desktop checks](../tools/lib/diagnostics/runtime.sh) report Qt, Plasma, Quickshell, session D-Bus and user service status.
- [KWin probes](../tools/lib/diagnostics/kwin.sh) distinguish the target and running compositor, SDK declaration, staged and installed ABIs, and session loading. Build modules write stamps. The deployment modules call the probes before publishing plugins.

The [CLI tests](../tools/tests/test_kosctl_dependency_modes.py) cover an unreachable bus, user manager failures, Wayland and X11 sessions, and continued reporting after an SDK conflict.
The [KWin tests](../tools/tests/test_kosctl_kwin_abi.py) load the probe module directly. Compare exit codes and both output streams for automatic and manual diagnosis, ignoring only temporary paths and CMake timings.

## Phase 3. Builds and caches (R3, R4)

[CMake helpers](../tools/lib/build/cmake.sh) handle core and Glass configuration, Fcitx5 artifact state and cache management for both diagnostics and builds.
Remove the old input stamp before reconfiguration and write it only on success so reverting options after a failed configure still retries.
The [openSUSE adapter](../tools/lib/dependencies/opensuse.sh) supplies package versions. The dependency manager passes the signature to the cache helper.

[Core build orchestration](../tools/lib/build/core.sh) covers full builds and plugin-only rebuilds.
[KWin build helpers](../tools/lib/build/kwin.sh) detect ABI changes and compile plugin targets and Glass.
Read the SDK ABI before configuration and again afterward because CMake can select a different SDK.
An ABI change forces reconfiguration and cleaning of both trees. The SDK selected by the completed
configuration governs core cleaning, Glass reconfiguration and cleaning, and the recorded ABI.
Record the ABI only after the plugin targets and Glass succeed. Remove an old stamp if the ABI is unknown.
The entry point sequences the build and deployment modules.

## Phase 4. User deployment and services (R1, R5)

[User deployment](../tools/lib/deployment/core.sh) checks required artifacts, optional targets, QML sources,
deployment helpers and service templates before backing up and replacing runtime trees.
The caller passes the artifact root and the `source` or `nix` layout explicitly. Source installation
also passes the Quickshell executable resolved and checked after dependency preparation.
[QML deployment](../tools/lib/deployment/qml.sh) owns Settings, shared assets, Shell and default widgets, including the partial update path for `deploy`. Both paths run the same Python 3 helper.
[Fcitx5 deployment](../tools/lib/deployment/fcitx.sh) preserves the optional panel behavior from [#518](https://github.com/NextKde/NextKde/pull/518).
If the build enables the panel but the library is missing, installation stops before backup. Disabling the target removes only the NextKDE adapter and preserves other addons and input method settings.

[The user service module](../tools/lib/runtime/services.sh) generates or copies the three core units.
`install` reloads the unit definitions and enables the units without restarting processes. After checking the session, `start` explicitly restarts the units, including inactive ones.
Uninstall disables services first and removes user files after desktop restoration and system plugin handling. User state remains intact.

[Deployment regression tests](../tools/tests/test_kosctl_user_deployment.py) run the CLI in an isolated prefix, capture service commands and cover optional targets and Nix artifact layout.
A failed copy or unit registration must prevent system plugin installation, desktop takeover and success recording.
Call `deploy_artifacts` as a standalone command to preserve Bash error propagation.

## Phase 5. System plugins and desktop restoration (R4, R5)

The [plugin file module](../tools/lib/deployment/kwin-files.sh) validates the stage. Full installation checks
the previous manifest and required system tools before replacing user files, then checks the manifest
again at publication. Authorization remains at the system write. If authorization fails, user files
and enabled unit definitions may already be updated. The installer stops before desktop takeover
and success recording. Runtime backup retains the previous release record and removes its active copy.
If deployment fails, the CLI prints a retry command with the original dependency preference.
The CLI records paths, modes and digests in memory before user deployment. Only system utilities run under sudo.
They copy bytes from stdin to root-owned files beside the targets, check the digests and rename the files.
The previous files remain available for rollback until the new manifest is in place. Active SELinux uses
`cp -Z` and, when available, `restorecon` on the final paths.

[KWin configuration](../tools/lib/deployment/kwin.sh) saves the blur preference and invokes Settings for window defaults.
Installation and removal write next-session settings without notifying KWin. `kwin-rebuild` stops after file publication.
[Plasma deployment](../tools/lib/deployment/plasma.sh) preserves the previous shell choice and migrates desktop wallpaper.
It verifies restoration before deleting the package. [Lock screen removal](../tools/lib/deployment/lockscreen.sh)
keeps the desktop shell while core is installed.

The [system deployment tests](../tools/tests/test_kosctl_system_deployment.py) exercise denied authorization, invalid staging,
changed content, failed publication, restoration and retries. The [window tests](../apps/settings/tests/windows/config.cpp)
cover animation preferences across install and removal.

## Phase 6. NixOS, development modes and full regression (R1–R6)

The [flake module](../tools/lib/nix/flake.sh) shares one build command between `nix build` and `nix install`.
Installation resolves the result once and checks package inputs before user deployment. NixOS owns system plugins.
Only native builds prepare compiler scratch directories, so `nix-status` can run from the read-only store.
The [launch module](../tools/lib/runtime/launch.sh) owns `run`, `dev`, `dev settings` and the effects settings launcher.
See the [architecture map](ProjectArchitecture.md#state-and-installation) for command boundaries.

[CLI tests](../tools/tests/test_kosctl_runtime.py) cover sockets, launch paths, argument boundaries and Nix commands.
[Source selection tests](../tools/tests/test_source_release.py) switch between a standalone selector and a modular checkout.
The [source release job](../.github/workflows/tests.yml) exercises the checkout, exported files and update agent.
The [Nix packaging check](../packaging/nix/check.nix) compares the module tree against the flake input and checks
the wrapped CLI, installed identity, store update refusal, Settings assets and lock screen installation and removal.

## Verification and rollback

Earlier phase 5 checks on Arch Linux with KWin 6.8.2 used an isolated prefix, a private bus and a new
`kwin_wayland --virtual` process. Publication and removal covered 12 files. With default llvmpipe settings,
`glass`, `kos_bridge` and `kos_context_menu_input` loaded. KWin reported both animation effects unsupported.
With `KWIN_EFFECTS_FORCE_ANIMATIONS=1` the dock animation also loaded. Explicitly enabling `stageanim13`
before startup loaded all five effects and the decoration. The default desktop session was left running.

**Pending after review.** Rerun the following on the final tree in a dedicated guest or hosted CI.
Check registration against the [CI inventory](../.github/ci-tests.json) and run the source release and Nix packaging jobs.

```sh
bash -n tools/kosctl
bash -n tools/maintenance/purge-kos.sh
find tools/lib -type f -name '*.sh' -print0 | xargs -0 -n 1 bash -n
python3 platform/tests/test_contract.py
python3 tools/ci/check-docs.py
./tools/run-tests.sh
./tools/run-tests.sh --layer logic
./tools/run-tests.sh --layer platform
python3 tools/ci/ci_tests.py inventory
python3 -m unittest discover -s tools/tests -p 'test_*release*.py'
python3 tools/tests/test_update_agent.py
python3 tools/tests/test_shell_qml_deploy.py
bash apps/lockscreen/tests/theme-resolution/run.sh
```

Verify ownership, modes and final labels on an enforcing Fedora guest with `matchpathcon -V`. Check that a
non-SELinux install omits `-Z`. Run `./tools/run-tests.sh --all` in Plasma Wayland with the candidate installed.
Log out and back in or reboot before checking plugin loading. Check services, both development modes,
desktop takeover, removal and recovery. Record NixOS runtime coverage separately from package checks.
For other distributions exercise only the shared fallback.

If a phase changes command behavior or authority, pause migration. Restore its entry point, modules and tests together to the last passing revision.
Repeat the failing case and baseline. Recover deployed systems separately using installation records. Reverting source leaves system writes in place.
