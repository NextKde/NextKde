# Independent NextKde applications

[简体中文](IndependentApps.zh-CN.md)

The [signed catalog](SignedCatalog.md) authorizes app versions. Check Settings → Applications and services for versions available on this system.

The signed catalog selects either a Flatpak or an approved [native bundle](SignedCatalog.md#native-app-bundles). Native bundles run with user permissions and require existing system libraries. Settings manages their own receipts and independent desktop entries.

**Flatpak entries** can coexist with native versions. For these entries Settings uses
only current Flatpak inventory for Install/Open/Uninstall; native executables,
desktop entries and source ownership never block discovery, planning or deployment.
Native cleanup is optional and independent, never a prerequisite for Flatpak.
To uninstall, click the app icon/name to expand details, then Uninstall and confirm.
This removes only the selected user Flatpak, keeping personal data and native apps.
System installations and ambiguous multiple Flatpak refs require their own manager.

Calendar, Calculator and Weather share the independent `NextKde/kos-apps` source
repository and release version. ListenFree remains in its own repository.
KMusic now uses the same Settings Flatpak controller with `org.nextkde.KMusic`;
its native installation is not opened or counted as a Flatpak installation. The recommended backend is user Flatpak as described below. For explicit
source installation, Settings and the independent repositories ship the same
Python 3 standard-library installer, `tools/app-installer.py`; that path never
fetches or executes a replacement installer.

| Key | Fixed repository | Application ID | Native commands |
| --- | --- | --- | --- |
| `calendar` | `NextKde/kos-apps` | `org.nextks.calendar` | `kos-calendar` |
| `calculator` | `NextKde/kos-apps` | `org.nextks.calculator` | `kos-calculator` |
| `weather` | `NextKde/kos-apps` | `org.nextks.weather` | `kos-weather` |
| `listenfree` | `NextKde/ListenFree` | `org.nextkde.ListenFree` | `listenfree` |

Tasks are integrated in Calendar; no separate Todo entry is exposed. Current
installers do not adopt old Todo ownership. Only the separate explicit legacy
purge handles verified old Calendar/Todo artifacts.

The last column lists executable commands. New native and Flatpak desktop files
for the first three apps use their application ID, e.g. `org.nextks.calendar.desktop`.
Old desktop identities are not launch fallbacks; ListenFree native naming is unchanged. Signed entries supply a GitHub owner/repository; executable names, shell commands, arbitrary download URLs and installation roots are not accepted.

The first three apps use one VERSION/commit/Release but separate packages, source
manifests and `-DKOS_APPS=<app>` builds. Old `org.nextkde.Calendar`,
`org.nextkde.Calculator` and `org.nextkde.Weather` apps are separate retired
applications, not upgrade sources. Breaking change is intentional: current
source ownership, native preferences/data/state and Calendar service use new
identities; old profiles are not read, copied or merged. Settings only manages
current IDs and has no remove-retired operation. Legacy program AND personal-data
deletion is the separate explicit `tools/maintenance/purge-legacy-apps.py`, preview by default.
Unproven core/system ownership and shared data are retained, not guessed. See
[boundaries, exact paths and cleanup](ProfileMigration.md) and
[human acceptance](ProfileMigration.md#vm-acceptance).

## Flatpak bundles on GitHub Releases

The distribution route is independent app repositories → GitHub Release `.flatpak`
assets → Settings/`kos-apps`. No hosted NextKde OSTree app repository or Flathub
listing is required. Discover is not promised to discover GitHub bundle updates.
Flatpak owns the installed files and refs; external Flatpak tools can remove the
same installation. Settings re-reads user and system installations every five
seconds, and normal user uninstall is offline, retains data and leaves runtimes.
System or ambiguous installations require explicit resolution outside Settings.

`<appId>.flatpak-release.json` (ListenFree: `flatpak-release.json`) is separate
from the source manifest. Each app has a unique attachment in the shared Release. Schema 2 names
an exact app ID, stable numeric `X.Y.Z`, immutable source revision and architecture
map. Bundles pin `ref`, OSTree `commit`, asset filename, byte `size`, `sha256`, exact
metadata and its digest, installed size, runtime and required extensions. Developer
signatures are optional unless the signed catalog entry specifies `publisher`; then
the original manifest bytes and the bundle's OSTree commit must both verify.
Publisher keys now belong to signed catalog entries, not a fixed application array
in core. The five publisher-pinned seed entries retain the primary fingerprint
`3751DC833ED4BC7E797A9766ADF7411B531A56B4`; do not infer package availability from a seed.
The runtime-only policy now
accepts `https://dl.flathub.org/repo/` with primary fingerprint
`6E5C05D979C76DAF93C081354184DD4D907A7CAE`, reviewed on 2026-11-05 against the
[official setup documentation](https://docs.flathub.org/docs/for-users/installation)
and its HTTPS repository file. The primary expires on 2027-06-14. This authorizes
runtimes only, not application updates from Flathub; unknown additional primary
keys, disabled verification and other URLs remain refused. An explicit Install/Update
request automatically prepares the pinned runtime source only if dependencies are
missing. No configuration dialog or terminal step is required. Inventory and
standalone update discovery do not change sources. Runtime acceptance remains pending.

Normal update checks read the exact release manifest embedded in the signed catalog, validating signatures, version and native stable ref without querying application repositories. Direct GitHub discovery is limited to test mode. Metadata is bounded to 256 KiB, signatures to 64 KiB and bundles to 2 GiB.
Downloads permit only fixed GitHub HTTPS endpoints and attachment CDNs, at most
five redirects, no arbitrary URLs/credentials. Metadata attempts allow 30 seconds
within a 90-second discovery budget. Bundle downloads allow a 30-second idle
limit and ten minutes per attempt, at most three attempts within 30 minutes.
Transient network/5xx failures retry with finite backoff; integrity, TLS, 404 and
rate-limit failures do not. Logs avoid signed CDN URLs. Cancellation also covers
retry waits; partial downloads are removed. Full bundles are streamed, not held
in memory, and revalidated against the signed manifest before deployment.

Discovery is bound to the actual installation snapshot. Signed versions below the
installed AppStream version, invalid version baselines, and same-version/different
commit replacements are refused. Without a previous installation there is no
claim of complete old-signature replay prevention. Existing apps require either the configured publisher signature or a matching
client installation receipt for an entry without a publisher, plus a URL-less bundle origin;
Settings never adopts a third-party online-origin installation for bundle updates.
Native executable/desktop/ownership records do not block new Flatpak installs. Duplicate,
system, other-branch/architecture and concurrent changes are not silently resolved.

Before downloading a bundle, the backend checks signed-bundle transaction cleanup
in an isolated, bounded `kos-apps` subprocess without executing an installation.
Some libflatpak packages (including unpatched 1.16.6) incorrectly release explicit
GPG `GBytes` as a GObject and crash on transaction destruction. A failed/crashing
probe reports `FLATPAK_INCOMPATIBLE`, rather than crashing Settings or partially
deploying an app. Update Flatpak/libflatpak to a distribution package containing
[upstream fix 95b70b71](https://github.com/flatpak/flatpak/commit/95b70b71e366c78d16abadaa7e33f6d6bcdc01f4).
The probe checks behavior, not a version floor, so backported fixes are supported.
It neither runs a transaction nor changes the user's Flatpak installation. Direct
manual Flatpak CLI installs need the same upstream correction; do not omit explicit
trusted keys or signature checks to avoid the crash.

Mutation transactions run in the fixed companion `kos-apps` process, preserving
the same bundle/publisher/runtime/ownership checks. Cancellation requests graceful
termination, then kills a non-responsive helper after two seconds; Settings keeps
the operation busy until the helper exits and actual inventory is re-read. This
also bounds libflatpak paths that fail to propagate GCancellable while fetching
runtime metadata. An interrupted transaction is not promised to roll back: the
reconciled installed state is authoritative. A crashed/missing/malformed helper
returns `RESULT_UNKNOWN`, never a fabricated successful deployment.

The backend checks bundle identity/ref/commit and rejects embedded online app or
runtime-repository URLs. It passes explicit trusted key bytes to libflatpak and
checks the resolved plan before/after authentication. The target must be an exact
INSTALL_BUNDLE operation; extra applications/uninstalls are refused. Runtime
installs use reviewed user runtime sources (exact HTTPS URL, commit/summary
verification and valid primary keys). Compatible installed user/system runtimes
are reused without requiring a duplicate user source: ID, architecture and branch
must match, and their installed origin is checked. Scope/origin/commit are retained
in the plan and rechecked before deployment. Native host libraries are never reused.
Missing dependencies trigger automatic preparation of the pinned Flathub runtime
source, without overwriting an existing source. This is internal to Install/Update,
not a prerequisite the user must configure. It can persist after plan cancellation.
Only the normal download confirmation remains; reused dependencies count as zero
download and zero additional disk usage. Transactions explicitly add planned
missing refs and suppress automatic unrelated runtime/extension updates.

Libflatpak may create a **local URL-less origin record and import the supplied
public key before transaction readiness**; cancellation/refusal can leave that
record. This is not a hosted app source and is not claimed to roll back. Download
and deployment together have a 60-minute operation deadline; the companion
transaction process is supervised as described above. Results always re-query
actual installed refs/commits; a partial runtime deployment or interrupted
transaction may leave changes in place.

Permissions in the manifest are not the complete effective permission set. The
KDE 6.11 runtime used by the development builds also contributes read-only
`xdg-config/kdeglobals` access and talk access to `com.canonical.AppMenu.Registrar`,
`org.kde.kconfig.notify` and `org.kde.KGlobalSettings`. Inspect the final exported
metadata for each release; do not describe these packages as having zero host
configuration or session-bus access.

### Release source and build records

The shared three-app helper and independent ListenFree helper request flatpak-builder's Sources export
and separately sign/export `APP_ID.Sources-VERSION-ARCH.flatpak`. They also retain
an exact app revision archive, patches, build manifest, effective permission metadata
and file inventory. `build-info.json` records user-level SDK/runtime refs and commits;
a change during construction stops signing. A detached publisher signature covers
`SHA256SUMS`, which recursively records retained materials. A directly signed
`release-materials.tar.gz` preserves the complete tree, including nested patches
and checksums, without recursively including itself. The existing source preparer
also generates `app-release.json` from the same revision's exact GitHub codeload
bytes so a new latest stable Release does not break the legacy source entry point.

Preserve and publish the complete artifact directory with relative paths, not only
the application bundle. Sources is not an app dependency and is not installed by
Settings. It does not automatically supply external SDK/runtime sources or approve
source completeness, linked component configuration, aggregate licensing or notice obligations.

### Without Settings

The recommended non-graphical route is the shared `kos-apps` CLI below. Manual
bundle installation is also possible, but first obtain the reviewed public key
through a trusted core distribution or independently authenticated channel, verify
the detached manifest signature with `gpgv` in a private keyring, and verify the
bundle's signed size/SHA256, app/ref/arch/commit. Do not trust a key supplied beside
the download. Then use explicit key material, never a verification bypass:

```sh
flatpak --user install --gpg-file=/trusted/publisher.gpg ./application.flatpak
flatpak --user uninstall org.nextks.calculator
```

Repeat verified bundle installation to update; `flatpak update`/Discover alone
cannot discover a newer GitHub bundle with no online origin. Do not use
`--delete-data` for ordinary removal.

## Manual Flatpak checks

Use a dedicated account, approved runtime sources and disposable app data.

| Scenario | What a person must verify |
| --- | --- |
| First installation | Settings, `kos-apps` and external Flatpak agree on the exact user ref/commit; the exported desktop entry opens the app |
| Catalog approves a new stable Release | Explicit checking offers the approved version without a core upgrade; identical commits are unchanged, downgrade and same-version replacement are refused |
| Download failure | Offline, 404, rate limiting, TLS failure, stalled/slow transfer and transient 5xx show distinct actionable errors; retry/deadline limits hold and no partial package is deployed |
| Cancellation / space | Cancel during retry wait, download and deployment; inspect actual installed state and partial files, preserving the previous app where deployment has not changed it; verify disk-full diagnostics |
| Invalid package | Altered manifest/bundle, unknown key, invalid signature, wrong app/arch/branch/commit and off-allowlist redirects are refused before app deployment |
| Runtime / ownership conflict | Missing or unapproved runtimes, unexpected operations/remotes, system/duplicate refs, concurrent external Flatpak changes are refused without silent takeover |
| External uninstall | Remove through Settings and inspect external Flatpak, then reverse the direction; Settings refreshes state, app data and shared runtimes remain |
| Calendar | Exercise background permission denial/partial approval/timeout/approval, closing the window, relogin, reminder activation and duplicate-service rejection; native data stays untouched |
| ListenFree | Check portal-selected files after restart, playback/seeking/audio devices, MPRIS, credential-save failure/logout and the excluded web-login message with isolated non-personal inputs |

Record actual versions/commits, visible error text and diagnostic log paths for each
manual scenario. Do not treat a screenshot, compiled workflow or successful build
as lifecycle acceptance. See [widget integration](WidgetIntegration.md) for read-only app summaries.

## Unified Flatpak CLI

`kos-apps` links the same backend as Settings, is installed with core Settings, and
requires neither a graphical session nor a replacement installer download:

```sh
kos-apps status --app calculator
kos-apps check-update --app calculator
kos-apps install --app calculator --yes
kos-apps update --app calculator --yes
kos-apps uninstall --app calculator --yes
./tools/kosctl install apps status --app calculator
```

Mutations ask for terminal confirmation unless `--yes` is explicit; without a TTY
and without `--yes`, they are refused. SIGINT/SIGTERM request cancellation; the CLI
waits for the real inventory re-query instead of promising rollback. Stdout contains
one JSON result (including actual state and diagnostic log path), while progress
is printed to stderr. Missing publisher trust or bundles do not trigger online source setup or a
source-install fallback. `tools/install-apps.sh` defaults to this backend; batches
stop on the first failure, retaining earlier successes.

The source CLI below remains an explicit legacy/developer interface, not a
Discover-managed package installation. To use it through the wrapper, specify
`./tools/install-apps.sh --backend=source status --app calculator`. Source version
selection and build dependency checks are source-only. No automatic migration or
data copying is performed.

## Source installer commands

```sh
python3 tools/app-installer.py --app calculator check-update
python3 tools/app-installer.py --app calculator check
python3 tools/app-installer.py --app calculator install --version 0.2.0
python3 tools/app-installer.py --app calculator status
python3 tools/app-installer.py --app calculator update
python3 tools/app-installer.py --app calculator uninstall
```

`--version X.Y.Z` is an optional consistency requirement against the discovered
latest stable release, not an arbitrary tag/revision selector. Only numeric,
three-component semantic versions without prerelease/build suffixes are
accepted. Update comparisons are numeric; downgrades and changed revisions
under the same version are refused.

- `check-update` discovers and validates release metadata without building.
- `check` additionally downloads/verifies source and runs real CMake configure
  to resolve the application's actual development dependencies. It does not
  build or install the application.
- `install` / `update` configure, build and install an immutable version before
  publishing it. An identical installed revision is idempotent. `update`
  requires an existing managed installation.
- `status` / `uninstall` are strictly offline. Uninstall removes only validated
  installer-owned activation links, immutable versions and ownership metadata;
  application settings and user data are preserved. Diagnostic logs remain.

The installer never runs sudo, installs system packages, replays a failed build,
or starts an application. Install Python 3, CMake, Ninja, a C++ compiler and the
app's documented development dependencies with your distribution's package
manager. Configure failures are `DEPENDENCY_UNSATISFIED`, with a private log to
inspect; missing tools are named explicitly.

ListenFree additionally requires its checksum-pinned private audio/JavaScript SDK.
Prepare it using the independent repository's documented SDK script in a stable
location, and export `LISTENFREE_SDK` when launching Settings or the CLI. The
source installer does not bootstrap that SDK automatically. Without it, the
operation stops with `DEPENDENCY_UNSATISFIED`; the configure log contains the
preparation instructions. The same SDK environment is required for later updates.

## Source installer result protocol

Stdout is JSON Lines. Every operation ends with exactly one `type: "result"`
record; earlier `type: "progress"` records are optional. Child output goes only
to a mode-0600 log, never into this protocol.

```json
{"schemaVersion":1,"appId":"org.nextks.calculator","action":"status","stage":"status","type":"result","success":true,"code":"INSTALLED","version":"0.1.0","revision":"0123456789012345678901234567890123456789","details":{"installed":true,"managed":true,"available":true,"version":"0.1.0","revision":"0123456789012345678901234567890123456789","currentVersion":"0.1.0","currentRevision":"0123456789012345678901234567890123456789","desktopFile":"/home/example/.local/share/applications/org.nextks.calculator.desktop","root":"/home/example/.local/share/nextkde-apps/org.nextks.calculator"}}
```

`available` means the local allowlisted engine supports this app; it does not
claim a release is published. Discovery errors such as `RELEASE_UNAVAILABLE`
remain errors and preserve known installed-version details. Successful
`check-update` includes `latestVersion` and `updateAvailable`. Conflicting
external installations return `EXTERNALLY_MANAGED`, `installed: true`,
`managed: false` and an existing fixed desktop path when one is available;
they are never adopted, upgraded or uninstalled. Consumers must not fabricate
an installed version from the catalog or from an error.

Exit statuses: 0 success, 2 expected failure (dependency/release/conflict/state),
3 child timeout, 130 cancellation, 1 unexpected installer error. Invalid CLI
arguments also produce one JSON result. `--help` prints usage normally.

## Source release publication and trust

The legacy **source backend** (not the catalog Flatpak updater) uses the fixed endpoint
`https://api.github.com/repos/NextKde/<repository>/releases/latest`.
A published stable, non-draft release must have a `vX.Y.Z` tag and exactly one
`<appId>.app-release.json` asset for the selected kos-apps application
(or `app-release.json` for ListenFree). Example manifest:

```json
{
  "schemaVersion": 1,
  "appId": "org.nextks.calculator",
  "version": "0.1.0",
  "revision": "0123456789012345678901234567890123456789",
  "archiveSha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
}
```

The example hash must be replaced with the actual SHA256. The optional
`archiveUrl` must equal
`https://codeload.github.com/NextKde/<repository>/tar.gz/<revision>`.
Metadata is limited to 256 KiB per response, compressed source to 256 MiB and
extracted source to 1 GiB / 100,000 entries. SHA256 is checked before extraction.
Traversal, symbolic links, hard links, special files and duplicate archive paths
are rejected. The source archive must have one top-level CMake project.

Initial requests stay within the exact repository's HTTPS GitHub/API/codeload
paths. Redirects may additionally target GitHub's fixed release asset hosts;
non-HTTPS URLs, credentials and other hosts are rejected. Connection reads time
out after 15 seconds. Unix main-thread signal deadlines bound each complete
metadata/archive attempt to 45/300 seconds, including DNS, redirects and headers.
The complete release discovery (both JSON requests plus retries) additionally
has a 90-second deadline. Nested deadlines never extend an earlier deadline.
Transient failures have at most three attempts with bounded backoff;
integrity/TLS errors, 404 and rate limits are not retried. 404 is
`RELEASE_UNAVAILABLE`; 429 (or exhausted GitHub 403 rate limit) is `RATE_LIMITED`,
with `retryAfter` and `rateLimitReset` details when provided by GitHub.

**Trust is the fixed NextKde GitHub publication over HTTPS, not cryptographic
release signatures.** The checksum binds source bytes to that publication but
is not an independent authenticity proof. CMake source is executable build
logic: installing explicitly trusts the allowlisted publisher. Builds are not
sandboxed. Never install untrusted source by editing the allowlist.

## Source installation storage, activation and ownership

KEY is the full `org.nextks.<app>` ID for Calendar/Calculator/Weather, and
`listenfree` for ListenFree. Old short-key roots are not adopted. Current native
business/configuration paths and the separate legacy purge are listed in
[the boundary contract](ProfileMigration.md).

- `${XDG_DATA_HOME:-~/.local/share}/nextkde-apps/KEY/versions/REVISION/`
- `.../KEY/current` — atomic symlink to the published immutable version
- `.../KEY/ownership.json` — exact owned revision and activation link inventory
- `${XDG_STATE_HOME:-~/.local/state}/nextkde-apps/KEY/{lock,logs/}`
- `~/.local/bin/EXECUTABLE` — owned symlink through `current/bin`
- `$XDG_DATA_HOME/applications/ID.desktop` — owned symlink through `current`
- `$XDG_DATA_HOME/dbus-1/services/NAME.service` — only when supplied by the app

CMake's installation prefix is the final immutable version path, not a renamed
staging path. Before publication the old `current` remains untouched. Build,
configure and install failures clean the candidate and preserve the old version.
Success retains prior versions until explicit prune or uninstall. Cancellation terminates the
entire child process group (TERM then KILL); the configured child deadline is
30 minutes per configure/build/install command. Direct SIGKILL or a forced
installer crash can bypass cleanup and leave a child build process running.

Existing user desktop/bin/service files and distro/Nix activation entries are
not overwritten. The installer checks executable PATH entries and system XDG
desktop/D-Bus locations. Calendar's PIM service must use its immutable
owned executable directly, not a systemd unit that could activate a different
installation. A conflicting current service/command is not replaced; the old
org.nextkde.Kos.Pim1 service name alone is no longer the same activation identity. Stop conflicting applications/services and resolve the package
ownership manually before choosing an independent installation.

A private `transaction.json` in the app state directory records the explicit
owned candidate and old/new inventories before mutation. Under the app lock,
the next invocation (including offline status/uninstall) recovers interruptions:
pre-commit publication rolls back; a committed ownership metadata replacement
completes publication forward and resumes stale activation cleanup. Interrupted
uninstall resumes only its journal-owned inventory. Journal/metadata writes and
publication directory changes are flushed before discarding recovery records.
Cancellation after commit can therefore leave the new version installed rather
than pretending the old version was retained.

Corrupt journals, replaced activation paths, or missing ownership metadata/current
links without a valid journal are refused. This intentionally favors retaining
files over guessing ownership. Do not remove or rewrite metadata to force an
operation. Multi-file uninstall is resumable, not instantaneously atomic; disk
failure or external file replacement can still require manual recovery. No automatic
stale-version garbage collection is performed; explicit cleanup-plan/prune keeps current
and one rollback revision (see the compatibility guide).

## Manual source installation checks

Use an isolated HOME/XDG directory before trying a real source release. Check
release discovery and dependency diagnostics, install an app, launch it from
its desktop entry, update to a newer version, cancel a build and confirm the
old launcher still works. Verify offline status/uninstall and that application
user data remains. Check that a distro/Nix or existing PIM activation yields a
conflict rather than replacing files. No compositor restart is needed for this
installer itself.
