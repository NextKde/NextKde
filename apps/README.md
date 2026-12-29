# Independent desktop applications

**[English](README.md) | [中文](README.zh-CN.md)**

The core `apps/` source tree contains `settings/`, `lockscreen/` and the retained
`sddm/` theme (no supported SDDM installer).
Calendar (including tasks), Calculator and Weather share the independent kos-apps
repository, version and Release, with separate install/update/uninstall. ListenFree remains separate:

| Application | Source, releases and application tests |
| --- | --- |
| Calendar with integrated tasks | [NextKde/kos-apps](https://github.com/NextKde/kos-apps) |
| Calculator | [NextKde/kos-apps](https://github.com/NextKde/kos-apps) |
| Weather | [NextKde/kos-apps](https://github.com/NextKde/kos-apps) |
| ListenFree | [NextKde/ListenFree](https://github.com/NextKde/ListenFree) |

The root build no longer compiles these applications, their private runtime or PIM
service. App CMake presets are removed. Enabling a former `KOS_BUILD_CALENDAR`,
`KOS_BUILD_TODO`, `KOS_BUILD_CALCULATOR`, `KOS_BUILD_WEATHER` or
`KOS_BUILD_LISTENFREE` option fails with migration guidance. Build and contribute
in the corresponding independent repository.

The first three source directories/IDs are `apps/org.nextks.calendar`,
`apps/org.nextks.calculator` and `apps/org.nextks.weather` (IDs omit `apps/`).
Old `org.nextkde.*` Flatpaks are not automatically renamed, uninstalled or migrated.

## Installation and lifecycle

Open **Settings → Applications and services → Apps**, select an app and click **Install**. Review the download plan and click **Download and install**.
Each selection installs one user Flatpak. For an update, review the new plan and choose **Download and update**.
To uninstall, expand the app details by clicking its icon or name and confirm **Uninstall**.

The signed [app catalog](https://github.com/NextKde/appCatalog) lists approved versions.
Settings verifies SHA-256 for every package and requires developer signatures when the entry pins a publisher.
Explicit Install/Update can prepare the approved Flathub runtime source for missing
dependencies. Catalogs do not authorize arbitrary runtime sources, and no application
needs a Flathub listing. Availability depends on a compatible release.

Flatpak owns its installation records; external Flatpak tools can remove the same
ref. Settings discovers signed GitHub bundle updates, not Discover or
`flatpak update` for URL-less app origins. Libflatpak may create a local origin/key
record even if a transaction is later refused. Runtime distribution uses the separately pinned runtime source.
Status and uninstall of an unambiguous user Flatpak work without publisher approval;
normal uninstall preserves data. No automatic legacy migration occurs.

For submissions, third-party applications, updates and Qt runtime packaging, see the
[signed catalog guide](../docs/app-store/SignedCatalog.md).
See the [lifecycle and trust contract](../docs/app-store/IndependentApps.md).

Core `services/data-service` remains a Shell dependency, including shared weather
and its Go coverage. Calendar PIM and application-specific tests belong to their
independent repositories. Core CI checks the independent installer and release
contracts, not obsolete monorepo application directories. See
[Development](../docs/Development.md) for the remaining core verification gates.
