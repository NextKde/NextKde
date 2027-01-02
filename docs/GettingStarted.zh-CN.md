# 安装与日常使用

[English](GettingStarted.md)

先核对下方依赖。实测范围见[发行版兼容性政策](DistributionCompatibilityPolicy.zh-CN.md)。
没有专用指南时，请看[其他 Linux 发行版](#其他-linux-发行版)。NixOS 请用[声明式安装指南](nixos-quickstart.zh-CN.md)。
贡献者只在 VM 或托管 CI 中验证。以已登录桌面用户身份在仓库根目录操作，切勿运行 `sudo ./tools/kosctl`。

## 1. 安装依赖

以下清单适用于默认源码构建。各仓库的包名和开发文件拆分方式不同，请按所选源码版本核对。

| 阶段 | 需要核对的组件 |
| --- | --- |
| 源码与工具 | Git、Python 3.9+、CMake 3.21+、Ninja、C 和 C++20 编译器、满足 [go.mod](../services/data-service/go.mod) 的 Go、ECM、`pkg-config`、`wayland-scanner` |
| 核心构建 | Qt 6.6+ 开发文件，包括 QML、Quick、Quick Controls、Wayland 及匹配的 GUI 私有头文件。KF6 的 Config、CoreAddons、IconThemes、GlobalAccel、KIO、KCMUtils 和 Service 等模块。Wayland、GTK 3/4、Fontconfig 和 libarchive 开发文件 |
| 原生插件 | 与本机匹配的 KWin 和 KDecoration3 开发文件、Wayland 服务端头文件、OpenGL、libepoxy。CMake 同时检查 KWin SDK 导出的目标和依赖。有限开发构建可用 `KOS_BUILD_KWIN_PLUGINS=OFF` 跳过特效与装饰器 |
| 桌面运行 | Plasma 6 **Wayland**、KWin 6.6+、Qt 6.6+ 及其 QML 模块（含 Qt5Compat.GraphicalEffects）、与 Qt 匹配的 [Quickshell 0.3.x](https://quickshell.org/docs/)、会话 D-Bus 和可用的 `systemd --user` 服务 |
| 部署 | 默认系统插件部署需要 `sudo` 和 `kwriteconfig6` |
| 可选构建功能 | Fcitx5Core 5.0.24+ 与 ModuleDBus 启用 Fcitx5 面板。Flatpak 1.12+ 和 OSTree 2021.4+ 开发文件启用默认构建中的可选 Flatpak 后端。另见[可选集成](#可选集成与空间壁纸) |

`./tools/kosctl doctor` 检查工具，并在临时目录运行与 `kosctl build` 相同的 CMake 配置。
它检查核心项目，启用 KWin 插件时也检查独立的 Glass 项目。探测遵循环境中的查找路径，例如
`CMAKE_PREFIX_PATH` 和 `PKG_CONFIG_PATH`。按首条 CMake 错误修复缺失或不兼容的接口后重试。
配置通过代表 CMake 依赖检查通过。完整编译和 Go 工具链解析用 `kosctl build` 验证，KWin 插件加载在登录后确认。

桌面运行检查会报告 Plasma、Quickshell、Qt、下次登录要用的 KWin、会话 D-Bus 和 systemd 用户管理器。
当前 Wayland 会话无法检查时会标为未检查。源码核心安装和 `start` 需要能连接用户管理器和会话总线。
连接失败时，请从已登录的桌面用户会话重试。独立运行 `build` 无需图形会话或用户管理器。

Fcitx5 开发包选择、后装 Fcitx5 后启用面板及保留已安装扩展，见[输入法集成](InputMethodIntegration.zh-CN.md#扩展安装)。

下面的完整构建示例包含可选的 Fcitx5 面板依赖。不使用 Fcitx5 时可省略 `fcitx5`、`fcitx5-devel`、`libfcitx5core-dev` 和 `fcitx5-modules-dev`。`kosctl install` 会根据系统是否已有 `fcitx5` 命令自动选择。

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

### Debian 13（trixie）

包装脚本可检查并选 stable/精确版本：

```sh
bash tools/install-debian13.sh --check
bash tools/install-debian13.sh --version v0.1.0 --start
```

示例为已存在历史 Tag，实际选最新正式版。省略 `--version` 为 Latest，开发才用 `--version main`。
Ubuntu 跑通包装脚本不代表 Debian 原生验收，发行版 SDK 不足仍可能构建失败。包装脚本以桌面用户运行，前缀位于 HOME。

安装脚本先准备 Git 和 Python 3，选择源码版本后处理 Quickshell 和 backports。新版脚本通过
`kosctl install --deps=auto` 使用[共享 APT 适配器](../tools/lib/dependencies/debian.sh)，并额外准备蓝牙、剪贴板等桌面集成。
直接运行 `kosctl install` 保留原有按需装包行为。旧版优先复用安装脚本随附的适配器，缺少时使用旧版自己的安装流程。

如果已备齐依赖，使用 `--no-deps` 跳过 APT 和 backports 配置。需要已有 Git、Python 3、Quickshell 及支持
`--deps=manual` 的目标版本。旧版不支持手动模式时脚本会停止。系统插件写入仍需授权。

Debian 系手工依赖参考：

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

### Ubuntu 26.04（resolute）

参考上方 Debian 系依赖清单。先确认 Quickshell 0.3.x 的软件源可用，再用 `kosctl doctor` 检查 SDK 和运行库是否匹配。

### Fedora 44（社区提供）

`kosctl doctor` 检查开发接口，`install` 通过 DNF 安装缺失的软件包。以下社区清单供手动准备核心及 KWin 依赖，实测范围见上方兼容性政策。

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

Qt base/QPA 私有头在 `qt6-qtbase-private-devel` 中，QuickPrivate 在 `qt6-qtdeclarative-devel` 中；`qt6-qttools` 提供 `qdbus-qt6`，`kosctl` 与台前调度在无 `qdbus6` 的 Fedora 上会自动回退解析。Fedora 的 `libxcb-devel` 不同于 Debian 拆分包。剪贴板历史另需 `wl-clipboard` 与 `cliphist`（`sudo dnf install wl-clipboard cliphist`），缺失时 `doctor` 会警告。

Fedora 包可用不代表 Quickshell 已达到 0.3.x。请检查 `kosctl doctor` 报告的版本；仓库版本较旧时，按上文从合适来源安装兼容的 0.3.x。此依赖助手不会升级源码安装的 Quickshell，也不代表桌面运行兼容性验收。

### Fedora 45（社区提供）

Fedora 45 官方仓库的 Quickshell 为 0.2.1，低于要求的 0.3.x。Shell 会因
`StatusTooltip.qml` 中的 `Non-existent attached object` 无法加载配置，`kos-shell.service`
不断重启，屏幕在加载画面与桌面之间反复切换。安装 KOS 前先从
[`errornointernet/quickshell`](https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/)
COPR 安装 0.3.x：

```sh
sudo dnf copr enable -y errornointernet/quickshell
sudo dnf upgrade -y quickshell        # 0.2.1 -> 0.3.2
qs --version                          # 应显示 0.3.x
```

`dnf install quickshell` 只会提示“已安装”并保留 0.2.1，需用 `dnf upgrade` 选择 COPR 版本；
需要开发版时可改装 `quickshell-git`（`sudo dnf install -y --allowerasing quickshell-git`）。

按上方 Fedora 44 清单安装其余依赖，再用 `kosctl doctor` 检查缺项。

随后安装桌面：

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update
./tools/kosctl doctor
./tools/kosctl install
./tools/kosctl start
```

安装后注销并重新登录，使 KWin 加载新的特效和窗口装饰。源码/原生安装下，系统升级 KWin 后同样需要重跑
`./tools/kosctl kwin-rebuild`（见下文“系统升级 KWin 后重建插件”）。若此前 Shell 一直在崩溃重启，先执行
`systemctl --user reset-failed kos-shell` 清除失败状态再 `start`。

以上安装与首次启动已在 Fedora 45（KDE Plasma Desktop）、Plasma 6.8.3、KWin 6.8.3、Qt 6.11.2
与 COPR 的 Quickshell 0.3.2 上实际执行。此社区配方仍不代表官方 Fedora 运行验收。

### openSUSE Tumbleweed（社区提供）

Tumbleweed 默认软件源目前不提供
Quickshell 0.3.x；先添加带签名的 DankLinux OBS 仓库，再将 Quickshell 与构建依赖一起安装：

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

当前 Tumbleweed 将 libxkbcommon 头文件安装在 `/usr/include/libxkbcommon`，构建前导出该路径。
Tumbleweed 升级 Qt 后，还需确保 Quickshell 与当前 Qt 匹配。

```sh
export CPATH="/usr/include/libxkbcommon${CPATH:+:$CPATH}"
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update main
./tools/kosctl doctor
./tools/kosctl install
./tools/kosctl start
```

安装后注销并重新登录，使 KWin 加载新的特效和窗口装饰。

### 其他 Linux 发行版

NextKDE 仅为 Arch Linux、Debian、Ubuntu、Fedora、openSUSE Tumbleweed 和 NixOS 维护专用安装路径。其余发行版及衍生版统一归入“其他 Linux 发行版”，使用通用手动依赖流程。

1. 阅读[构建与运行依赖清单](#1-安装依赖)，准备接管桌面前先确认会话和用户服务可用。
2. 用自己的包管理器或其他合适方式安装等价依赖。除运行库外，还要查找头文件、CMake 模块和 `pkg-config` 文件。
3. 按[第 2 节](#2-选择版本并安装)克隆仓库，单独执行 `./tools/kosctl update`，暂不执行后面的连串命令。
   运行 `./tools/kosctl doctor --deps=manual`，核对组件版本，确认 KWin SDK 与本机合成器匹配。
   运行 `./tools/kosctl build` 验证构建，此步骤不会装包或部署桌面。
   若缺少依赖，先解决首个缺项再重试。
4. 在同一修订上执行 `./tools/kosctl install --deps=manual`，再运行 `./tools/kosctl start`。
   注销重登或重启后验证插件。使用帮助中已列出此选项的源码版本。如果最新正式版尚无此选项，可选 `main` 体验开发版。

### 依赖安装模式

- **自动模式**是新安装的默认选项。安装器识别 Arch Linux、Debian 13、Ubuntu 26.04 和 26.10、
  Fedora 44 和 45、openSUSE Tumbleweed，并检查对应的装包工具。安装前先用已有开发文件运行 CMake 配置。
  配置失败时可按匹配的清单安装缺失的软件包，再用更新后的依赖构建。Quickshell 缺失时也可按清单安装。
- **手动模式**使用自行准备的依赖。诊断、核心安装和重建 KWin 插件均可加 `--deps=manual`。
  系统或版本未匹配、对应包管理工具不可用时会自动进入手动模式。共用包管理器的衍生版可以走通用构建流程。
  写入系统 KWin 插件时仍需要原有授权。

`doctor` 显示选用的模式与原因，检查实际依赖，跳过装包适配器和包数据库查询。核心安装成功后保存所选模式，后续命令和
Settings 更新会沿用它。自动回退只对当次调用生效。要在后续升级中保持手动模式，请显式运行 `install --deps=manual`。
要切回自动模式，可运行 `install --deps=auto`。Settings 更新会向目标版本传递手动选项，
因此切换到不识别该选项的旧版时会停在安装阶段。NixOS 继续使用 [flake](nixos-quickstart.zh-CN.md)。

### 可选集成与空间壁纸

NetworkManager、WirePlumber/PipeWire、BlueZ、brightnessctl、wl-clipboard/cliphist、xdg-utils、Spectacle 提供各功能接入，包名依系统而异。
`KOS_BUILD_KWIN_PLUGINS=OFF` 供有限开发构建跳过特效/装饰器。

空间壁纸等端侧 AI 服务由**设置 → 应用与服务 → 服务**单独安装与管理；若本机缺少 OpenCV 或 Qt Quick 3D 等依赖，设置界面会提示缺失项，由用户按当前发行版自行安装。

## 2. 选择版本并安装

**首次安装推荐浅克隆（`--depth 1`）。** 仓库的历史版本较大，浅克隆只取默认分支的最新提交和完整源码，减少下载量和磁盘占用。已有源码目录的用户可直接进入该目录，从 `./tools/kosctl update` 开始，无需重新克隆。

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

默认 update 选择 GitHub Latest 正式版，开发需显式 `update main`。脏源码、获取/API 错误即停止。
选源码、install 部署、start 启动分开；`version` 区分 Installed/Source。
KWin 插件及桌面接管需注销登录或重启。`kosctl update` 在浅克隆中只获取指定版本所需的浅历史，已有完整克隆仍保留历史。

用 `kosctl install` 安装的源码 checkout 也可以在 Settings → 关于 中检查更新，并提供两个通道：
**Stable** 跟随 GitHub 最新正式 Release tag，**Dev**（开发版）跟随 `origin/main`。选择按安装保存
（`~/.config/kos/update-channel`）。正式 Release 安装默认 Stable，开发分支安装默认 Dev。
它会先检查网络连通性，再拒绝脏工作区或未完成的 Git 操作，并执行增量编译。
自动装包和写入系统 KWin 插件需要管理员授权。构建和用户文件始终属于当前用户。
升级到带此功能的版本后，需要先在 checkout 里运行一次 `./tools/kosctl install`，让版本记录写入
源码路径。切换通道会 checkout 对应版本（detached），本地提交仍保留在原分支。Stable 需要
GitHub `origin` 上存在正式 Release。KWin 插件更新仍需注销登录或重启合成器。

## 可选独立应用

日历、计算器、天气合用独立 `NextKde/kos-apps` 仓库／版本／Release，各自仍是
`org.nextks.<app>` 独立包，目录为 `apps/org.nextks.<app>`；ListenFree 保持独立。
请在签名目录查看获批的兼容版本。旧 Flatpak ID 独立保留，不自动改名、卸载或迁移数据。

```sh
./tools/kosctl install apps
./tools/kosctl install apps --app calendar
./tools/kosctl install apps --with-listenfree
./tools/kosctl install apps check-update --app weather
```

分发入口默认经 `kos-apps` 使用与 Settings 相同的用户级 Flatpak 后端。
默认选择日历（含待办）、计算器和天气；ListenFree 必须显式选择。修改操作要求终端确认或 `--yes`。
应用包通过 GitHub Releases 发布，由签名目录提供列表。SHA-256 必须校验；目录配置 publisher 时才要求开发者签名。
明确安装／更新时可为缺失依赖准备已批准的 Flathub runtime 源，应用本身仍来自 GitHub，不必上架 Flathub。
安装需要真实兼容的正式 Release，不会静默回退源码构建。普通卸载保留数据。libflatpak 可能建立无在线 URL
的本地 bundle origin，取消安装后已准备的运行库源也可能保留。

Settings → 应用与服务提供手动检查、自动检查与更新提示。后台只检查元数据，不自动安装。
不承诺 Discover 发现这些 GitHub 包更新。详见[目录与更新机制](app-store/SignedCatalog.zh-CN.md)及
[上架、Qt runtime 打包指南](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md)。

显式 `--backend=source` 保留历史兼容／开发用源码 Release 本地构建；这些不是 Discover 管理的软件包。
开发依赖及自定义 SDK/视频构建见各独立仓库，包含 [ListenFree](https://github.com/NextKde/ListenFree)。
根应用 preset 和 ON 构建开关不再支持；两种后端均不自动迁移旧播放器或个人数据。
`update`、`status`、`check-update`、`uninstall` 使用同一应用分发入口。
计算器汇率为注明日期的离线参考，不是实时。详见[应用指南](../apps/README.zh-CN.md)。


## 桌面接管与可选锁屏

核心安装 `org.kos.desktop`，保存旧 ShellPackage，再选只绘壁纸的 Plasma 桌面；DeskCenter 负责文件，避免面板/文件视图重复。
下次登录生效，卸载恢复旧 Shell。其他通知守护可能抢占 D-Bus 名称，通知为空检查所报告的持有者。

```sh
./tools/kosctl install lockscreen
./tools/kosctl uninstall lockscreen
```

锁屏可选。已安装核心时，`uninstall lockscreen` 只移除锁屏皮肤，保留当前桌面包。
如果只安装了锁屏，卸载会恢复原先选择的 Plasma 桌面。卸载核心也会移除 KOS 锁屏皮肤。
SDDM 主题暂无支持的安装入口；旧系统主题残留按打印恢复说明手工处理。
重启显示管理器会终止会话，操作前考虑当前会话。

## 日常使用

```sh
./tools/kosctl update &&
./tools/kosctl install &&
./tools/kosctl start
./tools/kosctl version
systemctl --user status kos-platform.service kos-data.service kos-shell.service
journalctl --user -u kos-platform.service -u kos-data.service -u kos-shell.service -f
```

升级前备份个人数据。管理的运行树/配置备份在 `${XDG_STATE_HOME:-$HOME/.local/state}/kos/install-backups/`，
不含所有插件、依赖、应用数据，部署不是事务。[回退限制](Releasing.zh-CN.md#备份与回退)说明兼容旧 Tag 重装及停服务恢复配置。

Settings → 关于 会原地更新源码 checkout：进度和完整日志写在
`${XDG_STATE_HOME:-$HOME/.local/state}/kos/update/`，关闭设置窗口后仍会继续；在点“重启 KOS”
之前不会动正在运行的 Shell。如果授权或构建失败，源码可能已经更新；请查看日志并重试，确认前不要注销。

如果拒绝安装 KWin 插件的授权，用户文件和服务定义可能已经更新。安装会在接管桌面和写入成功记录之前停止。
原有的 `release.json` 会留在安装备份中。解决报错后，请在注销前回到同一源码目录执行提示中的重试命令。
该命令会带上原先选择的依赖模式。

```sh
./tools/kosctl uninstall
```

卸载核心时会先停止服务。若当前仍选用 KOS，则恢复原先的 Plasma 桌面。
无法确认恢复成功时，会保留桌面包和原选择。请检查 `plasmashellrc` 的写入权限后重试。
如果移除系统插件时授权失败，插件清单和保存的 KWin 设置仍会保留。重新执行 `./tools/kosctl uninstall` 即可继续清理。

个人状态和独立应用会保留。卸载成功后注销并重新登录或重启。NixOS 请参阅[声明式 flake 指南](nixos-quickstart.zh-CN.md)。

### 系统升级 KWin 后重建插件

KWin 特效插件会绑定精确的 KWin ABI 版本（`EffectPluginFactory<version>`）。系统升级更换 KWin 版本后（例如 `6.7.5` → `6.8.3`），KWin 会拒绝加载旧版本编译的 `glass`、`kos_bridge`、`kos_context_menu_input`、`kos_dock_window_animation` 与 `stageanim13`，导致液态玻璃与窗口圆角失效。插件未安装或当前环境不支持时，玻璃特效也可能不可用。
连续两次确认特效未加载且不受支持后，Shell 才绘制可读 QML 底板，并发出一条警告和一条提示，引导用户查看 **设置 → 集成状态**。
特效受支持但未启用时不会触发回退。探测会重试无效答复，并在降级期间每 30 秒检查是否恢复。

`./tools/kosctl doctor` 会显示 CMake 选中的 SDK 头文件和下次登录要运行的 `kwin_wayland` 版本。
它分别检查磁盘上的特效 ABI，并通过 KWin D-Bus 查询正在运行的合成器版本和特效加载状态。
读不到 ABI 或无法连接合成器时会标为未检查。注销重登或重启之前，正在运行的特效可能仍是上次安装的版本。

SDK 或待部署的特效 ABI 与目标 KWin 冲突时，核心安装和 `kwin-rebuild` 会在写入系统插件前停止。
旧特效需要重建时，先安装与目标 KWin 匹配的开发包，再执行以下命令。

```sh
./tools/kosctl kwin-rebuild
```

`kwin-rebuild` 为已安装的 KWin ABI 构建特效、装饰器及配套插件文件，授权后写入 `/usr`。
它保留窗口偏好、用户服务和 Plasma 桌面选择。在开发会话中，**设置 → 集成状态 → 立即重建** 会执行同一命令。
需要重新部署整个桌面时，请执行 `./tools/kosctl install`。

编译期间点击取消或退出设置会向重建进程组发送终止信号。插件开始复制后会继续安装，页面按实际结果显示成功或失败。
退出设置时会等待正在运行的重建进程最多 10 秒。

NixOS 的 KWin 插件由系统 profile 声明式管理。在此环境中，`kosctl kwin-rebuild` 只会提示查阅声明式安装指南。
请更新 flake 输入并重建系统。

```sh
sudo nixos-rebuild switch --flake .#your-host
```

安装或重建后请注销并重新登录，或重启系统。`kosctl start` 会重启用户服务，KWin 在下次会话中加载新插件。
届时可用 `./tools/kosctl doctor` 核对加载状态。

上述 QML 回退仅适用于 Shell 界面。SDDM 登录界面先于 Shell 运行，重建插件并重新开始会话后才能恢复玻璃效果。
