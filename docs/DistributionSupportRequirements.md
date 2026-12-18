# Requirements for dependency-based installation across distributions

[简体中文](DistributionSupportRequirements.zh-CN.md) · [Compatibility policy](DistributionCompatibilityPolicy.md) · [Development plan](DistributionSupportPlan.md)

**Scope.** These acceptance criteria cover source builds, installation and diagnostics for the core
desktop. See the [installation guide](GettingStarted.md) for current commands and limitations.
The development plan linked above tracks implementation.

[#483](https://github.com/NextKde/NextKde/issues/483) requests instructions for Solus.
[#484](https://github.com/NextKde/NextKde/issues/484) requests them for Mageia and OpenMandriva.
Users without a dedicated installer need to know whether they can build and run NextKDE, what
is missing, how to supply it and where to resume.

## R1. Provide a shared installation checklist

The English and Chinese READMEs list distributions, dependency installation methods and links,
including “Other Linux distributions”. The [shared checklist](GettingStarted.md#1-install-requirements)
groups components and versions by build tools, development files, desktop runtime, KWin plugins and
optional integrations. The manual path covers finding equivalents, checking versions, testing a build
in isolation and continuing installation on the same revision.

## R2. Evaluate the actual build requirements

- Given the same source, build options, tools, headers, libraries and interfaces, changing the
  distribution identity or removing the package manager must leave the build decision unchanged.
- Use CMake `find_package`, imported targets, `pkg-config` and compile or link checks as needed.
  Package names inform installation suggestions only. A compatible interface found under a different
  package name or in a custom prefix must satisfy the corresponding check.
- For missing development files, identify the component, required version or interface, detected
  result and retry step. Preserve the original build error. A missing optional component can block
  the build only when explicitly required.

## R3. Make package installation optional

`doctor`, core `install` and `kwin-rebuild` must select the same dependency handling for the same
inputs. Distribution identity, release and package manager only select an applicable package list.
Neither `ID_LIKE` nor the presence of a tool alone establishes package name compatibility.

- Default to manual setup when no reliable mapping exists. Users with a matching helper can also
  choose manual setup explicitly.
- In manual mode, skip distribution-specific queries, package installation and privilege requests
  for packages. Keep common checks. Users need no script edits or changes to their system identity.
- In automatic mode, use matching package names only for missing dependencies. Recheck the required
  interfaces after installation. Report installation failures and stop without trying another distribution's list.

## R4. Separate build, deployment and runtime checks

`kosctl doctor` runs without elevated privileges or package installation. Explain how dependencies
will be handled and why. Group results by build, desktop runtime, plugins and optional features.
Distinguish passed, missing, incompatible and unchecked items. Identify the affected operation and next step.

| Scenario | Expected result |
| --- | --- |
| No matching package list and actual dependency checks pass | Explain manual setup, return 0 from `doctor` and allow the build |
| A different package name supplies the required interface | No false missing dependency or duplicate installation |
| A required tool or library is missing or outside the required version range | `doctor` returns nonzero, identifies the component to fix and blocks only operations that depend on it |
| Only an optional integration is missing | Explain the feature impact and return 0 from `doctor` |
| No graphical session to check login behavior | Mark it unchecked, allow a standalone build and leave desktop operation unverified |
| The default startup path demonstrably lacks a working `systemd --user` environment | Allow a standalone build, return nonzero from diagnostics and stop default deployment before desktop takeover |

Required failures take precedence over warnings. Builds need no active desktop session.
Before default deployment check Plasma Wayland, Qt, Quickshell, session D-Bus and user services.
Distinguish temporary loss of access to the user session from a missing system capability.

## R5. Record compatibility with evidence

Use the [four policy statuses](DistributionCompatibilityPolicy.md#compatibility-status).
Each entry must identify the versions, scope and evidence. Record package lookup, compilation,
deployment, first login and plugin loading separately. Status describes test coverage and cannot
prevent users from attempting their own builds.

NextKDE maintains dedicated installation paths for Arch Linux, Debian, Ubuntu, Fedora, openSUSE Tumbleweed and NixOS. All other distributions, including derivatives, share the manual dependency workflow.
Verify the shared fallback with unrecognized system IDs and package tools. Individual guides, adapters and test runs for other distributions are outside the acceptance criteria.

## R6. Preserve deployment and privilege boundaries

Keep the installation helpers for Arch Linux, Debian, Ubuntu, Fedora and openSUSE Tumbleweed,
and the [declarative NixOS path](nixos-quickstart.md). Manual dependency setup preserves system
plugin authorization, staging and permission checks and SELinux destination labeling as defined
in [project context](../PROJECT_CONTEXT.md). Keep source selection, deployment and activation
separate. On dependency or build failure, stop before deployment and desktop takeover.

## R7. Verify the KWin ABI separately

Check the local KWin version, the SDK's plugin ABI, the installed effects' ABI and actual loading
in a fresh session. If the SDK conflicts with the target KWin, stop before plugin installation and
explain how to match the development files. If only old plugins are stale, allow a rebuild and prompt
for a fresh login or reboot. Report unreadable ABI information as unknown. Never hot-replace plugins.
`KOS_BUILD_KWIN_PLUGINS=OFF` skips only plugin-specific checks. Core checks still apply.

## Initial scope

Deliver the common installation path and these checks. The first iteration excludes alternate service managers,
native distribution packaging, automatic addition of third-party repositories, lower desktop
requirements and changes to independent app installation.
