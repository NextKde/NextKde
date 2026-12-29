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
  <a href="#get-started">Get started</a> ·
  <a href="#the-desktop">Explore</a> ·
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

![NextKDE desktop with a top bar, a floating dock, and widgets for app usage, reminders, weather, and the calendar](docs/images/desktop.webp)

<p align="center"><sub>The NextKDE desktop · Desktop widgets · Floating dock</sub></p>

NextKDE's desktop experience extends to a growing family of companion apps:
Calendar (including tasks), Weather and Calculator are available as optional apps, while
[KMusic](https://github.com/NextKde/NkMusic) brings music into the mix.

![The NextKDE App Suite: Calendar, KMusic, and Weather in slim tablet frames](docs/images/apps-showcase.webp)

---

## The desktop

NextKDE's **KOS Desktop Shell** brings the bar, dock, launcher, search,
notifications, and settings together on KDE Plasma 6 Wayland. It works with
KWin, NetworkManager, PipeWire, BlueZ, and systemd.

| A workspace at a glance | A desktop in motion | Your choice of appearance |
| :--- | :--- | :--- |
| Clock, weather, calendar, system metrics, app usage, and media widgets. | A floating dock, window previews, app search, and a fullscreen launcher. | Liquid glass, soft-light and frosted materials, or a tonal Material Design interface. |

- **Top bar & system menu** — app menus, system status, and the NextKDE logo menu for settings and session actions.
- **Control center** — Wi-Fi, Bluetooth, volume, brightness, screenshots, and Do Not Disturb.
- **Desktop files** — open, rename, copy, move, delete, and choose an application.
- **Settings & motion** — configure the bar, dock, launcher, shortcuts, window decoration, and animations.

Calendar (including tasks), Calculator and Weather are available as
[optional standalone applications](apps/README.md). `./tools/kosctl install apps`
uses GitHub Release Flatpak bundles. The official signed catalog lists approved
versions, including third-party apps. You can enable update notifications.
Package SHA-256 checks are mandatory. Entries with a `publisher` also require
developer signatures. Availability
requires a compatible client and an actual application Release. See the
[signed catalog guide](docs/app-store/SignedCatalog.md) and
[submit an application / Qt runtime guidance](https://github.com/NextKde/appCatalog).
Legacy source builds require explicit `--backend=source`; ListenFree requires
`./tools/kosctl install apps --with-listenfree`.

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

---

## Contributors

Thank you to everyone who contributes to NextKDE!

<a href="https://github.com/NextKde/NextKde/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=NextKde/NextKde&amp;max=1000" alt="NextKDE contributor avatars" />
</a>

Automatically generated from GitHub contributions with [contrib.rocks](https://contrib.rocks).

## License

See [LICENSE](LICENSE) for the project license.
