# Arch Linux Plasma Wayland 兼容性报告

[English](DistributionCompatibilityReport.md) · [兼容性政策](DistributionCompatibilityPolicy.zh-CN.md) · [安装指南](GettingStarted.zh-CN.md)

本报告记录 2026-12-12 在 Arch Linux 虚拟机中进行的第四阶段验证，并限定每项结论实际覆盖的范围。
成功构建或服务启动不能单独扩展为无条件的桌面兼容性声明。

## 范围和证据边界

目标是运行 Plasma Wayland 的 Arch Linux rolling x86_64 虚拟机。使用的源码修订为
`261a9f9e7227aac7fdabebcba5d60fe1c9da6bd8`。安装记录将源码树标记为 dirty，因为其中包含正在验证的工作区修改。

报告把以下结果分开记录。

| 范围 | 结果 | 证据边界 |
| --- | --- | --- |
| 依赖配置 | `Passed` | CMake 为核心和 KWin 相关项目找到了所需接口 |
| 源码安装 | `Passed` | `kosctl install --deps=manual` 在记录的源码上完成 |
| 用户服务和 Shell 初始化 | `Passed` | 三个服务处于 active，日志包含预期初始化消息 |
| KWin SDK 与已安装插件 ABI | 对已检查插件为 `Passed` | ABI 匹配、插件已安装、已加载和当前 active 分开检查 |
| 桌面和 Settings | 通过 | 唤醒并解锁会话后可见 |
| Fcitx5 | 通过 | GTK 3 经 XWayland/XIM 选择 Unicode 候选 |
| 自动化测试 | 通过 | platform 27/27、logic 87/87、data 7/7 |
| 隔离卸载 | 通过 | 仅覆盖用户文件和 Plasma 桌面选择 |

按照政策，这些证据不足以把整个 Arch 组合标记为 `Officially Tested`。已验证结论仅限于上表范围。

## Arch 环境和源码修订

| 项目 | 记录值 |
| --- | --- |
| 发行版 | Arch Linux rolling |
| 架构 | x86_64 |
| Plasma | 6.8.2 |
| KWin | 6.8.2 |
| Qt | 6.12.0 |
| Quickshell | 0.3.2 |
| 会话 | Plasma Wayland |
| Wayland 显示 | `wayland-1` |
| 会话 D-Bus | `/run/user/1000/bus` |
| OpenGL 渲染器 | llvmpipe，LLVM 23.1.4，256 bits |
| 虚拟显示 | SPICE 和 virtio-vga 2D 显示 |
| 已安装源码目录 | `/home/nextkde/verify/firefish-distribution-support` |
| 已安装修订 | `261a9f9e7227aac7fdabebcba5d60fe1c9da6bd8` |
| 记录的依赖模式 | `manual` |

安装记录位于 `/home/nextkde/.local/share/kos/release.json`。其中记录版本为 `0.1.0-dev`、上述修订、
`dirty: true` 和 `dependencyMode: manual`。

## 依赖诊断和安装

以下命令在虚拟机源码目录中运行。

```sh
./tools/kosctl doctor --deps=manual
./tools/kosctl install --deps=manual
```

手动模式完成时没有进行发行版专属的软件包查询或自动装包。CMake 找到了 Qt 6、KF6、KWin、KDecoration3、
Wayland、Vulkan、OpenGL、GTK 3、GTK 4、Fontconfig、LibArchive、ECM、`pkg-config`、Wayland scanner、
Fcitx5Core 和 Fcitx5ModuleDBus 所需接口。

诊断报告了三个不可用的可选运行集成。

- `bluetoothctl`
- `brightnessctl`
- `cliphist` 剪贴板历史

这些警告只影响对应集成，没有构成核心构建或桌面整体不兼容的证据。

## 构建和部署结果

显式手动依赖模式下的源码安装路径完成。安装记录保存了该模式，供后续操作使用。部署继续保留系统 KWin 插件写入的既有提权边界，
手动模式跳过了软件包管理器的依赖配置。

这证明了记录的 Arch 虚拟机上的基于依赖安装路径。它没有证明每个可选集成或当前会话中的每个 KWin 特效都已验证。

## 用户服务和 Plasma Wayland 会话

安装后三个 KOS 用户服务均处于 active。

| 服务 | 结果 |
| --- | --- |
| `kos-platform.service` | `Passed`，active |
| `kos-data.service` | `Passed`，active |
| `kos-shell.service` | `Passed`，active |

会话提供了 Plasma Wayland、位于 `/run/user/1000/bus` 的会话 D-Bus，以及 `wayland-1` Wayland 显示。
这些检查证明默认启动路径所需的服务和会话前提条件存在。

## Settings 进程

Settings 进程以 `kos-settings` 运行，QML 入口来自已安装路径 `/home/nextkde/.local/share/kos/settings/main.qml`。

## 重启后的桌面

22:19 安装完成，22:23 虚拟机启动，22:23:43 Shell 记录了 `Configuration Loaded`。
首次全黑截图无法判断渲染结果。唤醒 Virtual-1 并解锁 Plasma 会话后，Spectacle 截图显示了顶栏、
Dock、壁纸和 Settings 主题页。桌面上出现了临时文本文件的图标，检查后已移除该文件。

## Fcitx5 状态

Fcitx5 进程 `/usr/bin/fcitx5` 存在。已检查的安装包含 Fcitx5 库、KDE Input Method Panel 小程序、面板辅助程序，
以及 Wayland 和 Wayland 输入法前端的 addon 元数据。

`fcitx5-diagnose` 报告 20 个启用的 addon，其中包括 KDE Input Method Panel、Wayland 和 Wayland Input Method Frontend。
它找到了 addon 库，也没有发现 `~/.config/fcitx5/crash.log`。当前输入法配置包含 `keyboard-us`。

| 检查项 | 状态 | 边界 |
| --- | --- | --- |
| Fcitx5 进程 | `Passed` | `/usr/bin/fcitx5` 正在运行 |
| Fcitx5 addon 库和元数据 | `Passed` | 检查的必要文件已安装并启用 |
| KDE Input Method Panel 安装 | `Passed` | Plasma 小程序和面板辅助程序存在 |
| 候选面板交互 | 通过 | GTK 3 输入框经 XWayland/XIM 连接 |

临时开启 NextKDE 候选面板，按 Ctrl+Alt+Shift+U 并输入 `smile` 打开 Unicode 搜索。
Shell 报告面板可见且有 5 个候选。回车后选中字符上屏，候选数归零，面板隐藏。
随后将开关恢复为关闭。原生 Wayland 输入和拼音仍未测。

诊断从 SSH shell 启动。它的空 `DISPLAY`、空 `WAYLAND_DISPLAY`、未设置输入法环境变量和无法识别桌面环境，
反映的是诊断环境。日志中的 `Input method is trying to show itself but without a context. Aborting.` 发生在没有输入上下文时。
这里将其作为日志观察记录，不能单独据此判定 #518 的 Fcitx 修复失败。

## KWin ABI 和插件兼容性

运行中的合成器报告 KWin 6.8.2、Qt 6.12.0、Wayland 模式、`kos_decoration` 装饰器插件、OpenGL ES 合成和 llvmpipe 渲染器。
SDK 与已安装插件检查对已检查插件报告 ABI `6.8.2`。

下表分别记录 ABI 兼容、已安装、当前会话已加载和当前 active 状态。

| 插件 | ABI 关系 | 已安装 | 当前会话已加载 | 当前 active |
| --- | --- | --- | --- | --- |
| `kos_bridge` | 匹配 | 是 | 是 | 是 |
| `kos_context_menu_input` | 匹配 | 是 | 是 | 是 |
| `glass` | 匹配 | 是 | 是 | 否，当前 active 列表未列出 |
| `kos_dock_window_animation` | 匹配 | 是 | 否 | 未确认 |
| `stageanim13` | 匹配 | 是 | 否 | 未确认 |
| `kos_decoration` | 与运行中的装饰器插件匹配 | 是 | 由当前 KWin 装饰路径使用 | 装饰器角色 active |

当前 active 列表包括 `kos_context_menu_input`、`kscreen` 和 `kos_bridge`。会话检查还报告加载了
`shakecursor`、`outputlocator`、`colorpicker`、`zoom`、`screenedge`、`glass`、`windowview`、`tileseditor`、
`overview`、`highlightwindow`、`systembell`、`kscreen` 和 `kos_bridge`。

`kosctl doctor` 单独报告 `kos_dock_window_animation` 和 `stageanim13` 与目标 KWin ABI 匹配，但没有在当前会话加载。
KWin 另有一条元数据警告，指出 `stageanim13` 插件在嵌入元数据中显式声明了 `Id`。这条警告与 ABI 兼容性分开记录，
不能作为 ABI 不匹配的证据。

KWin 列出了这两个未加载的特效，但对两者执行
`qdbus6 org.kde.KWin /Effects isEffectSupported EFFECT_ID` 均返回 `false`。
本次 llvmpipe 会话只能确认能发现这两个特效，未强制加载或验证动画。

## Coredump 记录

即使当前 KOS 用户服务处于 active，也查询并保留了 coredump 记录。以下按命令和 Boot ID 分类。

| PID | 命令 | 时间或 Boot ID | 分类 |
| --- | --- | --- | --- |
| 14273 | `quickshell --path /tmp/kos-status-panels-eechk3nl --no-color` | 2026-12-12 00:25:58，Boot `32fe27e...` | `Historical record`，临时状态面板会话，不属于当前 KOS 服务 |
| 35552 | `quickshell --path /tmp/kos-status-panels-5odhw9k_ --no-color` | 2026-12-12 21:34:44，Boot `44b7787...` | `Historical record`，临时状态面板会话，不属于当前 KOS 服务 |
| 2349 | `plasmashell --version` | 2026-12-12 22:30:03，当前 Boot | `Historical record`，独立版本命令，signal 6 |
| 4889 | `plasmashell --version` | 2026-12-12 22:41:03，当前 Boot | `Historical record`，独立版本命令，signal 6 |

当前 Boot ID 为 `efd30183-d2bc-4457-95c8-7fcf242d3966`。此前发现的 PID 35826、35828、36090、36092 和 4768，
因本次调查未能确认归属，保留为 `Historical or unclassified record`。现有证据不能把它们归因于 `kos-shell.service`，
服务 active 也不能用来隐藏这些记录。

## 测试环境修复与卸载

platform 的两项失败和 logic 的 63 项失败均发生在 Node.js 26.13.1-2 启动前。
系统保留 OpenSSL 3.6.5-1。从 pacman 校验过的 OpenSSL 4.1.1-1 包中仅提取
`libcrypto.so.4` 和 `libssl.so.4` 到 `~/.local/opt/nk-node/lib`。
专用启动脚本 `bin/node` 将该目录加入进程的 `LD_LIBRARY_PATH` 后执行
`/usr/bin/node`，确保子测试能取得正确的可执行路径。直接调用系统 Node 仍会缺库。
在该虚拟机中使用以下命令复测已通过的三个测试层。

```sh
export PATH="$HOME/.local/opt/nk-node/bin:$PATH"
cmake -S . -B .build/tests -DKOS_NODE_EXECUTABLE="$(command -v node)"
./tools/run-tests.sh --layer platform
./tools/run-tests.sh --layer logic
./tools/run-tests.sh --layer data
```

在 Bubblewrap 中隔离会话总线并复制部分用户文件后，`kosctl uninstall` 清除了
Plasma ShellPackage 覆盖项，移除了复制的桌面包、服务单元和安装记录，保留了状态标记文件。
未执行真实会话服务卸载或系统插件提权卸载。

## 其他 Linux 发行版

本次实测仅覆盖 Arch。专用适配范围以外的发行版统一使用[手动流程](GettingStarted.zh-CN.md#其他-linux-发行版)。

## 复现命令和证据位置

在对应源码目录和已登录桌面用户会话中运行以下命令。

```sh
./tools/kosctl doctor --deps=manual
./tools/kosctl install --deps=manual
systemctl --user is-active kos-platform.service kos-data.service kos-shell.service
fcitx5-diagnose
fcitx5-remote -n
```

新建 KWin 插件前，先检查 SDK 与已安装插件 ABI，再通过正常提权路径安装，随后注销重登或重启。不要在运行中的合成器中热替换 KWin 插件。

临时截图、日志和会话探针位于 `tmp/distribution-phase4/`，不属于长期文档目录。
