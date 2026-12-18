# Development plan for dependency-based installation

[简体中文](DistributionSupportPlan.zh-CN.md) · [Compatibility policy](DistributionCompatibilityPolicy.md) · [Requirements and acceptance criteria](DistributionSupportRequirements.md)

Separate common compatibility checks from optional package installation. Phase 1 adds the shared
checklist and CMake diagnostics. The later phases cover package installation, deployment checks
and target system tests. Requests [#483](https://github.com/NextKde/NextKde/issues/483) and [#484](https://github.com/NextKde/NextKde/issues/484) use the shared manual path.

## Current gaps

The baseline is [kosctl](../tools/kosctl) at `61914e40`.

- `doctor` and `ensure_build_dependencies` independently select package lists by available commands.
  With only `eopkg`, they skip package checks. The `dnf` branch queries Fedora names. Both core
  installation and `kwin-rebuild` can request package installation on that basis.
- `build` does not install packages, but `refresh_opensuse_cmake_configuration` decides whether
  to query openSUSE dependencies based solely on the presence of `zypper`.
- `doctor` detects some version and ABI issues. It can mistake different package names for missing
  dependencies. The compositor version probe falls back to the header version, which cannot establish
  that the running compositor matches the plugins.

## Phase 1. Verify build requirements first (R1, R2)

`doctor` now configures the core and Glass projects in temporary build directories using the
same configuration functions as `build`. It reports CMake's original errors, including
`pkg-config` failures, and leaves the normal build cache available to `build`.

1. Review the [checklist](GettingStarted.md#1-install-requirements), [root build](../CMakeLists.txt),
   [Settings](../apps/settings/CMakeLists.txt), [platform](../platform/CMakeLists.txt),
   [data service](../services/data-service/go.mod) and [Glass](../kwin/glass/CMakeLists.txt).
   Identify required targets, minimum versions, optional features and runtime needs per build option.
   A distribution package list can include more than the minimum requirements.
2. Reuse CMake `find_package`, imported targets and `pkg-config` checks. Share requirements between
   diagnostics and builds and honor custom search paths. Run configuration probes in a separate
   temporary directory to preserve build caches. Keep the first original error.
3. Test both directions. Vary the system identity, package tools and package names while keeping the
   dependencies fixed. Expect identical build decisions. With the identity fixed, hide a required
   development interface, such as GTK 3's `pkg-config` metadata, or provide an incompatible version.
   Expect diagnostics to name the component.

## Phase 2. Isolate optional package installation (R2, R3, R6)

The implementation uses `--deps=manual` and `--deps=auto` for source deployment.
The core install records the preference for CLI and Settings updates. The standalone build
uses CMake directly. Deployment follows the optional Flatpak and Fcitx5 targets from that build.

1. Centralize package handling in `tools/kosctl`. Preserve the declarative NixOS path. On other systems,
   honor explicit manual setup before automatic selection. Use a consistent manual option for
   `doctor`, core `install` and `kwin-rebuild`. Cover help, noninteractive calls from the
   [Settings update agent](../tools/update/kos-update-agent.py) and upgrade notes.
2. For automatic selection, read `/etc/os-release` or, if absent, `/usr/lib/os-release`.
   Confirm the package list using `ID`, applicable versions and tools. Treat `ID_LIKE` as a hint.
   Fall back to manual setup when there is no match. Keep identity out of build decisions.
3. Keep `doctor` read-only. Core installation and plugin rebuilds first try CMake with the available
   development files. If it fails, check for missing providers in the matching recipe and reconfigure
   after provisioning. Core installation can also install Quickshell when its executable is missing.
   Manual mode skips system package queries. Refresh CMake's cache based on openSUSE package versions only for that adapter.
   Ensure CMake also rechecks development files after manual installation.
4. Capture query arguments, privilege requests and exit codes with command stubs. Preserve the
   [privilege boundary](../PROJECT_CONTEXT.md) for system plugin installation. If a package list
   breaks, disable that helper independently and keep manual setup available.

## Phase 3. Verify desktop and plugin compatibility separately (R4, R6, R7)

`doctor` now reports desktop requirements, the next-login KWin, the running KWin and effect
load state separately. Source deployment checks user services and session D-Bus before validating
the configured SDK and staged effect ABIs.

Scope diagnostics to the operation. Standalone builds need no graphical session. Before default
deployment check Plasma Wayland, Qt, Quickshell, session D-Bus and `systemd --user`.
Distinguish a session that has yet to start from an unavailable service manager.
Record the SDK declaration, target KWin version, installed plugin ABI and actual loading after login,
including the source of each version. Block plugin deployment on confirmed SDK conflicts. For
stale plugins, explain the recovery steps and allow rebuilding.

### Automated acceptance matrix

| Condition | Required observation |
| --- | --- |
| Unknown system with no package manager, or one with only `eopkg` | Build when actual dependencies are available and identify missing Quickshell as a runtime issue |
| Other systems with `dnf`, or only `ID_LIKE` available | No Fedora package queries or privilege requests for package installation |
| Several package managers or the expected tool missing | Selection is independent of probe order and falls back to manual setup if unmatched |
| Explicit manual setup on a recognized system with a custom dependency prefix | Find the dependencies, make no package manager calls and retain plugin write permission checks |
| Arch, Debian, Ubuntu, Fedora, openSUSE Tumbleweed and NixOS | Retain existing installation paths, alternative names, virtual providers and relevant cache refreshes |
| Required item missing, optional item missing, inactive session or missing user services | Group results and set exit codes per R4, evaluating build and deployment separately |
| Conflicting SDK, stale plugin, unknown ABI or disabled plugins | Respectively block plugin deployment, allow rebuilding, report unverified status or skip plugin-specific checks |
| Package installation or build failure, followed by a retry | Stop before deployment and desktop takeover on failure. Recheck after supplying dependencies and resume |

Extend the [Fedora](../tools/tests/test_kosctl_fedora.py), [openSUSE](../tools/tests/test_kosctl_opensuse.py)
and [KWin ABI](../tools/tests/test_kosctl_kwin_abi.py) tests. Put shared regressions in `tools/tests/`
and register them in CTest's `logic` layer and the [CI inventory](../.github/ci-tests.json).
Run the [baseline checks and logic layer](Development.md) in a VM or hosted CI and review
[dependency and SDK jobs](../.github/workflows/tests.yml). Replace the current installer limitation
in the guide once manual mode passes verification.

## Phase 4. Deliver evidence per environment (R1, R5, R7)

NextKDE maintains dedicated installation paths for Arch Linux, Debian, Ubuntu, Fedora, openSUSE Tumbleweed and NixOS. All other distributions, including derivatives, share the manual dependency workflow.

The [Arch report](DistributionCompatibilityReport.md) covers manual installation, post-reboot
services and desktop pixels, GTK 3 Unicode candidates, isolated user removal and the passing
platform, logic and data layers. KWin reports no support for `kos_dock_window_animation`
or `stageanim13` in this session despite matching ABIs. Verify playback on a supported renderer.

Apply the following checks to the maintained installation paths. For other systems, verify manual fallback in the automated matrix. No per-distribution deployment is required.

1. Pin the candidate revision in a clean target VM. Confirm the source with `kosctl version`,
   prepare dependencies from the guide, run diagnostics, build and install core. Check package queries
   and authorization prompts.
2. After a fresh login or reboot, check all three user services, `Configuration Loaded`, top bar,
   Dock, Settings and plugin loading. Exercise removal or rollback. Never hot-replace KWin plugins.
3. Follow the [compatibility reporting format](DistributionCompatibilityPolicy.md#compatibility-records-and-contributions)
   in the relevant issue or PR. Update both languages together. If only repository data is available,
   mark the remaining steps untested.
