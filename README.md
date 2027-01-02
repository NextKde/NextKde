<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/nextkde-logo-dark.svg">
    <img src="docs/images/nextkde-logo.svg" width="80" height="80" alt="NextKDE logo">
  </picture>
</p>

<h1 align="center">NextKDE</h1>

<p align="center"><strong>A Quickshell desktop for KDE Plasma.</strong><br>
Liquid glass, a floating dock, and a workspace you can make your own.</p>

<p align="center">
  <a href="https://nextkde.github.io/.github/"><img src="docs/images/website-en.svg" width="216" height="46" alt="Official website"></a>
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="#features">Explore</a> ·
  <a href="docs/Development.md">Develop</a>
</p>

<p align="center">
  <strong>English</strong> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.ar.md">العربية</a>
</p>

<p align="center"><code>Plasma 6 / Wayland</code> &nbsp; <code>Quickshell 0.3.x</code> &nbsp; <code>Qt 6</code></p>

![NextKDE desktop with Liquid Glass widgets and a floating Dock on the left, Material Design widgets and a full-width Dock on the right](docs/images/desktop.webp)

<p align="center"><sub>Liquid Glass (left) · Material Design (right)</sub></p>

NextKDE's desktop experience extends to a growing family of companion apps:
Calendar (including tasks), Weather and Calculator are available as optional apps, while
[KMusic](https://github.com/NextKde/NkMusic) brings music into the mix.

![The NextKDE App Suite: Calendar, KMusic, and Weather in slim tablet frames](docs/images/apps-showcase.webp)

---

## Features

### Spatial and live wallpapers

- **3D spatial wallpapers**　Add depth with optional on-device AI and watch nearby branches drift in front of the clock.
- **Live wallpapers**　Explore five scenes with fireflies, underwater light, a black hole, stars and weather.
- **Photo slideshows and previews**　Preview a folder of photos full-screen, then pick a schedule and transition.
- **Gradients and color picking**　Sample colors from the screen to create your own gradient.

### Design and personalization

- **Liquid Glass**　See wallpaper colors bend around the Dock, or switch to soft-light or frosted glass.
- **Material Design**　Match your wallpaper with Monet or use traditional Chinese or Japanese palettes.
- **Themes and icons**　Import KDE themes, change cursors and give icons a tint or a monochrome look.
- **Text and accessibility**　Scale desktop and Settings text independently and reduce motion.
- **Startup and lock screen**　Set a splash image and add an optional lock screen with a calendar, weather and lyrics.

### Stage Manager and windows

- **Stage Manager**　Group an editor and browser, then bring both back with one click on the sidebar.
- **Workspace overview**　Press Meta+Tab to browse virtual desktops and switch to or close windows.
- **Window animations**　Minimize into the Dock with Genie, or choose scaling and fading effects.
- **Window decoration**　Tune corners and shadows and save window button rules per app.

### Apps and updates

- **NextKDE apps**　Choose Calendar with tasks, Notes, NkMail, Weather, Calculator, KMusic or ListenFree.
- **App updates and desktop maintenance**　Review downloads and app updates in Settings. Choose Stable or Canary for the desktop.

### Dock and top bar

- **Floating Dock**　Dock on the bottom or sides, zoom on hover and hide automatically or by app.
- **Dock window previews**　Pick a preview, middle-click to open a new window or organize pins with dividers.
- **Dock widgets**　Scroll through time, weather, music and system cards. Hover for details.
- **Top bar and global menu**　Tuck away tray icons, use supported app menus or merge the bar into the bottom Dock.

### Widgets and extensions

- **Widget gallery**　Preview 44 styles across 12 bundled packs at different sizes.
- **Desktop widget layout**　Drag, resize and configure multiple instances of the same widget.
- **Plugins and development**　Build desktop and Dock widgets in QML or share your own live wallpaper packs.

### Companions and screen time

- **Dock Buddy**　Choose a cat, robot, pair of specs or ghost for your Dock and write custom messages.
- **Break reminders**　Set focus and break times and let your companion remind you to stretch or look away.
- **Screen time**　Find your most-used apps today and explore a 60-day activity heatmap.

### Music and daily updates

- **Music and lyrics**　Match the player to album colors, skip tracks from the Dock and see available lyrics.
- **Weather and forecasts**　Check current conditions on a compact card or expand it for the week ahead.
- **Clock and agenda**　Start a timer on the clock and keep your calendar, agenda and tasks beside it.

### Launcher and input

- **App launcher**　Choose one of four layouts, group apps into folders, rename them or paste new icons.
- **Quick search and shortcuts**　Tab between windows, apps and clipboard search. Remap seven global shortcuts.
- **Clipboard history**　Press Meta+V for text and images. Pinned items survive a history clear.
- **Fcitx5 input**　Style the candidate panel, change its layout and use supported right-click actions.

### Files and displays

- **Desktop files**　Label folders with colors and emoji. Paste a copied screenshot to save it as a PNG.
- **Grouped view and multiple displays**　Search four file categories by name and keep widget positions per display.

### Control Center and notifications

- **Control Center**　Press Meta+B for screenshots, Keep Awake, Night Light, dark mode and Do Not Disturb.
- **Network and Bluetooth**　Join Wi-Fi, check transfer rates and connect paired Bluetooth devices.
- **Audio and brightness**　Quiet the browser without affecting calls and adjust supported displays independently.
- **Notifications**　Review grouped messages and manage permissions, previews, banners, sounds and badges.

### System and maintenance

- **System monitoring and power**　Track CPU temperature, memory trends and battery health, then switch power profiles.
- **Background resources**　Use fg-schedd to compress background memory and exempt apps such as download managers.
- **Widget compatibility and recovery**　Find incompatible widgets and re-enable individual widgets paused after a crash.
- **Installation and Plasma recovery**　Check dependencies, rebuild plugins after KWin updates and restore Plasma on uninstall.

<small>Some features depend on hardware or system services. Clipboard history requires wl-clipboard and cliphist. App availability varies by system.</small>

## Get started

Use a **KDE Plasma 6 Wayland** session with **KWin 6.6+**, **Quickshell 0.3.x**,
and **Qt 6.6+**. Installation builds the platform service, Settings, KWin effects,
and window decoration.

The integrated font settings support Plasma **6.6–6.8**; see the
[version coverage and validation limits](docs/AppearanceArchitecture.md#font-backend-compatibility).

### 1. Prepare dependencies

Source selection also requires **Git** and **Python 3.9+**. You can try building NextKDE on any
distribution that provides the [required dependencies](docs/GettingStarted.md#1-install-requirements).
The guides below help you obtain them. See the [compatibility policy](docs/DistributionCompatibilityPolicy.md)
for runtime requirements and testing status.

| Distribution | Method | Installation guide |
| :--- | :--- | :--- |
| Arch Linux | Pacman | [Dependencies and setup](docs/GettingStarted.md#arch-linux) |
| Debian 13 | APT | [Installer and manual setup](docs/GettingStarted.md#debian-13-trixie) |
| Ubuntu 26.04 | APT | [Packages and setup](docs/GettingStarted.md#ubuntu-2604-resolute) |
| Fedora 44 | DNF | [Packages and setup](docs/GettingStarted.md#fedora-44-community-contributed) |
| Fedora 45 | DNF | [Quickshell COPR, packages and setup](docs/GettingStarted.md#fedora-45-community-contributed) |
| openSUSE Tumbleweed | Zypper | [Packages and setup](docs/GettingStarted.md#opensuse-tumbleweed-community-contributed) |
| NixOS | Nix / Flake | [Flake quick start](docs/nixos-quickstart.md) |
| Other Linux distributions | Manual dependency resolution | [Check dependencies and installer behavior](docs/GettingStarted.md#other-linux-distributions) |

### 2. Select a release and install

On NixOS, follow the flake guide above. On other systems, install the dependencies first,
then use the sequence below. **We recommend a shallow clone** because the repository has
a large history. `--depth 1` fetches the latest commit on the default branch and its
full source tree, saving bandwidth and disk space. You can still select the stable release
with `kosctl update`. To supply all dependencies yourself, select
[manual mode](docs/GettingStarted.md#dependency-installation-modes).

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

`update` selects source, `doctor` checks dependencies, `install` deploys the
desktop, and `start` starts or restarts its services. Selecting source alone
does not install or restart the desktop.

### Version selection

By default, `update` selects the [latest official release](https://github.com/NextKde/NextKde/releases/latest)
and stops if none is available. Only the latest official release is maintained;
see the [release policy](docs/Releasing.md).

To try the development branch, use `./tools/kosctl update main`
(or `--version main` for the Debian installer). `./tools/kosctl version` reports
installed files and source separately.

Read the [installation guide](docs/GettingStarted.md) for desktop takeover,
optional lock screen setup, first-login notes, updating, and uninstalling.

### Optional apps

Open **Settings → Applications and services → Apps**, choose an
[optional app](apps/README.md) and click **Install**. Review the download plan,
then click **Download and install**. Settings installs Flatpaks for your user
account and can notify you about updates.

The [signed catalog](docs/app-store/SignedCatalog.md) lists approved versions.
Settings checks each package’s SHA-256 checksum and verifies developer signatures
for entries with a `publisher`. Installation requires a compatible client and a
published app release.

<details>
<summary><strong>Everyday commands</strong></summary>

Update and apply:

```sh
./tools/kosctl update &&
./tools/kosctl install &&
./tools/kosctl start
```

Check services:

```sh
systemctl --user status kos-platform.service kos-data.service kos-shell.service
```

Uninstall:

```sh
./tools/kosctl uninstall
```

Updated KWin effect binaries load after your next logout/login or reboot.
See the [daily-use guide](docs/GettingStarted.md#daily-use) for details.

</details>

Read the [documentation index](docs/README.md) for canonical guides and AI contributor references.

## Under the surface

```text
Quickshell Shell ──► kos-platform ──────► KWin / network / audio / Bluetooth
                 └─► kos-data-service ─► metrics / desktop data / weather
```

| Explore the project | Guide |
| :--- | :--- |
| How the pieces fit together | [Project architecture](docs/ProjectArchitecture.md) |
| Glass, color, and appearance | [Appearance architecture](docs/AppearanceArchitecture.md) |
| Dock behavior and configuration | [Dock architecture](docs/DockArchitecture.md) |
| Desktop icon layout | [Desktop icons](docs/DesktopIcons.md) |
| Spatial wallpapers | [Depth engine](docs/DepthEngine.md) |
| Source sessions, builds, and debugging | [Development guide](docs/Development.md) |
| Build third-party desktop & Dock widgets | [Widget SDK (zh-CN)](docs/plugins/WidgetSDK.zh-CN.md) · [Dock Widget SDK (zh-CN)](docs/plugins/DockWidgetSDK.zh-CN.md) |
| Changes and pull requests | [Contributing](CONTRIBUTING.md) |

Next steps include per-screen layouts, consistent widgets across displays,
expanded settings and applications, and better keyboard navigation and accessibility.

### Share your plugins and apps

We welcome third-party **desktop and Dock plugins** and **Flatpak apps**.

- **QML widgets** — [Build your first widget](docs/plugins/GettingStarted.md). Publish the archive and manifest on GitHub, then [submit a pull request](https://github.com/NextKde/appCatalog) with `widgets/<appId>.json` and the original manifest in `releases/`.
- **Flatpak apps** — Publish the bundle and [release manifest](https://github.com/NextKde/appCatalog/blob/main/RELEASE-CONTRACT.md) in your own GitHub Release. Follow the [submission guide](https://github.com/NextKde/appCatalog#submit-an-application) to open a pull request in **NextKde/appCatalog** for each version. For Qt apps, see the [runtime and packaging guide](https://github.com/NextKde/appCatalog/blob/main/docs/QtRuntime.md).

---

## Screenshots

<p align="center"><a href="docs/images/material-design.webp"><img src="docs/images/material-design.webp" alt="Material Design" width="100%"></a><br><sub>Material Design</sub></p>

<p align="center"><a href="docs/images/spatial-wallpaper.webp"><img src="docs/images/spatial-wallpaper.webp" alt="3D spatial wallpaper · Desktop widgets behind the foreground subject" width="100%"></a><br><sub>3D spatial wallpaper · Desktop widgets behind the foreground subject</sub></p>

<p align="center"><a href="docs/images/stage-manager.webp"><img src="docs/images/stage-manager.webp" alt="Stage Manager" width="49%"></a> <a href="docs/images/control-center.webp"><img src="docs/images/control-center.webp" alt="Control Center" width="49%"></a><br><sub>Stage Manager　 / 　Control Center</sub></p>

<p align="center"><a href="docs/images/launcher-fullscreen.webp"><img src="docs/images/launcher-fullscreen.webp" alt="Full-screen launcher" width="49%"></a> <a href="docs/images/launcher-windowed.webp"><img src="docs/images/launcher-windowed.webp" alt="Side launcher" width="49%"></a><br><sub>Full-screen launcher　 / 　Side launcher</sub></p>

## License

See [LICENSE](LICENSE) for the project license.
