# NextKDE

<p align="center">
  <a href="https://nextkde.github.io/.github/"><img src="docs/images/website-zh-CN.svg" width="232" height="46" alt="访问 NextKDE 官网"></a>
</p>

[English](README.md) · **简体中文** · [日本語](README.ja.md) · [Español](README.es.md) · [العربية](README.ar.md)

[文档索引](docs/README.zh-CN.md)

基于 Quickshell 的 KDE Plasma 桌面，包含顶栏、浮动 Dock、启动器、搜索、通知、设置、桌面文件及组件。
支持液态玻璃、柔光/磨砂、Material 外观，接入 KWin、NetworkManager、PipeWire、BlueZ、systemd。

![NextKDE 桌面外观对比，左侧为液态玻璃组件和浮动 Dock，右侧为 Material Design 组件和通栏 Dock](docs/images/desktop.webp)

NextKDE 的桌面体验也延伸到一套持续完善的配套应用：日历（含待办功能）、天气和计算器可按需安装，
[KMusic](https://github.com/NextKde/NkMusic) 则带来音乐体验。

![NextKDE 的全家桶：细边框展示的日历、KMusic 与天气](docs/images/apps-showcase.zh-CN.webp)

## 特色功能

### 空间与动态壁纸

- **3D 空间壁纸**　选装本地 AI 给照片加上景深，移动指针，近处的树梢会掠过桌面时钟。
- **动态壁纸**　在萤火森林、水下光影、黑洞、星空和天气五套场景间切换。
- **照片轮播与壁纸预览**　导入相册，全屏预览，再挑选轮播间隔和过渡效果。
- **渐变与取色**　从屏幕吸取喜欢的颜色，生成自己的渐变背景。

### 外观与个性化

- **液态玻璃**　让壁纸的光色在 Dock 边缘折射，或切换到柔光、磨砂材质。
- **Material Design**　让 Monet 随壁纸配色，也可以选用中国传统色或日本传统色。
- **主题与图标**　导入 KDE 主题，自选指针，给应用图标统一染色或切换黑白。
- **字体与无障碍**　分别放大桌面和设置的文字，按需减少动画。
- **启动画面与锁屏**　自选启动背景，选装锁屏主题后可在解锁前查看月历、天气和歌词。

### 台前调度与窗口管理

- **台前调度**　把编辑器和浏览器编成一组，点一下侧栏卡片，两个窗口一起回来。
- **工作区总览**　按 Meta+Tab 浏览虚拟桌面，直接切换或关闭窗口。
- **窗口动画**　让窗口像神灯一样收进 Dock，也可选择缩放或淡出效果。
- **窗口装饰**　调整圆角、阴影与按钮样式，按应用保存窗口按钮规则。

### 应用与更新

- **NextKDE 应用全家桶**　按需安装日历（含待办）、笔记、NkMail、天气、计算器、KMusic 和 ListenFree。
- **应用更新与桌面维护**　在设置里确认下载计划，接收应用更新提醒，桌面可选 Stable 或 Canary 渠道。

### Dock 与顶栏

- **浮动 Dock**　停靠在底部或两侧，支持悬停放大、智能隐藏和按应用隐藏。
- **窗口预览与固定应用**　悬停挑选窗口，中键打开新窗口，用分隔符整理常用应用。
- **Dock 信息卡片**　滚轮切换时钟、天气、音乐和系统卡片，悬停展开详情。
- **顶栏与全局菜单**　收纳托盘图标，使用兼容应用的全局菜单，也能把顶栏并入底部 Dock。

### 组件与扩展

- **组件图库**　12 个随附组件包共 44 种样式，添加前可以按尺寸预览。
- **桌面组件布局**　拖动、缩放卡片，为同一组件的多个实例分别设置外观与内容。
- **插件与开发工具**　用 QML 制作桌面和 Dock 组件，或把自己的动态壁纸打包分享。

### 桌面陪伴与使用习惯

- **灵动小伴**　让小黑猫、机器人、眼镜仔或小幽灵从 Dock 探头，还可以自己写气泡台词。
- **护眼与休息提醒**　自定义专注和休息时间，让小伴用气泡提醒你起身或远眺。
- **活动时长**　查看今天最常用的应用，回顾过去 60 天的使用热力图。

### 音乐与日常信息

- **音乐与歌词**　让桌面唱片跟随专辑封面配色，从 Dock 切歌，歌词可用时同步查看。
- **天气与多日预报**　小卡片看当前天气，展开宽卡查看未来几天的预报。
- **时钟与日程**　在数字或指针表盘上开启倒计时，把月历、日程和待办放在旁边。

### 启动与输入

- **应用启动器**　在四种布局中任选一种，用文件夹整理应用，改名称或粘贴新图标。
- **快速搜索与快捷键**　用 Tab 切换窗口、应用和剪贴板搜索，还可自定义七组全局快捷键。
- **剪贴板历史**　按 Meta+V 找回文字与图片，置顶的内容在清空历史后仍然保留。
- **Fcitx5 输入法**　自选玻璃候选框、横竖布局和高对比模式，右键查看引擎提供的操作。

### 桌面文件与多屏

- **桌面文件管理**　用颜色和表情标记文件夹，复制截图后在桌面按 Ctrl+V 直接保存成 PNG。
- **桌面聚合与多屏布局**　把图标收成四类，在分类里按名称搜索，按显示器保留组件位置。

### 控制中心与通知

- **控制中心**　按 Meta+B 截图、保持唤醒，或切换夜灯、深浅色和勿扰模式。
- **网络与蓝牙**　连接 Wi-Fi、查看实时网速，或切换已配对的蓝牙设备。
- **应用混音与屏幕亮度**　单独调低浏览器音量，保持通话音量不变，分别调节支持的显示器亮度。
- **通知中心**　按应用分组回看消息，管理通知权限、预览、横幅、声音和角标。

### 系统与维护

- **系统监控与电源**　查看 CPU 温度、内存趋势与电池健康度，按需切换电源模式。
- **后台资源调度**　搭配 fg-schedd 压缩后台内存，给下载工具等常驻应用保留完整资源。
- **组件兼容与恢复**　在图库查看不兼容的组件，单独重新启用上次崩溃后暂停的组件。
- **安装与恢复 Plasma**　安装前检查依赖，KWin 升级后可重建插件，卸载核心后可恢复 Plasma。

<small>部分功能依赖硬件或系统服务。剪贴板历史需 wl-clipboard 和 cliphist，独立应用以本机可用的安装包为准。</small>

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

打开**设置 → 应用与服务 → 应用**，找到需要的应用，点击“安装”。核对下载计划后点击“下载并安装”。日历（含待办）、计算器、天气和 ListenFree 均按需独立安装为用户级 Flatpak。

应用包来自 GitHub Releases；官方签名目录可收录第三方应用，支持自动更新提示。客户端必须校验包的 SHA-256，条目指定 `publisher` 时还必须验证开发者签名。实际可用性取决于兼容客户端和应用正式 Release。见[应用目录架构](docs/app-store/SignedCatalog.zh-CN.md)与[上架、Qt runtime 打包指南](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md)。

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

### 分享插件和应用

欢迎开发者提交第三方**桌面和 Dock 插件**以及 **Flatpak 应用**。

- **QML 组件插件**　从[时钟示例](docs/plugins/GettingStarted.zh-CN.md)开始。在 GitHub Release 发布插件包和清单，再向 [appCatalog](https://github.com/NextKde/appCatalog) 提交 PR，包含 `widgets/<appId>.json` 和 `releases/` 下的原始发行清单。
- **Flatpak 应用**　把安装包和[发行清单](https://github.com/NextKde/appCatalog/blob/main/RELEASE-CONTRACT.zh-CN.md)上传到自己的 GitHub Release，按[应用投稿指南](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md#开发者如何上架)向 **NextKde/appCatalog** 提交 PR。每个新版本都需要单独提交。Qt 应用可参考[运行库与打包指南](https://github.com/NextKde/appCatalog/blob/main/docs/QtRuntime.zh-CN.md)。

## 桌面截图

<p align="center"><a href="docs/images/material-design.webp"><img src="docs/images/material-design.webp" alt="Material Design" width="100%"></a><br><sub>Material Design</sub></p>

<p align="center"><a href="docs/images/spatial-wallpaper.webp"><img src="docs/images/spatial-wallpaper.webp" alt="3D 空间壁纸 · 桌面组件与照片前景分层显示" width="100%"></a><br><sub>3D 空间壁纸 · 桌面组件与照片前景分层显示</sub></p>

<p align="center"><a href="docs/images/stage-manager.webp"><img src="docs/images/stage-manager.webp" alt="台前调度" width="49%"></a> <a href="docs/images/control-center.webp"><img src="docs/images/control-center.webp" alt="控制中心" width="49%"></a><br><sub>台前调度　 / 　控制中心</sub></p>

<p align="center"><a href="docs/images/launcher-fullscreen.webp"><img src="docs/images/launcher-fullscreen.webp" alt="全屏启动器" width="49%"></a> <a href="docs/images/launcher-windowed.webp"><img src="docs/images/launcher-windowed.webp" alt="侧边启动器" width="49%"></a><br><sub>全屏启动器　 / 　侧边启动器</sub></p>

## 许可

见 [LICENSE](LICENSE)。
