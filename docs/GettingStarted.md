# Installation and everyday use

[简体中文](GettingStarted.zh-CN.md)

Start with the requirements below. The [distribution compatibility policy](DistributionCompatibilityPolicy.md)
explains how to read test results. If there is no guide for your system, use
[Other Linux distributions](#other-linux-distributions). On NixOS, use the [flake guide](nixos-quickstart.md).
Contributors verify changes only in a VM or hosted CI. Run commands from the repository root
as the logged-in desktop user. Never run `sudo ./tools/kosctl`.

## 1. Install requirements

Use this checklist for the default source build. Package names and the split between runtime
and development files vary by repository. Check the requirements of the revision you select.

| Stage | What to look for |
| --- | --- |
| Source and tools | Git, Python 3.9+, CMake 3.21+, Ninja, C and C++20 compilers, Go matching [go.mod](../services/data-service/go.mod), ECM, `pkg-config` and `wayland-scanner` |
| Core build | Qt 6.6+ development files including QML, Quick, Quick Controls, Wayland and matching private GUI headers. KF6 including Config, CoreAddons, IconThemes, GlobalAccel, KIO, KCMUtils and Service. Wayland, GTK 3/4, Fontconfig and libarchive development files |
| Native plugins | Matching KWin and KDecoration3 development files, Wayland server headers, OpenGL and libepoxy. CMake also checks the targets and dependencies exported by the KWin SDK. For a limited development build, `KOS_BUILD_KWIN_PLUGINS=OFF` omits the effects and decoration |
| Desktop runtime | Plasma 6 **Wayland**, KWin 6.6+, Qt 6.6+ and its QML modules, including Qt5Compat.GraphicalEffects, compatible [Quickshell 0.3.x](https://quickshell.org/docs/), session D-Bus and working `systemd --user` services |
| Deployment | Default system plugin deployment needs `sudo` and `kwriteconfig6` |
| Optional build features | Fcitx5Core 5.0.24+ with ModuleDBus enables the Fcitx5 panel. Flatpak 1.12+ and OSTree 2021.4+ development files enable the default build's optional Flatpak backend. See [optional integrations](#optional-integrations-and-spatial-wallpaper) |

`./tools/kosctl doctor` checks tools and runs the same CMake configuration as `kosctl build`
in a temporary directory. It checks the core project and, with KWin plugins enabled, the separate
Glass project. It uses CMake and `pkg-config` search paths from your environment, such as
`CMAKE_PREFIX_PATH` and `PKG_CONFIG_PATH`. Follow the first CMake error to the missing or incompatible
interface, then rerun the check. A configuration pass covers CMake's dependency checks. Use
`kosctl build` for full compilation and Go toolchain resolution. Verify KWin plugin loading after login.

Desktop runtime checks report Plasma, Quickshell, Qt, the next-login KWin executable, session
D-Bus and the systemd user manager. If a probe cannot inspect the current Wayland session, it
reports it as unchecked. Core source installation and `start` require a reachable user manager
and session bus. Run them from your logged-in user session if either is unreachable. The standalone
`build` command works without a graphical session or user manager.

See the [input method guide](InputMethodIntegration.md#extension-installation) for
Fcitx5 package selection, enabling the panel after adding Fcitx5 and preserving installed adapters.

The full recipes below include optional Fcitx5 panel dependencies. Without Fcitx5 you can omit `fcitx5`, `fcitx5-devel`, `libfcitx5core-dev` and `fcitx5-modules-dev`. `kosctl install` selects these packages only when the `fcitx5` command is present.

### Arch Linux

```sh
sudo pacman -S --needed \
  git python quickshell cmake ninja gcc qt6-base qt6-declarative \
  qt6-tools qt6-translations qt6-quick3d qt6-svg qt6-imageformats qt6-5compat qt6-wayland \
  go curl extra-cmake-modules wayland wayland-protocols gtk3 gtk4 pkgconf flatpak ostree gnupg libarchive \
  kwindowsystem kiconthemes kglobalaccel \
  kio patchelf kwin kconfig ki18n kguiaddons kcmutils \
  kcoreaddons kdecoration gettext libxcb vulkan-headers
```

### Debian 13 (trixie)

The wrapper supports checking and selecting stable or an explicit version:

```sh
bash tools/install-debian13.sh --check
bash tools/install-debian13.sh --version v0.1.0 --start
```

The tag above is an existing historical example; choose the current published release.
Omit `--version` for Latest; use `--version main` only for development. Do not infer native
Debian acceptance from the wrapper being tested in Ubuntu. Missing distro SDK versions can still
prevent a build. The wrapper belongs to the logged-in user and keeps its prefix under HOME.

The wrapper prepares Git and Python 3, selects the source revision and handles Quickshell and backports.
With current sources it calls `kosctl install --deps=auto` and requests desktop integrations such as Bluetooth
and clipboard support through the [shared APT adapter](../tools/lib/dependencies/debian.sh).
Direct `kosctl install` retains its existing on-demand behavior. For older tags the wrapper uses its bundled
adapter when available, otherwise it relies on the older installer.

Use `--no-deps` to skip APT and backports setup when dependencies are already present. This requires Git,
Python 3, Quickshell and a target revision supporting `--deps=manual`. The wrapper stops on older revisions
that lack manual mode. System plugin writes still require authorization.

Manual dependency reference for Debian-family systems:

```sh
sudo apt install \
  git python3 cmake ninja-build g++ golang-go curl patchelf quickshell \
  libgtk-3-dev libgtk-4-dev libflatpak-dev libostree-dev flatpak gpgv libarchive-dev \
  qt6-base-private-dev libfontconfig-dev \
  pkg-config extra-cmake-modules libwayland-dev wayland-protocols libxkbcommon-dev qt6-base-dev qt6-declarative-dev \
  qt6-tools-dev qt6-l10n-tools qt6-translations-l10n qt6-quick3d-dev qt6-svg-dev qt6-wayland-dev qt6-image-formats-plugins \
  qt6-5compat-dev libqt6svg6 qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts qml6-module-qtquick-dialogs qml6-module-qtquick-window \
  qml6-module-qtquick-effects qml6-module-qtqml-models qml6-module-qtqml-workerscript qml6-module-qt5compat-graphicaleffects libkf6windowsystem-dev libkf6iconthemes-dev libkf6globalaccel-dev \
  libkf6kio-dev libkf6calendarcore-dev kwin-dev libdrm-dev libgbm-dev libepoxy-dev libxkbcommon-x11-dev \
  libkf6config-dev libkf6i18n-dev libkf6guiaddons-dev libkf6kcmutils-dev libkf6coreaddons-dev libkdecorations3-dev libplasma-dev \
  gettext libvulkan-dev zlib1g-dev libxcb1-dev libxcb-composite0-dev libxcb-randr0-dev libxcb-res0-dev \
  libxcb-shm0-dev libxcb-sync-dev libxcb-xfixes0-dev libxcb-damage0-dev libxcb-render0-dev libxcb-shape0-dev libxcb-cursor-dev \
  libxcb-keysyms1-dev libxcb-icccm4-dev libxcb-image0-dev libxcb-util-dev
```

### Ubuntu 26.04 (resolute)

Use the Debian-family package list above. Confirm that a source for Quickshell 0.3.x is available, then use `kosctl doctor` to check the SDK and runtime dependencies.

### Fedora 44 (community-contributed)

`kosctl doctor` checks the development interfaces. `kosctl install` installs missing packages through DNF. The list
below covers the core and KWin packages for a manual install. This community recipe is not official Fedora runtime
acceptance:

```sh
sudo dnf install \
  git python3 cmake ninja-build gcc-c++ golang curl patchelf pkgconf-pkg-config gettext \
  quickshell extra-cmake-modules gtk3-devel gtk4-devel flatpak-devel ostree-devel flatpak gnupg2 \
  fontconfig-devel libarchive-devel \
  wayland-devel wayland-protocols-devel libxkbcommon-devel \
  qt6-qtbase-devel qt6-qtdeclarative-devel qt6-qttools qt6-qttools-devel qt6-qttranslations qt6-qtquick3d-devel \
  qt6-qtsvg-devel qt6-qtwayland-devel qt6-qtimageformats qt6-qt5compat-devel \
  qt6-qtbase-private-devel \
  kf6-kwindowsystem-devel kf6-kiconthemes-devel kf6-kglobalaccel-devel \
  kf6-kio-devel kf6-kcalendarcore-devel kf6-kconfig-devel kf6-ki18n-devel \
  kf6-kguiaddons-devel kf6-kcmutils-devel kf6-kcoreaddons-devel \
  libplasma-devel kdecoration-devel \
  kwin-devel libdrm-devel mesa-libgbm-devel libepoxy-devel \
  vulkan-headers vulkan-loader-devel zlib-devel libxcb-devel
```

Qt base/QPA private headers ship in `qt6-qtbase-private-devel`; QuickPrivate ships in
`qt6-qtdeclarative-devel`. `qt6-qttools` provides `qdbus-qt6`, which `kosctl` and Stage Manager
resolve automatically on Fedora (where `qdbus6` is not shipped). Fedora uses a
single `libxcb-devel`, unlike Debian's split extension packages. Clipboard history also needs
`wl-clipboard` and `cliphist` (`sudo dnf install wl-clipboard cliphist`); `doctor` warns when they
are missing.

Fedora package availability does not guarantee Quickshell 0.3.x. Check the version reported
by `kosctl doctor`; if the repository package is older, use a compatible 0.3.x build from
an appropriate source as described above. This dependency helper does not upgrade a
source-installed Quickshell or certify desktop runtime compatibility.

### Fedora 45 (community-contributed)

Fedora 45 ships Quickshell 0.2.1, which is older than the required 0.3.x. The Shell then fails
to load its configuration (`Non-existent attached object` in `StatusTooltip.qml`) and
`kos-shell.service` restarts continuously, so the screen alternates between a loading screen
and the desktop. Install a 0.3.x build from the
[`errornointernet/quickshell`](https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/)
COPR before installing KOS:

```sh
sudo dnf copr enable -y errornointernet/quickshell
sudo dnf upgrade -y quickshell        # 0.2.1 -> 0.3.2
qs --version                          # must report 0.3.x
```

`dnf install quickshell` reports the package as already installed and leaves 0.2.1 in place;
`dnf upgrade` selects the COPR build. `quickshell-git` is the alternative when a development
build is required (`sudo dnf install -y --allowerasing quickshell-git`).

Install the remaining dependencies from the Fedora 44 list above and check for missing packages with `kosctl doctor`.

Then install the desktop:

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update
./tools/kosctl doctor
./tools/kosctl install
./tools/kosctl start
```

Log out and back in so KWin loads the new effects and decoration. If the Shell had been
crash-looping, `systemctl --user reset-failed kos-shell` clears the failed unit state before
`start`.

The installation and first start above were exercised on Fedora 45 (KDE Plasma Desktop) with
Plasma 6.8.3, KWin 6.8.3, Qt 6.11.2 and Quickshell 0.3.2 from the COPR. This community recipe
is not official Fedora runtime acceptance.

### openSUSE Tumbleweed (community-contributed)

Tumbleweed does not currently provide Quickshell 0.3.x in its default repositories. Add the signed
DankLinux OBS repository, then install Quickshell with the build dependencies:

```sh
sudo zypper addrepo --refresh --priority 120 \
  https://download.opensuse.org/repositories/home:/AvengeMedia:/danklinux/openSUSE_Tumbleweed/ \
  danklinux-obs
sudo zypper refresh danklinux-obs

sudo zypper install \
  quickshell \
  git python313 cmake ninja gcc-c++ go curl patchelf \
  pkgconf-pkg-config gettext-tools \
  flatpak-devel libostree-devel libarchive-devel \
  qt6-base-common-devel qt6-declarative-devel qt6-declarative-imports \
  qt6-tools-devel qt6-linguist-devel qt6-translations \
  qt6-quick3d-devel qt6-quick3d-imports qt6-svg-devel qt6-imageformats \
  qt6-wayland-devel qt6-wayland-imports \
  qt6-qt5compat-devel qt6-qt5compat-imports \
  qt6-base-private-devel qt6-declarative-private-devel \
  kf6-extra-cmake-modules \
  wayland-devel wayland-protocols-devel \
  gtk3-devel gtk4-devel \
  libxkbcommon-devel libxkbcommon-x11-devel \
  kf6-kwindowsystem-devel kf6-kiconthemes-devel kf6-kglobalaccel-devel \
  kf6-kio-devel kf6-kcalendarcore-devel kf6-kconfig-devel kf6-ki18n-devel \
  kf6-kguiaddons-devel kf6-kcmutils-devel kf6-kcoreaddons-devel \
  kwin6-devel kdecoration6-devel libplasma6-devel \
  libdrm-devel libgbm-devel libepoxy-devel libxcb-devel libX11-devel \
  vulkan-devel zlib-devel
```

Current Tumbleweed installs the libxkbcommon headers below `/usr/include/libxkbcommon`; export that
prefix before building. Quickshell must also match the installed Qt version, including after a
Tumbleweed Qt update.

```sh
export CPATH="/usr/include/libxkbcommon${CPATH:+:$CPATH}"
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update main
./tools/kosctl doctor
./tools/kosctl install
./tools/kosctl start
```

Log out and back in after installation so KWin loads the new effects and decoration. A later KWin
package upgrade also needs the effect plugins rebuilt; see
[Rebuilding KWin plugins after a system KWin upgrade](#rebuilding-kwin-plugins-after-a-system-kwin-upgrade).

### Other Linux distributions

NextKDE maintains dedicated installation paths for Arch Linux, Debian, Ubuntu, Fedora, openSUSE Tumbleweed and NixOS. All other distributions, including derivatives, share the manual dependency workflow.

1. Review the [build and runtime checklist](#1-install-requirements). Check your session and user
   services before planning a desktop takeover.
2. Install equivalent dependencies with your preferred package manager or another suitable method.
   Look for headers, CMake modules and `pkg-config` files as well as runtime libraries.
3. Follow [step 2](#2-select-and-install) only through `./tools/kosctl update`. Run it on its
   own, without the rest of the command chain. Run `./tools/kosctl doctor --deps=manual`, compare component
   versions and check the KWin SDK against the installed compositor. Run `./tools/kosctl build`
   to check the build without installing packages or deploying the desktop. Resolve the first
   missing requirement and retry.
4. Run `./tools/kosctl install --deps=manual` and then `./tools/kosctl start` on the same revision.
   Log out and back in or reboot to verify the plugins. Use a checkout whose `kosctl` help lists
   this option. If the latest release predates the option, select `main` to try the development build.

### Dependency installation modes

- **Automatic** is the default for a new install. The installer recognizes Arch Linux, Debian 13,
  Ubuntu 26.04 and 26.10, Fedora 44 and 45, and openSUSE Tumbleweed with their matching package tools.
  It first checks CMake configuration using the available development files. If configuration
  fails, it can offer missing packages from the matching recipe, then run the build with the updated
  dependencies. A missing Quickshell can also be installed through the matching recipe.
- **Manual** uses dependencies you supply. Use `--deps=manual` with `doctor`, core `install`, or
  `kwin-rebuild`. Unrecognized systems, versions, or missing package tools select manual mode
  automatically. Derivatives can use the common build even if they share a package manager with
  a listed system. System KWin plugin writes still request authorization.

`doctor` reports the selected mode and reason, then checks actual dependencies without loading
an installer recipe or querying package databases. A successful core install saves the preference for
future commands and Settings updates. An automatic fallback applies to that invocation. To keep
manual mode across upgrades, choose `install --deps=manual`. Use `install --deps=auto` to switch back. The Settings
updater keeps manual mode when selecting another revision, so updating to a revision without
that option stops at installation. NixOS continues to use the [flake](nixos-quickstart.md).

### Optional integrations and spatial wallpaper

NetworkManager, WirePlumber/PipeWire, BlueZ, brightnessctl, wl-clipboard/cliphist, xdg-utils and
Spectacle supply per-feature integration. Package names differ by distro.
`KOS_BUILD_KWIN_PLUGINS=OFF` omits native effects/decoration for limited development builds.

Spatial wallpaper and other on-device AI services are installed and managed separately from
**Settings → Apps & Services → Services**, where missing build dependencies (such as OpenCV and
Qt Quick 3D) are reported so you can install them for your distribution when needed.

## 2. Select and install

**For a first install, we recommend a shallow clone (`--depth 1`).** The repository has a large
history. Fetching just the latest commit on the default branch and its full source tree saves
bandwidth and disk space. If you already have a checkout, enter its directory and start with
`./tools/kosctl update`.

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

Default update selects GitHub Latest official Release; `update main` explicitly selects development.
Selection stops on dirty sources or fetch/API errors. It only changes source; install deploys the
checkout and start applies services. `kosctl version` distinguishes Installed and Source.
New KWin plugins and desktop takeover require logout/login or reboot.
`kosctl update` keeps a shallow clone shallow when switching versions. Full clones retain their history.

For a source checkout installed with `kosctl install`, Settings → About also offers
Check for updates with two channels: **Stable** follows the latest official GitHub Release
tag, and **Dev** follows `origin/main`. The choice is saved per install
(`~/.config/kos/update-channel`); a release install starts on Stable and a development
checkout on Dev. It refuses dirty trees or in-progress Git operations,
builds incrementally, and asks for administrator authorization for system plugin writes
and any automatic package installation. The build and user files stay user-owned.
The first install after this feature must run `./tools/kosctl install` once from
the checkout so the release record includes its path. Switching channels checks out the
selected revision (detached); local commits stay on their branches. Stable requires a
GitHub `origin` with an official Release. Updated KWin plugins still require logout/login
or a compositor restart.

## Optional standalone applications

Calendar, Calculator and Weather share the independent `NextKde/kos-apps`
repository/version/Release with separate `org.nextks.<app>` packages and
`apps/org.nextks.<app>` source directories. ListenFree stays independent. Check the signed catalog for compatible releases. Old Flatpak IDs remain separate.
There is no automatic rename, removal or data migration.

```sh
./tools/kosctl install apps
./tools/kosctl install apps --app calendar
./tools/kosctl install apps --with-listenfree
./tools/kosctl install apps check-update --app weather
```

The dispatcher defaults to `kos-apps`, the same user-Flatpak backend as Settings.
Default selection is Calendar (including tasks), Calculator and Weather; ListenFree
requires explicit selection. Mutations require terminal confirmation or `--yes`.
The route uses GitHub Release bundles listed in a signed application catalog.
SHA-256 is required; developer signatures are optional unless specified by the
catalog entry. Explicit Install/Update may prepare the approved Flathub runtime
source for missing dependencies. Applications themselves stay on GitHub Releases;
no Flathub app listing or hosted NextKde Flatpak repository is required.
Installation still requires a real compatible stable Release. There is no silent
source-build fallback. Normal uninstall preserves app data. Libflatpak may create
a URL-less bundle origin, and a prepared runtime source can remain after cancellation.

Settings → Applications and services provides manual
checks, automatic checks and notifications. The background agent checks metadata;
it does not install updates automatically. Discover is not promised to detect these
GitHub bundle updates. See [catalog and update behavior](app-store/SignedCatalog.md)
and [submission / Qt runtime instructions](https://github.com/NextKde/appCatalog).

Explicit `--backend=source` retains legacy/developer source Releases and local
builds; these are not Discover-managed packages. Build dependencies and custom
SDK/video builds are documented by each independent repository, including
[ListenFree](https://github.com/NextKde/ListenFree). Root application presets and
ON build switches are no longer supported. Neither backend automatically migrates
legacy players or personal data.
Use `update`, `status`, `check-update` or `uninstall` through the same app dispatcher.
Calculator currency conversion uses a dated offline reference, not live rates.
See [apps](../apps/README.md) for repository ownership and lifecycle usage.


## Desktop takeover and optional lockscreen

Core installs `org.kos.desktop` and saves Plasma's previous ShellPackage before selecting the
wallpaper-only desktop. DeskCenter owns files; Plasma no longer duplicates panels/folder view.
Changes apply next login; uninstall restores the prior shell. KOS's notification owner can be
blocked by another notification daemon, so inspect the reported D-Bus owner if notifications are empty.

```sh
./tools/kosctl install lockscreen
./tools/kosctl uninstall lockscreen
```

The lock screen is optional. If core is installed, `uninstall lockscreen` removes the skin and leaves
the desktop package selected. If you installed only the lock screen, removal restores your previous
Plasma shell. Uninstalling core also removes the KOS skin.
The SDDM theme has no supported installer; old system theme leftovers require the printed manual
recovery instructions. Do not restart a display manager during an active user session without
accounting for session termination.

## Daily use

```sh
./tools/kosctl update &&
./tools/kosctl install &&
./tools/kosctl start
./tools/kosctl version
systemctl --user status kos-platform.service kos-data.service kos-shell.service
journalctl --user -u kos-platform.service -u kos-data.service -u kos-shell.service -f
```

Before upgrading, back up personal data. Managed runtime/config backups live in
`${XDG_STATE_HOME:-$HOME/.local/state}/kos/install-backups/`; they do not cover all system plugins,
dependencies or application data. Deployment is not atomic. See [rollback constraints](Releasing.md#backups-and-rollback)
for reinstalling a compatible old tag and restoring configuration with services stopped.

Settings → About updates the source checkout in place: it writes progress and a full log under
`${XDG_STATE_HOME:-$HOME/.local/state}/kos/update/`, can outlive the Settings window, and leaves
the running Shell untouched until you choose Restart KOS. If authorization or the build fails,
the source checkout may already be updated; check the log and retry before logging out.

If you decline permission to install KWin plugins, the user files and service definitions may
already have changed. Installation stops before desktop takeover and recording success. The previous
`release.json`, if present, stays in the installation backup. Fix the reported issue and run the
printed retry command in the same checkout before logging out. It includes your dependency preference.

```sh
./tools/kosctl uninstall
```

Core uninstall stops the services and restores the previous Plasma shell if KOS is still selected.
If it cannot verify restoration, it keeps the desktop package and saved selection. Check write access
to `plasmashellrc` and retry. If authorization to remove system plugins fails, the plugin manifest
and saved KWin settings remain available. Rerun `./tools/kosctl uninstall` to finish cleanup.

Personal state and independent apps remain. Log out and back in or reboot after successful removal.
On NixOS, follow the [declarative flake guide](nixos-quickstart.md).

### Rebuilding KWin plugins after a system KWin upgrade

KWin effect plugins embed the exact KWin ABI version (`EffectPluginFactory<version>`). After a
distribution upgrade changes KWin (for example `6.7.5` → `6.8.3`), KWin refuses previously built
`glass`, `kos_bridge`, `kos_context_menu_input`, `kos_dock_window_animation`, and `stageanim13`
plugins, leaving rounded corners and liquid glass disabled until rebuilt. The glass effect
can also be unavailable if the plugin is missing or unsupported by the current environment.
After two inactive and unsupported replies, the Shell paints a readable QML plate and emits
one warning and one notification pointing to **Settings → Integration Status**. A supported
but inactive effect does not trigger the fallback. The probe retries untrustworthy replies and
checks for recovery every 30 seconds while degraded.

`./tools/kosctl doctor` reports the SDK headers selected by CMake and the installed
`kwin_wayland` executable that will run at the next login. It checks effect ABIs on disk and
queries KWin's D-Bus service for the running version and effect load state. An unreadable ABI or
an unavailable compositor is reported as unchecked. A loaded effect can still refer to the
previous install until login or reboot.

Core installation and `kwin-rebuild` stop before copying plugins to the system if the configured
SDK or staged effect ABI conflicts with the target KWin. To replace effects built for a previous
KWin, install matching development packages, then rebuild and reinstall.

```sh
./tools/kosctl kwin-rebuild
```

`kwin-rebuild` builds the effects, decoration and supporting plugin files for the installed KWin ABI.
It asks for permission to publish them under `/usr` and leaves window preferences, services and
the Plasma shell selection alone. **Settings → Integration Status → Rebuild Now** runs the same
command in a development session. Use `./tools/kosctl install` to redeploy the entire desktop.

Cancelling during compilation or quitting Settings sends a termination signal to the rebuild
process group. Once plugin copying starts, installation continues and the page reports the
actual result. On exit, Settings waits up to ten seconds for a running rebuild to finish.

NixOS manages KWin plugins in the system profile. There, `kosctl kwin-rebuild` only points to
the declarative installation guide. Update the flake input and rebuild the system.

```sh
sudo nixos-rebuild switch --flake .#your-host
```

Log out and back in or reboot after installation or a rebuild. `kosctl start` restarts the user
services. KWin loads the new plugins in the next session. Run `./tools/kosctl doctor` then to check them.

The QML fallback covers only Shell surfaces. The SDDM greeter runs before the Shell and remains
without glass until you rebuild the plugins and restart the session.
