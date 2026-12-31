# Signed application catalogs

[简体中文](SignedCatalog.zh-CN.md)

Settings → **Applications and services** reads application identities from [NextKde/appCatalog](https://github.com/NextKde/appCatalog). Additions and removals are catalog changes, not Settings code changes. In normal mode, both catalogs and application packages use stable **GitHub Releases**. App versions use `vX.Y.Z`; catalog releases use increasing sequence numbers.

## Contributing and packaging

Application authors publish a bundle and schema-2 manifest with SHA-256 in their own GitHub Release, then submit `apps/<appId>.json` to appCatalog. Maintainers review and publish the signed catalog. Every new version needs a catalog PR selecting its exact Release, original manifest bytes and optional developer signature. Publishing upstream alone does not change the approved version. Removing an entry or marking it withdrawn/revoked stops installs and updates while retaining management of existing installations.

Read the [submission guide](https://github.com/NextKde/appCatalog#submit-an-application), [release contract](https://github.com/NextKde/appCatalog/blob/main/RELEASE-CONTRACT.md), [Qt runtime guide](https://github.com/NextKde/appCatalog/blob/main/docs/QtRuntime.md) and [localization rules](https://github.com/NextKde/appCatalog/blob/main/docs/Localization.md). Qt applications normally use matching `org.kde.Platform` / `org.kde.Sdk`; current kos-apps manifests use branch 6.11. The app remains on GitHub even when its approved shared runtime comes from Flathub. Host Qt is not a Flatpak runtime.

## Client ownership

| Component | Responsibility |
| --- | --- |
| `platform/app-catalog` | Sources, signature verification, atomic cache, sequence/expiry checks and installation receipts; no installer commands |
| `IndependentAppRegistry` / `IndependentApps` | Adapt supported entries into Settings inventory and lifecycle actions |
| `NativeBundle` | Verify signed precompiled archives and manage independent user installations |
| `FlatpakRelease` | Read the approved embedded manifest or inspect the bundle named in a local test configuration |
| `FlatpakApps` | Verify SHA-256, metadata, commit, architecture, runtime plan and installation ownership; perform the transaction |
| `kos-app-update-agent` | Check metadata in the user session, persist results and notify about updates |
| `ServicesSettingsPage` | Update and developer mode controls, translated names/descriptions and installed-app actions |

Flatpak is the first adapter. `format` keeps source/identity logic independent of package handling; another format needs a compiled adapter, its release contract and tests. It cannot be enabled by sending a shell command in a catalog.

The bundled bootstrap is trusted through the core distribution until a verified official snapshot is received. Corrupt remote state must not reset history through fallback. Expired catalogs remain visible but cannot authorize installations or updates. Entries with a `publisher` in the [bundled catalog](../../platform/app-catalog/bootstrap.json) require developer signatures.

## Trust boundaries

Catalog signatures are mandatory and checked against a pinned full OpenPGP primary fingerprint. Packages always require SHA-256. Developer signatures are optional: if `publisher` is configured, both the manifest and every format-specific payload (Flatpak commit or native archive) must verify. The catalog signature covers the embedded manifest and its package SHA-256 even without developer signing. An attacker replacing upstream package and manifest cannot replace the already approved directory hash; the catalog maintainer and signing key remain trusted. These checks do not prove application safety.

Deployment binds to the catalog entry digest and actual installation snapshot, rechecked at confirmation/deployment. Receipts record repository, source, architecture, commit, origin, package hash and entry. An unsigned existing installation must match a client receipt to be eligible for managed updates; unknown installations are not adopted. Mutations use a cross-process lock. Runtime sources remain governed by a separate pinned policy; app catalogs do not authorize arbitrary runtime repositories.

An app withdrawal preserves the installation receipt and catalog rollback history. A successful uninstall removes the receipt after confirming that no user installation remains. Failed or uncertain removals retain it. Snapshots, Flatpak receipts and update state are stored in `XDG_STATE_HOME/kos-settings/app-catalog` (defaults to `~/.local/state/kos-settings/app-catalog`).

## Update checks and languages

The single-instance agent starts with the user session and is also started by Settings. Automatic checks begin after roughly 2–4 minutes, normally recur every 6 hours with jitter and retry failures after about an hour. Each source is refreshed once, then active, installed, manageable apps are compared locally against their directory-approved versions. No normal per-application GitHub requests are made; package assets are downloaded only on confirmed installation. Users can disable automatic checks or notifications and request an immediate check. Checks fetch metadata; updates are not installed automatically.

Settings only reuses a result matching the current installation and catalog entry. Notifications are deduplicated by app ID, version and commit after delivery acknowledgement. Clicking opens Applications and services. Offline/rate-limit failures are recorded without repeated error notifications. Metered-network detection and shared GitHub ETag caching are not implemented.

Settings and catalog seed metadata support English, Simplified Chinese and Brazilian Portuguese; missing catalog translations fall back to English. Update notifications follow the system locale. Catalog translations do not translate the application's own UI; package those separately.

## Release and acceptance

Normal mode uses only `NextKde/appCatalog`. Third-party authors submit entries to that catalog. Publishing requires the matching private key, a monotonically increasing sequence and renewal before the default 30-day expiry. Sign on the key-holding machine or configure the optional `catalog-release` GitHub environment. See [maintainer instructions](https://github.com/NextKde/appCatalog/blob/main/MAINTAINING.md). A checked-in catalog or published repository is not evidence of end-to-end acceptance or of an available app Release.

Build and test only in a development VM or CI. Cover wrong/missing signatures, replay, expiry, SHA-256 mismatch, developer-signature failure, third-party add/remove/conflicts, unsigned receipts, concurrent transactions and update notification deduplication. Catalog logic tests live in `apps/settings/tests/store/catalog.cpp`; Flatpak release tests are alongside them. Real package deployment and desktop notifications also require VM acceptance before release.

## Developer testing

[Local development mode](DeveloperTesting.md) can be used to try a specific Flatpak bundle before submission. Exiting the test keeps installations and data. Normal mode uses directory-approved Releases.

## Approved versions and repository artwork

Schema 2 adds `release` (`version`, `tag`, original manifest and optional developer signature encoded in Base64) and optional `icon` (`url`, `sha256`, `size`). `release: null` explicitly means no approved compatible package. Per-architecture package names, hashes, sizes, commits, metadata and dependencies come from the embedded manifest. An expired/unverified directory cannot authorize installation, and confirmation rechecks the exact embedded bytes against the current entry.

Opening the application list displays the cached catalog and reads the local Flatpak inventory once. Settings updates the installation state when an installation or removal completes. Check all updates and the scheduled background check refresh the catalog and compare installed versions. Settings observes completed background results while the window is open. Network errors preserve the verified cache and placeholders.

Check for updates on the Plugins tab refreshes the official plugin catalog and compares it with local plugin metadata and installation records. Scheduled checks also refresh the plugin catalog.

Artwork is submitted as `icons/<appId>.png` in the catalog repository, with licenses/attribution. Publishing pins a full Git commit in its raw GitHub URL. Only this source repository's PNGs are fetched, with 512 KiB/1024-pixel limits, SHA-256 checks, no redirects and a bounded refresh budget. Verified images are cached under `app-catalog/icons/`. On a directory update, each application retains its last verified local image until its replacement is downloaded and validated; failed or slow downloads do not clear existing artwork. This display history persists across restarts, is scoped to the source configuration and application ID, and never participates in download URLs, approved versions or installation authorization. A placeholder is used only when neither current nor retained artwork is valid. Normal Settings cards use catalog artwork for official and third-party apps alike.

See [approved-version submission details](https://github.com/NextKde/appCatalog/blob/main/docs/PinnedReleases.md). New clients retain schema 1 rollback history, but unpinned entries cannot authorize normal installs. Old clients reject schema 2 and keep their previous verified snapshot until expiry; update Settings when migrating sources. The bootstrap uses the same approved data and is a distribution seed, not a separate app list.

## Native app bundles

An approved `native-bundle` runs with the current Linux user's permissions. Settings labels it as a native app and asks for confirmation before installing, updating or removing it. A distribution package, a source build and a Flatpak can coexist with the managed copy. They may share app-specific configuration. The installer leaves those copies, their launchers and user data alone.

The first profile supports x86_64 and aarch64, glibc 2.34+, public Qt 6.8+ within Qt 6 and matching desktop and QML plugins. Minimal Debian 13 and Ubuntu 26.04 installations also need the SVG image plugin from `qt6-svg-plugins`. The shared library `libqt6svg6` alone does not provide it. Ubuntu 24.04 ships Qt 6.4.2 and does not meet this profile. The desktop client itself must be able to start before it can report incompatibility. A user directory mounted with `noexec` cannot host a runnable app. A compatible CPU alone does not establish compatibility. An unsupported libc, a missing shared object, a symbol version mismatch or an unavailable Qt component stops deployment. There is no build step, privilege request, package manager or fallback to a helper. The session update agent checks approved metadata and local receipts only.

A fresh signed schema-2 source must provide a `native-release.json` selection. Only GitHub's `vX.Y.Z` release and the exact architecture-specific asset are eligible. Settings validates canonical manifest bytes, limits and SHA-256. A pinned publisher must additionally sign the original manifest and **each exact archive** with the configured identity. This adapter accepts a narrow regular-file USTAR profile containing a PIE at `bin/app`, PNG artwork and licenses. Catalog values cannot specify shell commands, destinations, installation scripts or loader paths. The system dynamic loader lists dependencies of the verified, constrained ELF. The installed Settings utility checks a fixed set of Qt imports plus the desktop and image plugins. Deployment never launches the downloaded app. Explicit Open rechecks file integrity and runtime availability.

Settings keeps generations in `~/.local/share/nextkde-apps/<appId>/versions/<archive-sha256>/`. A private stage is validated before a single activation rename. Each generation contains its own installation receipt with source, repository, revision, version, signing identity, manifest and file digests. A per-app lock serializes changes. An update must use the same source and signing identity and a newer version. The old generation stays available on failure. Desktop discovery uses `$XDG_DATA_HOME/applications/<appId>.NextKdeNative.desktop`, with the default data home at `~/.local/share`. Settings refuses ownership conflicts, an unsafe home path, an external desktop link or a modified generation. Removal verifies the complete inventory of managed versions first. A power loss can leave an inactive staging directory. Preserve unknown files for inspection.

The installed CLI uses the same checks. After reading the first JSON plan, repeat the same action with the returned plan ID and explicit approval. The examples assume a compatible, released client and a separately approved NkMonitor entry.

```sh
kos-apps status --backend native-bundle --app org.nextkde.NkMonitor
kos-apps install --backend native-bundle --app org.nextkde.NkMonitor
kos-apps install --backend native-bundle --app org.nextkde.NkMonitor --plan-id "$PLAN_ID" --yes
kos-apps open --backend native-bundle --app org.nextkde.NkMonitor
```

Use `check-update` to refresh metadata. `update` and `uninstall` require their own fresh plans. Offline uninstall works for verified managed receipts. Development mode stays Flatpak-only. Existing source installers remain separate.

### Release acceptance

Run the [isolated integration tests](../../apps/settings/tests/store/native/README.md). Preserve the existing catalog until a compatible desktop release is available, two signed refreshes on the stable and baseline clients retain other Flatpak updates, and each architecture's **same archive digest** has passed clean install, launch, sampling and removal on the supported distributions. The GitHub release and the signed catalog selection are separate changes. Never replace an existing release or reassign a Flatpak receipt.
