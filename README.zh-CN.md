# NextKDE

[English](README.md) · **简体中文** · [日本語](README.ja.md) · [Español](README.es.md) · [العربية](README.ar.md)

[文档索引](docs/README.zh-CN.md)

基于 Quickshell 的 KDE Plasma 桌面，包含顶栏、浮动 Dock、启动器、搜索、通知、设置、桌面文件及组件。
支持液态玻璃、柔光/磨砂、Material 外观，接入 KWin、NetworkManager、PipeWire、BlueZ、systemd。

![NextKDE 桌面上的顶栏、浮动 Dock 以及应用使用情况、提醒事项、天气和日历组件](docs/images/desktop.webp)

NextKDE 的桌面体验也延伸到一套持续完善的配套应用：日历（含待办功能）、天气和计算器可按需安装，
[KMusic](https://github.com/NextKde/NkMusic) 则带来音乐体验。

![NextKDE 的全家桶：细边框展示的日历、KMusic 与天气](docs/images/apps-showcase.zh-CN.webp)

## 开始使用

使用 Plasma 6 Wayland、KWin 6.6+、Quickshell 0.3.x、Qt 6.6+ 和匹配开发依赖。

内置字体设置支持 Plasma **6.6–6.8**。具体版本覆盖、跨版本检查和验证边界见
[字体兼容性说明](docs/AppearanceArchitecture.md#font-backend-compatibility)。

### 1. 准备依赖

选择源码还需要 **Git** 和 **Python 3.9+**。任何能提供[所需依赖](docs/GettingStarted.zh-CN.md#1-安装依赖)的发行版
都可以尝试构建 NextKDE。下表提供依赖安装方法，运行条件和实测范围见[发行版兼容性政策](docs/DistributionCompatibilityPolicy.zh-CN.md)。

| 发行版 | 方式 | 安装指南 |
| --- | --- | --- |
| Arch Linux | Pacman | [依赖与配置](docs/GettingStarted.zh-CN.md#arch-linux) |
| Debian 13 | APT | [安装器与手动安装](docs/GettingStarted.zh-CN.md#debian-13trixie) |
| Ubuntu 26.04 | APT | [依赖与配置](docs/GettingStarted.zh-CN.md#ubuntu-2604resolute) |
| Fedora 44 | DNF | [依赖与配置](docs/GettingStarted.zh-CN.md#fedora-44社区提供) |
| Fedora 45 | DNF | [Quickshell COPR、依赖与配置](docs/GettingStarted.zh-CN.md#fedora-45社区提供) |
| openSUSE Tumbleweed | Zypper | [依赖与配置](docs/GettingStarted.zh-CN.md#opensuse-tumbleweed社区提供) |
| NixOS | Nix / Flake | [声明式安装](docs/nixos-quickstart.zh-CN.md) |
| 其他 Linux 发行版 | 手动准备依赖 | [核对依赖与安装器行为](docs/GettingStarted.zh-CN.md#其他-linux-发行版) |

### 2. 选择正式版并安装

NixOS 请按上方声明式指南操作。其他系统请先准备好依赖，再使用下方命令。仓库历史较大，**推荐使用浅克隆**：
`--depth 1` 只下载默认分支最新一次提交及其完整源码，节省下载流量和磁盘空间。后续仍可用 `kosctl update`
选择正式版。自行准备依赖时，可选择[手动模式](docs/GettingStarted.zh-CN.md#依赖安装模式)。

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

`update` 选择源码，`doctor` 检查依赖，`install` 部署桌面，`start` 启动或重启服务。
仅选择源码不会安装或重启桌面。

### 版本选择

`update` 默认选择[最新正式版](https://github.com/NextKde/NextKde/releases/latest)，没有正式版时会停止。
项目只维护最新正式版，详见[发布策略](docs/Releasing.zh-CN.md)。

如需体验开发分支，使用 `./tools/kosctl update main`（Debian 安装器使用 `--version main`）。
`./tools/kosctl version` 分别显示已安装文件和源码的版本。KWin 更新后需注销登录或重启。

### 可选应用与后续设置

独立应用另装：`./tools/kosctl install apps` 默认使用用户级 Flatpak 后端，选择日历（含待办）、计算器、天气。
应用包来自 GitHub Releases；官方签名目录可收录第三方应用，支持自动更新提示。客户端必须校验包的 SHA-256，条目指定 `publisher` 时还必须验证开发者签名。实际可用性取决于兼容客户端和应用正式 Release。见[应用目录架构](docs/app-store/SignedCatalog.zh-CN.md)与[上架、Qt runtime 打包指南](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md)。历史源码构建需显式 `--backend=source`。
ListenFree 需显式 `./tools/kosctl install apps --with-listenfree`。
核心 Settings 属于核心安装。锁屏可选；安装、桌面接管、更新、备份/回退、卸载及各发行版依赖统一见安装指南。

## 项目与开发

Shell 负责呈现，C++ `kos-platform` 负责桌面接入，Go `kos-data-service` 负责指标/历史/共享天气。
日历与内置待办使用按需 PIM，独立应用不导入 Shell 模块。
[项目架构](docs/ProjectArchitecture.md)、[外观](docs/AppearanceArchitecture.zh-CN.md)、
[Dock](docs/DockArchitecture.md)、[桌面图标](docs/DesktopIcons.zh-CN.md)、[深度引擎](docs/DepthEngine.md)、
[桌面组件开发指南](docs/plugins/WidgetSDK.zh-CN.md)、[Dock 组件开发指南](docs/plugins/DockWidgetSDK.zh-CN.md)。

开发和架构文档面向 AI 贡献者，见[项目上下文](PROJECT_CONTEXT.zh-CN.md)、
[开发指南](docs/Development.zh-CN.md)、[贡献规范](CONTRIBUTING.zh-CN.md)、[发布流程](docs/Releasing.zh-CN.md)。
所有项目构建/测试/图形验证只在 VM/托管 CI 执行，不在维护者本机。

后续方向包括分屏布局、多屏组件、设置和应用扩展、键盘导航及无障碍改进；不代表当前已实现。

## 贡献者

感谢每一位为 NextKDE 作出贡献的朋友！

<a href="https://github.com/NextKde/NextKde/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=NextKde/NextKde&amp;max=1000" alt="NextKDE 贡献者头像墙" />
</a>

由 [contrib.rocks](https://contrib.rocks) 根据 GitHub 提交贡献记录自动生成。

## 许可

见 [LICENSE](LICENSE)。
