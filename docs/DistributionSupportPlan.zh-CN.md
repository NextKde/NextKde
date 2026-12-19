# 基于依赖的跨发行版安装开发计划

[English](DistributionSupportPlan.md) · [兼容性政策](DistributionCompatibilityPolicy.zh-CN.md) · [需求与验收标准](DistributionSupportRequirements.zh-CN.md)

本计划把通用兼容性检查与可选的依赖安装分开。第一阶段提供通用清单和 CMake 诊断。
后续阶段处理装包、部署检查和目标系统验收。安装请求 [#483](https://github.com/NextKde/NextKde/issues/483) 和 [#484](https://github.com/NextKde/NextKde/issues/484) 统一由手动安装流程覆盖。

## 当前差距

以 `61914e40` 的 [kosctl](../tools/kosctl) 为基线。

- `doctor` 和 `ensure_build_dependencies` 各自按命令选择软件包清单。只找到 `eopkg` 时跳过包检查，
  命中 `dnf` 时查 Fedora 包名。核心安装和 `kwin-rebuild` 都可能据此请求装包。
- `build` 不自动装包，但 `refresh_opensuse_cmake_configuration` 仅凭 `zypper` 是否存在决定要不要查询 openSUSE 依赖。
- `doctor` 能报告部分版本和 ABI 问题。它也可能把包名差异报为缺包，且查不到合成器版本时会回退到头文件版本。
  仅凭这种回退无法证明运行中的合成器和插件匹配。

## 第一阶段　先验证构建依赖（R1、R2）

`doctor` 已复用 `build` 的配置函数，在临时目录配置核心项目和 Glass。出错时保留 CMake 和
`pkg-config` 报告的错误，正常构建缓存留给 `build` 使用。

1. 对照[安装清单](GettingStarted.zh-CN.md#1-安装依赖)、[顶层构建](../CMakeLists.txt)、
   [Settings](../apps/settings/CMakeLists.txt)、[平台](../platform/CMakeLists.txt)、
   [数据服务](../services/data-service/go.mod)和 [Glass](../kwin/glass/CMakeLists.txt)。
   按构建选项列出必需目标、最低版本、可选能力及运行条件，避免将某个发行版的整张包表当作最低要求。
2. 复用 CMake 的 `find_package`、导入目标及 `pkg-config` 检查。诊断与构建读取同一套要求，
   遵循用户的查找路径。用独立临时目录做配置探测，不覆盖正常构建缓存。检查失败时保留首个原始错误。
3. 用两组对照测试验收。保持依赖不变，只替换系统标识、命令和包名，构建结论应相同。
   保持系统标识不变，隐藏必需开发接口（例如 GTK 3 的 `pkg-config` 元数据）或换成不兼容版本，
   诊断应精确指出该组件。

## 第二阶段　隔离可选的自动装包（R2、R3、R6）

源码安装采用 `--deps=manual` 和 `--deps=auto`。核心安装会记录选择，供后续命令和 Settings 更新使用。
独立构建直接调用 CMake，部署时按本次构建的目标选择 Flatpak 和 Fcitx5 可选组件。

1. 在 `tools/kosctl` 内统一选择装包方式。保留 NixOS 声明式路径。其他系统先尊重用户显式选择的手动模式，
   再考虑自动适配。`doctor`、核心 `install`、`kwin-rebuild` 使用一致的手动选项。
   同步更新帮助、[Settings 更新代理](../tools/update/kos-update-agent.py)的非交互调用和升级说明。
2. 自动适配读取 `/etc/os-release`，文件缺失时读 `/usr/lib/os-release`。按 `ID`、适用版本和工具确认包名表。
   `ID_LIKE` 只供提示。无法匹配时自动转入手动模式。构建条件始终按实际依赖判断。
3. `doctor` 只读。核心安装和插件重建先用现有开发文件尝试 CMake 配置。失败时查询匹配清单中的缺失包，
   补装后重新配置。核心安装也会在找不到 Quickshell 时尝试补装。手动模式跳过系统包查询。
   仅在选用 openSUSE 适配时按包版本刷新 CMake 缓存，手动补齐开发文件后也要让 CMake 重新探测。
4. 验收时用模拟命令记录查询参数、提权和退出码。真实系统插件安装继续遵守[权限边界](../PROJECT_CONTEXT.zh-CN.md)。
   某份包表失效时可单独停用该适配，保留手动路径。

## 第三阶段　单独验证桌面和插件（R4、R6、R7）

`doctor` 已区分桌面运行条件、下次登录的 KWin、当前会话的 KWin 及特效加载状态。
源码部署先检查用户服务和会话总线，再根据实际 SDK 和暂存的特效验证 ABI。

按操作区分诊断。独立构建不要求图形会话。默认部署前检查 Plasma Wayland、Qt、Quickshell、
会话 D-Bus 和 `systemd --user`。把尚未启动的用户会话与缺少服务管理能力分开报告。
分别记录 SDK 声明、目标 KWin 版本、现有插件 ABI 和登录后实际加载情况，标明版本信息来源。
已确认的 SDK 冲突应阻止插件部署，旧插件失配应提示修复步骤并允许重建。

### 自动化验收矩阵

| 条件 | 必须观察到的结果 |
| --- | --- |
| 未知系统无包管理器，或仅有 `eopkg` | 实际依赖齐全时能够构建，缺少 Quickshell 时指出运行依赖 |
| 其他发行版带 `dnf`，或仅有 `ID_LIKE` | 无 Fedora 包查询和装包提权 |
| 多个包管理器并存，或缺少匹配的工具 | 选择与探测顺序无关，无匹配时走手动路径 |
| 已适配系统显式手动安装，依赖在自定义前缀 | 仍可发现依赖，全程没有包管理器调用，插件写入权限检查保留 |
| Arch、Debian、Ubuntu、Fedora、openSUSE Tumbleweed 和 NixOS | 保留原有安装路径、候选包、虚拟包和适用的缓存刷新 |
| 缺少必需项、仅缺可选项、没有活动会话、缺少用户服务 | 分组输出和退出码符合 R4，构建与部署分别判断 |
| SDK 与 KWin 冲突、旧插件过期、ABI 未知、关闭插件 | 分别阻止插件部署、允许重建、标明未验证、跳过插件专属检查 |
| 装包或构建失败，补齐依赖重试 | 失败时不部署、不接管桌面，重试时重新检查并正常继续 |

扩展 [Fedora](../tools/tests/test_kosctl_fedora.py)、[openSUSE](../tools/tests/test_kosctl_opensuse.py)
和 [KWin ABI](../tools/tests/test_kosctl_kwin_abi.py) 测试。通用回归放在 `tools/tests/`，
注册到 CTest 的 `logic` 层及 [CI 清单](../.github/ci-tests.json)。在 VM 或托管 CI
运行[基础检查与 logic 层](Development.zh-CN.md)，核对[依赖和 SDK 任务](../.github/workflows/tests.yml)。
手动模式通过验证后，再替换安装指南中对当前限制的说明。

## 第四阶段　按环境交付证据（R1、R5、R7）

NextKDE 仅为 Arch Linux、Debian、Ubuntu、Fedora、openSUSE Tumbleweed 和 NixOS 维护专用安装路径。其余发行版及衍生版统一归入“其他 Linux 发行版”，使用通用手动依赖流程。

[Arch 报告](DistributionCompatibilityReport.zh-CN.md)记录了手动安装、重启后服务和桌面画面、
GTK 3 Unicode 候选、隔离用户卸载，以及通过的 platform、logic 和 data 测试。
`kos_dock_window_animation` 和 `stageanim13` 的 ABI 匹配，但 KWin 报告当前会话不支持两者。
仍需在支持这两个特效的环境验证动画。

以下实测步骤适用于维护专用安装路径的发行版。其他发行版只验证自动化矩阵中的手动回退行为，无需逐个部署。

1. 在对应系统的干净虚拟机中固定候选修订。用 `kosctl version` 确认源码版本，按指引准备依赖，
   执行诊断、构建和核心安装。核对包查询和授权请求。
2. 注销重登或重启后检查三个用户服务、`Configuration Loaded`、顶栏、Dock、Settings 和插件加载，
   验证卸载或回退。禁止热替换 KWin 插件。
3. 按[兼容性记录格式](DistributionCompatibilityPolicy.zh-CN.md#兼容性记录与社区贡献)向对应 issue 或 PR 提交证据，
   同步更新中英文指引。仅检查仓库时明确标出未测的步骤。
