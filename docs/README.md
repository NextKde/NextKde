# Documentation

[简体中文](README.zh-CN.md)

English is the default. Chinese companions are linked from each bilingual guide.
The root README introduces the desktop in [English](../README.md), [简体中文](../README.zh-CN.md),
[日本語](../README.ja.md), [Español](../README.es.md), and [العربية](../README.ar.md). The guides below provide detailed instructions.

## Users and releases

| Topic | Canonical guide |
| --- | --- |
| Signed catalogs, third-party applications, update notifications and app submissions | [Applications and services](app-store/SignedCatalog.md), [appCatalog / Qt runtime](https://github.com/NextKde/appCatalog) |
| Dependencies, install, update, uninstall | [Getting started](GettingStarted.md) |
| Distribution compatibility and testing status | [Compatibility policy](DistributionCompatibilityPolicy.md), [compatibility reports](DistributionCompatibilityReport.md), [other Linux distributions](GettingStarted.md#other-linux-distributions) |
| NixOS declarative installation | [NixOS](nixos-quickstart.md) |
| Window animation choices, native Genie and fallback | [Window animations](WindowAnimations.md) |
| Native GTK traffic lights and overlay fallback | [GTK window buttons](GtkWindowButtons.md); GTK 4 ownership details are in the [design contract](Gtk4NativeControlsPlan.md) |
| Firefox native buttons and themes | [Firefox window buttons](FirefoxWindowButtons.md) |
| App-provided placement and transparent compositor controls | [Cooperative window controls](CooperativeWindowControls.md) |
| Native KDE decoration controls | [Native window decoration](NativeWindowDecoration.md) |
| Maintenance, acceptance and publication | [Releasing](Releasing.md) |
| Stable release | [v0.2.0](https://github.com/NextKde/NextKde/releases/tag/v0.2.0) |
| Version-specific changes and actual evidence | [v0.1.1](releases/v0.1.1.md), [v0.1.0](releases/v0.1.0.md) |
| Release-note format | [Template](releases/TEMPLATE.md) |

## Third-party developers

[Build your first desktop or Dock widget](plugins/GettingStarted.md) · [Widget examples](../examples/widgets/) · [Submit a Flatpak app](https://github.com/NextKde/appCatalog#submit-an-application)

## AI contributor reference

Read [project context](../PROJECT_CONTEXT.md), [contribution rules](../CONTRIBUTING.md) and
[development](Development.md) first. Architecture pages describe current contracts and source
ownership; they are not chronological work logs or proof that a feature passed runtime acceptance.

| Owner/topic | Reference |
| --- | --- |
| Runtime products and service boundaries | [Project architecture](ProjectArchitecture.md) |
| Dependency checks, installation and compatibility evidence across distributions | [Requirements](DistributionSupportRequirements.md), [development plan](DistributionSupportPlan.md), [compatibility policy](DistributionCompatibilityPolicy.md), [compatibility reports](DistributionCompatibilityReport.md) |
| kosctl modularization | [Requirements](KosctlModularizationRequirements.md), [development plan](KosctlModularizationPlan.md) |
| Platform adapters and IPC | [Platform architecture](PlatformArchitecture.md), [wire contract](../shared/contracts/platform.v1.md) |
| Durable data, sockets and concurrency | [Data service](DataServiceArchitecture.md) |
| Appearance, tokens and icons | [Appearance](AppearanceArchitecture.md), [desktop icons](DesktopIcons.md) |
| Effect drawing and render-target colour | [Colour management](ColorManagement.md) |
| Window clipping, shadows, resource limits and VM review | [Window appearance](WindowAppearance.md) |
| Dock input, lifecycle, animations and content geometry | [Dock](DockArchitecture.md), [content insets](DockContentInsets.md), [macOS icon geometry](MacDockIconGeometry.md) |
| Wallpaper ownership and theme format | [Wallpaper](WallpaperArchitecture.md), [theme packs](ThemePackFormat.md), [depth engine](DepthEngine.md) |
| Network, PIM and weather | [Network](NetworkArchitecture.md), [PIM](PimArchitecture.md), [weather](WeatherArchitecture.md) |
| Independent applications and lifecycle | [Applications](../apps/README.md), [installation and ownership](app-store/IndependentApps.md), [ListenFree](https://github.com/NextKde/ListenFree) |
| Third-party desktop & Dock widget SDK | [Widget SDK (zh-CN)](plugins/WidgetSDK.zh-CN.md), [Dock Widget SDK (zh-CN)](plugins/DockWidgetSDK.zh-CN.md) |
| Input method integration and compatibility | [Input method integration](InputMethodIntegration.md) |
| Reusable QML components, Gallery and sidebar demo | [nextkdeAppDemo](https://github.com/NextKde/nextkdeAppDemo) |

The component Gallery and sidebar demo are maintained in `nextkdeAppDemo`. Their preview
entry points are no longer shipped with NextKde. This repository retains the shared QML
components and Shell glass implementation used by its runtime; changes in the demo repository
are not automatically synchronized here.

## Keeping this reference current

Update the canonical page with code changes, including its maintained translation. Link instead
of duplicating implementation detail. Contracts and source are authoritative when prose conflicts;
fix the prose in the same PR. Keep known limits distinct from plans and measured results.

The distribution support documents have separate roles. Requirements define the requested
behavior and acceptance criteria. The development plan records implementation phases and open
work. The compatibility policy defines status meanings and the evidence format. Compatibility
reports preserve the environment, commands, results and limits for a specific verification run.

Do not commit session diaries, process screenshots, captured logs or temporary review reports to
`docs/`. Keep scratch material in ignored `tmp/`; durable release evidence belongs in CI/Release
artifacts. Keep project illustrations, required assets and third-party provenance. Removing a file
from the current tree does not erase historical Git objects; shallow clones avoid downloading the
old history. Do not rewrite published history as part of normal documentation cleanup.

[Developer test mode](app-store/DeveloperTesting.md): test sources, selected Releases and manual restoration.
