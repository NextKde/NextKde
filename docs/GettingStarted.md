# Installation and everyday use

[简体中文](GettingStarted.zh-CN.md)

Use a KDE Plasma 6 **Wayland** session, KWin 6.6+, Quickshell 0.3.x and Qt 6.6+ with matching
KF6/KWin development packages. Native plugins must match the running compositor ABI.
See [release notes](releases/v0.1.1.md) for actual tested environments; package recipes below
are not proof that every distro has passed end-to-end acceptance. Contributor verification is VM/CI only.
Run as the logged-in desktop user, not `sudo ./tools/kosctl`; commands are from the repository root.

## 1. Install requirements

Source selection needs Git and Python 3.9+. Core builds require CMake, Ninja, C++20, Go, Qt/KF6,
Wayland and KWin development dependencies. `kosctl doctor` reports missing prerequisites;
`install` can install build packages on Arch/Debian-family and Fedora systems.
Install Quickshell 0.3.x from an appropriate distribution source or its
[upstream instructions](https://quickshell.org/docs/); package availability varies.

The full recipes below include optional Fcitx5 panel dependencies. Without Fcitx5 you can omit `fcitx5`, `fcitx5-devel`, `libfcitx5core-dev` and `fcitx5-modules-dev`. `kosctl install` selects these packages only when the `fcitx5` command is present.

### Arch Linux

```sh
sudo pacman -S --needed \
  git python quickshell cmake ninja gcc qt6-base qt6-declarative \
  qt6-tools qt6-translations qt6-quick3d qt6-svg qt6-imageformats qt6-5compat qt6-wayland \
  go curl extra-cmake-modules wayland wayland-protocols gtk3 gtk4 pkgconf flatpak ostree gnupg libarchive fcitx5 \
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
Manual dependency reference for Debian-family systems:

```sh
sudo apt install \
  git python3 cmake ninja-build g++ golang-go curl patchelf quickshell \
  libgtk-3-dev libgtk-4-dev libflatpak-dev libostree-dev flatpak gpgv libarchive-dev \
  qt6-base-private-dev libfontconfig-dev libfcitx5core-dev fcitx5-modules-dev \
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

`kosctl doctor` checks these packages; `kosctl install` installs missing build packages through dnf; the list
below covers the core and KWin packages for a manual install. This community recipe is not official Fedora runtime
acceptance:

```sh
sudo dnf install \
  git python3 cmake ninja-build gcc-c++ golang curl patchelf pkgconf-pkg-config gettext \
  quickshell extra-cmake-modules gtk3-devel gtk4-devel flatpak-devel ostree-devel flatpak gnupg2 \
  fontconfig-devel libarchive-devel fcitx5-devel \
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
  flatpak-devel libostree-devel fcitx5-devel libarchive-devel \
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
builds incrementally, and requests authorization for system KWin plugins before replacing
the user runtime. The build and user files stay user-owned. Dependency installation and
system plugin changes can require sudo. The first install after this feature must run `./tools/kosctl install` once from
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

Lockscreen is optional and separate from core. Core uninstall also removes an installed KOS skin.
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

Settings → About updates the checkout in the background, even after you close Settings.
A source install with system KWin plugins checks the staged files and requests administrator
access before replacing the user runtime. It honors a configured `SUDO_ASKPASS` and otherwise
prefers KDialog. Running `python3 tools/update/kos-update-agent.py --run` in a foreground
terminal uses that terminal for sudo. Add `--askpass` to request a graphical prompt.

Progress is stored under `${XDG_STATE_HOME:-$HOME/.local/state}/kos/update/`. Open the log
in Settings or look in its `logs/` subdirectory for the last 20 operations (up to 4 MiB each).
The checkout may already have changed when authorization or installation fails. Check the log
and retry before logging out. Plugin publication attempts to restore the previous files on
failure. If restoration fails, the log identifies retained backups. This does not roll back
user files or guarantee recovery from power loss.

```sh
./tools/kosctl uninstall
```

Core uninstall stops/removes managed files/units and restores Plasma's previous ShellPackage.
Personal state is retained; logout/login or reboot to restore the session. Optional standalone apps
are separate. NixOS uses [declarative flake installation](nixos-quickstart.md), not source updates in store.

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

`./tools/kosctl doctor`, `./tools/kosctl start`, and **Settings → Integration Status** report the
mismatch between installed plugin ABI and the system KWin version. To recover, make sure KWin
development packages match the upgraded KWin, then rebuild and reinstall:

```sh
./tools/kosctl kwin-rebuild    # rebuilds only the KWin effects, then installs them into /usr
```

`kwin-rebuild` is the targeted fix: it compiles just the effect plugins and the glass effect for
the installed KWin ABI and installs them (it prompts for administrator permission), without
rebuilding or redeploying any other KOS component. From a development session, **Settings →
Integration Status → Rebuild Now** runs the same command for you and streams its progress; the
manual `./tools/kosctl install` also works and additionally rebuilds and redeploys the rest of KOS.

Cancelling during compilation or quitting Settings sends a termination signal to the rebuild process group. Once plugin copying starts, installation continues and the page reports the actual result. On exit, Settings waits up to ten seconds for a running rebuild to finish.

NixOS manages KWin plugins in the system profile; `kosctl kwin-rebuild` only reports the
declarative path there. Update the flake input and rebuild the system instead:

```sh
sudo nixos-rebuild switch --flake .#your-host
```

Log out and log back in (or reboot) so KWin loads the rebuilt plugins.

The SDDM greeter runs before the Shell and does not get this QML fallback. It remains without glass
until the plugins are rebuilt and the session is restarted; this recovery covers Shell surfaces
only.
