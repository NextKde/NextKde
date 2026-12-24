# NextKDE distribution compatibility policy

[简体中文](DistributionCompatibilityPolicy.zh-CN.md) · [Installation guide](GettingStarted.md) · [Other Linux distributions](GettingStarted.md#other-linux-distributions)

**NextKDE follows dependency-based compatibility.** You can try building NextKDE on any Linux
distribution. The distribution name, package manager and status below do not determine whether
it runs. Even without a dedicated guide, you can attempt installation if you have compatible
build tools, development libraries and a suitable desktop session. Untested combinations carry
compatibility risks.

NextKDE maintains dedicated installation paths for Arch Linux, Debian, Ubuntu, Fedora, openSUSE Tumbleweed and NixOS. All other distributions, including derivatives, share the manual dependency workflow.
A community report documents the tested scope without changing the maintenance category.

## How to assess a system

Answer three questions independently.

| Question | Evidence | What it tells you |
| --- | --- | --- |
| Is the system technically compatible? | Available tools, libraries, interfaces, versions and desktop session | Whether you can build, deploy, start the desktop and use particular features |
| How can I install dependencies? | [Distribution guides](../README.md#1-prepare-dependencies), automatic package installation or manual setup | How to obtain dependencies. Different repositories can provide the same interface under different names |
| What has been verified? | Community reports, CI results and [release acceptance](Releasing.md) for the relevant versions | Who checked which steps and what limits remain |

Builds depend on the tools, headers, libraries and interfaces required by the selected components.
Use CMake, `pkg-config` and similar mechanisms to discover them. Installation helpers may use
distribution and package manager information to suggest or install packages. The build must
neither enforce a distribution allowlist nor require a particular package manager. When a package
name is missing, check whether an equivalent dependency is already available.

At runtime, check the [Plasma Wayland, Qt, Quickshell and KWin requirements](GettingStarted.md#1-install-requirements).
The default deployment uses `systemd --user` for the Shell, platform and data services. Without
a working user service manager, the default startup procedure cannot work even if the build succeeds.
Record missing optional integrations against the affected features only.

**KWin effects have a separate ABI requirement.** The development files, built plugins and compositor
loading them must match. An upgrade can leave every package installed and still cause KWin to reject
old plugins. Follow the [rebuild instructions](GettingStarted.md#rebuilding-kwin-plugins-after-a-system-kwin-upgrade),
then verify loading after a fresh login or reboot. An SDK build establishes only that the build step passed.

## Compatibility status

Each status applies to a specific **NextKDE revision, distribution release or snapshot, architecture,
desktop component versions and scope**. The core desktop, effects and optional features can have
different results on the same system.

| Status | When it applies |
| --- | --- |
| **Officially Tested** | The development team verified the stated scope in the recorded environment. Desktop claims require deployment, a fresh login and checks in a real session |
| **Community Supported** | A contributor provided reproducible setup instructions or a test report. Package installation evidence covers only that step |
| **Untested** | No verifiable evidence covers this combination and scope. This is the default for unlisted environments and requests for instructions alone |
| **Known Incompatible** | A reproducible conflict remains unresolved. Identify the affected versions, feature, blocker and tracking link |

Show **Known Incompatible** first when a confirmed blocker remains open for the same scope.
Keep earlier successful results and update the status after retesting a fix. New versions and other
branches need their own evidence. A missing local package, renamed package or absent installer cannot
establish distribution-wide incompatibility. Official release claims require the evidence specified
in the release process.

## Compatibility records and contributions

Consult the [release notes](README.md#users-and-releases) and the evidence linked from individual
guides. Each row describes the versions and scope recorded in its guide.

| Environment | Documented scope | Remaining checks |
| --- | --- | --- |
| [Fedora 45 community report](GettingStarted.md#fedora-45-community-contributed) | Community Supported for installation and first start with the recorded desktop component versions | Other NextKDE revisions, upgrades, rollback and official release acceptance |
| [Arch Linux Plasma Wayland report](DistributionCompatibilityReport.md) | Manual install, desktop after reboot, GTK 3 Unicode candidates, isolated user removal and three test layers passed | Two ABI-matched effects unsupported in this session. Native Wayland input and live removal untested |
| [Other Linux distributions](GettingStarted.md#other-linux-distributions) | Manual setup, Untested unless evidence covers the specific environment | Check dependencies, runtime and KWin ABI locally |

We welcome [compatibility reports](https://github.com/NextKde/NextKde/issues) and pull requests with
improvements to the shared checklist. Record each environment separately and mark any steps you did not test.

- **Environment** — NextKDE tag or commit, distribution release or snapshot, architecture, Plasma,
  KWin, Qt, Quickshell and session type.
- **Installation method** — repositories, package names or other dependency sources, build options
  and reproducible steps.
- **Results** — report dependency resolution, build, deployment, fresh login, plugin loading and
  relevant features separately. For failures, include the first error, affected scope, attempted
  workarounds and an evidence link. Remove sensitive details before sharing.

Follow the installation guide for your version. See the [requirements](DistributionSupportRequirements.md)
and [development plan](DistributionSupportPlan.md) for proposed tooling changes.
