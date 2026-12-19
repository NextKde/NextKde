# Requirements for modularizing kosctl

[简体中文](KosctlModularizationRequirements.zh-CN.md) · [Development plan](KosctlModularizationPlan.md) · [Distribution requirements](DistributionSupportRequirements.md)

## Goal and scope

Keep [tools/kosctl](../tools/kosctl) as the single user entry point. Move implementation into Bash modules shipped with the source.
A package rename should touch only the relevant adapter. A KWin ABI rule change should leave provisioning alone.
This document describes the target design. See the [installation guide](GettingStarted.md) for current commands.

Keep the existing distributions, commands, dependencies and service manager. Avoid dynamic plugin discovery.
Existing Python tools and Nix configuration retain their responsibilities.

## R1. Preserve the command contract

- Preserve commands, subcommands, argument forwarding, defaults, environment overrides, exit codes and output streams. Cover missing and invalid arguments and paths with spaces.
- Dispatch `update`, `version`, `firefox-buttons` and `gtk-buttons` early. Reach their handlers without a desktop or build tools and without creating build directories.
- The CLI and [Settings update agent](../tools/update/kos-update-agent.py) use the same source entry point. Preserve the install record format, older records, explicit dependency mode precedence and noninteractive authorization behavior.

## R2. Module ownership and loading

Paths below are relative to [tools/lib/](../tools/lib/) except for the entry point.

| Owner | Responsibility | Boundary |
| --- | --- | --- |
| `tools/kosctl` | Arguments, dispatch, install and rebuild sequencing | Preserve failure propagation |
| `common.sh`, `privilege.sh` | Paths, shared utilities and authorization | Leave backend selection and install decisions to callers |
| `dependencies/` | Modes, adapter selection, package names, queries and provisioning | Common probes determine dependency availability |
| `diagnostics/` | Build, desktop, SDK, ABI and loading reports | No deployment or package installation |
| `build/` | CMake configuration, caches, core and Glass builds | Share configuration between diagnosis and builds |
| `deployment/` | User files, Fcitx5, KWin, Plasma takeover and restoration, lock screen | Separate user and system writes |
| `runtime/` | User services, source runs and development | Keep startup separate from installation |
| `nix/` | Flake builds, deployment and status | NixOS manages system plugins |

Resolve fixed module paths from the entry point and load the required set for each command before that command writes files.
Modules declare functions and constants without probing sessions, writing files or requesting privileges at load time.
Never derive script paths from system identifiers. Report missing, empty, unreadable or malformed required modules by path and stop.
A damaged module must leave commands that do not depend on it available, including diagnostics, development and recovery.

Shared utilities must not invoke higher-level workflows. Prefer arguments and return values.
Keep shared state limited to invocation paths, the dependency context, selected adapter arrays and the command's plugin staging plan.
Document owners, writers and lifetimes, including the dependency context owned by `run_dependency_command`.
Keep build ABI and cleaning decisions local to the build.
Check Bash dynamic scope and array references. Load modules and call deployment workflows as standalone commands
so conditional callers cannot suppress nested failures under `set -euo pipefail`.

## R3. Isolate distribution adapters

Follow the [compatibility policy](DistributionCompatibilityPolicy.md). Preserve existing coverage for Arch, Debian, Ubuntu, Fedora and openSUSE Tumbleweed.
Debian and Ubuntu share APT operations and retain their version rules, providers and hints. Keep declarative NixOS deployment and manual setup for all other distributions.

- The manager owns mode precedence, selection and retries. Adapters supply component package groups, missing-provider queries, installation and cache invalidation inputs. Preserve the openSUSE refresh conditions.
- `run_dependency_command` owns a dependency context with `mode`, `backend`, `reason`, `id` and `codename`. Pass it explicitly to mode selection and provisioning. Keep the requested mode separate from the effective backend. If automatic selection falls back to manual setup, a successful installation still records the automatic preference.
- Probe actual interfaces first in automatic mode. Preserve handling of missing Quickshell and optional Fcitx5 development files. A package tool or `ID_LIKE` alone cannot select a recipe.
- Manual and unmatched paths skip system package queries, installation and related authorization. Probe again after manual setup. Authorize system plugin writes separately.

## R4. Check builds, sessions and plugins independently

`doctor` uses temporary directories, retains the first configuration error and preserves normal build caches. `build` requires neither a graphical session nor a package manager.
Report Plasma, Qt, Quickshell, Wayland, user services and session bus separately. Distinguish target and running KWin, SDK declarations, staged and installed plugin ABIs, loading and activity.
Block plugin writes on confirmed conflicts, report unknown results accurately and allow stale plugins to be rebuilt. Keep core checks when plugins are disabled.

Read the selected KWin SDK ABI before and after CMake configuration, which can select a different SDK.
Use the ABI selected by the completed configuration for core cleaning, Glass reconfiguration and cleaning, and the build stamp.
Write the ABI stamp only after both plugin builds succeed. Remove a stale stamp when the ABI cannot be determined.

## R5. Preserve deployment order and authority

Normal source installation prepares dependencies, checks the desktop, builds, stages plugins, deploys user files, installs system plugins, takes over Plasma and records success in that order.

- Pass the artifact root and the `source` or `nix` layout explicitly to user deployment. Source installation also passes the Quickshell executable resolved and checked after provisioning. Resolve a Nix result once and use that output throughout deployment.
- Before backing up and replacing user runtime files, check required executable files, enabled optional artifacts, QML content, deployment helpers and templates. Check Nix release metadata, units, desktop entries and bridge files at the same boundary.
- Before replacing user files in a plugin-enabled source installation, validate the previous plugin manifest and the required system tools. Validate the manifest again at publication.
- Request plugin authorization at system publication. If authorization fails, user files and enabled unit definitions may already be updated. Stop before desktop takeover and success recording. Print a retry command that preserves the requested dependency mode. User runtime backup retains the previous release record and removes it from the active location before publication.

Stop on failure. Preserve [project requirements](../PROJECT_CONTEXT.md) for ownership, modes, staging integrity, destination ownership, rollback and conditional SELinux relabeling.
Privileged processes must never source user-writable modules. Only system utilities perform privileged file publication.

Limit `kwin-rebuild` to plugins. Never hot-replace or reload them. Preserve separate lock screen removal, Plasma restoration before package removal and user state retention.
A failed user file copy must prevent takeover and success recording.

## R6. Distribution and regression coverage

Include required modules in source archives, updated checkouts and Nix source inputs. Ship the entry point and modules from the same revision.
Exercise both the actual CLI and isolated modules. Capture exit codes, call order, authorization requests and file changes. Record revision, environment, commands, results and coverage gaps.
