# 安装与日常使用

[English](GettingStarted.md)

使用 KDE Plasma 6 **Wayland**、KWin 6.6+、Quickshell 0.3.x、Qt 6.6+，开发包需匹配 KF6/KWin，原生插件匹配合成器 ABI。
[发布说明](releases/v0.1.1.zh-CN.md)列出该版本的实测环境；以下包配方不代表所有系统端到端通过。
贡献者验证只在 VM/CI。以已登录桌面用户操作，不 `sudo ./tools/kosctl`；命令位于仓库根目录。

## 1. 安装依赖

选源码需要 Git、Python 3.9+，核心构建需要 CMake、Ninja、C++20、Go、Qt/KF6、Wayland、KWin 开发依赖。
`doctor` 报告缺项，Arch/Debian 系与 Fedora 上 `install` 可装构建包。
Quickshell 0.3.x 从合适发行源或[上游说明](https://quickshell.org/docs/)安装，包可用性随发行版变化。

下面的完整构建示例包含可选的 Fcitx5 面板依赖。不使用 Fcitx5 时可省略 `fcitx5`、`fcitx5-devel`、`libfcitx5core-dev` 和 `fcitx5-modules-dev`。`kosctl install` 会根据系统是否已有 `fcitx5` 命令自动选择。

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

### Debian 13（trixie）

包装脚本可检查并选 stable/精确版本：

```sh
bash tools/install-debian13.sh --check
bash tools/install-debian13.sh --version v0.1.0 --start
```

示例为已存在历史 Tag，实际选最新正式版。省略 `--version` 为 Latest，开发才用 `--version main`。
Ubuntu 跑通包装脚本不代表 Debian 原生验收，发行版 SDK 不足仍可能构建失败。包装脚本以桌面用户运行，前缀位于 HOME。
Debian 系手工依赖参考：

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

### Ubuntu 26.04（resolute）

参考上方 Debian 系依赖清单。先确认 Quickshell 0.3.x 的软件源可用，再用 `kosctl doctor` 检查 SDK 和运行库是否匹配。

### Fedora 44（社区提供）

`kosctl doctor` 检查依赖，`install` 通过 dnf 安装缺失的构建包；下列清单适用于手工安装核心及 KWin 依赖。此社区配方不代表官方 Fedora 运行验收：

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

## 可选集成与空间壁纸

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
它会先检查网络连通性，再拒绝脏工作区或未完成的 Git 操作，增量编译，并在修改
KWin 插件前请求管理员授权。构建和用户文件始终属于当前用户，只有原有的系统插件拷贝使用 sudo。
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

锁屏可选且与核心分开，核心卸载也会清 KOS skin。SDDM 主题暂无支持的安装入口；旧系统主题残留按打印恢复说明手工处理。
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

Settings → 关于 会原地更新源码 checkout。默认点击“立即更新”会在终端中运行更新代理和 `kosctl`，
包括管理员密码提示；关闭该终端会停止更新。关闭“使用终端”后改为后台运行，并通过 KDialog 弹出管理员密码框；
后台更新可在关闭设置窗口后继续。进度同时写入 `status.json`，每次操作各写一份日志到
`${XDG_STATE_HOME:-$HOME/.local/state}/kos/logs/update/`；在终端手动运行
`./tools/kosctl install`（包括 `lockscreen` 和 `apps`）会在
`${XDG_STATE_HOME:-$HOME/.local/state}/kos/logs/install/` 写入 `install-*.log`；AI 操作日志在
`${XDG_STATE_HOME:-$HOME/.local/state}/kos/logs/ai/`。
在点“重启 KOS”之前不会动正在运行的 Shell。如果授权或构建失败，源码可能已经更新；请查看日志并重试，确认前不要注销。

```sh
./tools/kosctl uninstall
```

核心卸载停止/删除管理文件和 unit、恢复旧 ShellPackage，保留个人状态，注销登录或重启恢复会话。
独立应用另管。NixOS 用[声明式 flake](nixos-quickstart.zh-CN.md)，不在 store 切源码。

### 系统升级 KWin 后重建插件

KWin 特效插件会绑定精确的 KWin ABI 版本（`EffectPluginFactory<version>`）。系统升级更换 KWin 版本后（例如 `6.7.5` → `6.8.3`），KWin 会拒绝加载旧版本编译的 `glass`、`kos_bridge`、`kos_context_menu_input`、`kos_dock_window_animation` 与 `stageanim13`，导致液态玻璃与窗口圆角失效。插件未安装或当前环境不支持时，玻璃特效也可能不可用。
连续两次确认特效未加载且不受支持后，Shell 才绘制可读 QML 底板，并发出一条警告和一条提示，引导用户查看 **设置 → 集成状态**。
特效受支持但未启用时不会触发回退。探测会重试无效答复，并在降级期间每 30 秒检查是否恢复。

`./tools/kosctl doctor`、`./tools/kosctl start` 以及 **设置 → 集成状态** 会检测已安装插件与当前系统 KWin 版本的 ABI 差异。确保 KWin 开发包已同步升级后，重新编译并安装：

```sh
./tools/kosctl kwin-rebuild    # 只重建 KWin 特效，再安装到 /usr
```

`kwin-rebuild` 是针对性修复：只为当前 KWin ABI 编译特效插件与玻璃效果并安装（会提示管理员权限），不重建或重部署 KOS 的其他组件。在开发会话中，**设置 → 集成状态 → 立即重建** 会代为执行同一命令并流式显示进度；手动执行完整的 `./tools/kosctl install` 也可以，但会额外重建并重部署 KOS 其余部分。

编译期间点击取消或退出设置会向重建进程组发送终止信号。插件开始复制后会继续安装，页面按实际结果显示成功或失败。退出设置时会等待正在运行的重建进程最多 10 秒。

NixOS 的 KWin 插件由系统 profile 声明式管理，`kosctl kwin-rebuild` 在该环境只提示声明式路径。请更新 flake 输入并重建系统：

```sh
sudo nixos-rebuild switch --flake .#your-host
```

完成后注销并重新登录（或重启），使 KWin 加载新编译的插件。

SDDM 登录 greeter 先于 Shell 运行，没有上述 QML 兜底；在插件重建并重新开始会话前，它仍会缺少玻璃效果。本恢复路径只覆盖 Shell 表面。
