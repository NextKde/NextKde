# NextKDE 发行版兼容性政策

[English](DistributionCompatibilityPolicy.md) · [安装指南](GettingStarted.zh-CN.md) · [其他 Linux 发行版](GettingStarted.zh-CN.md#其他-linux-发行版)

**NextKDE 以依赖和运行环境判断兼容性（Dependency-based Compatibility）。**
任何 Linux 发行版都可以尝试构建。发行版名称、包管理器和下表中的状态都不能单独决定能否运行。
即使没有专用安装说明，只要能提供兼容的构建工具、开发库和桌面环境，就有尝试安装的基础。
未经实测的组合仍有兼容性风险。

NextKDE 仅为 Arch Linux、Debian、Ubuntu、Fedora、openSUSE Tumbleweed 和 NixOS 维护专用安装路径。其余发行版及衍生版统一归入“其他 Linux 发行版”，使用通用手动依赖流程。
社区报告仅更新对应环境的验证记录，不改变适配范围。

## 如何判断一台机器能否运行

分别回答以下三个问题。

| 判断维度 | 依据 | 对用户的影响 |
| --- | --- | --- |
| 技术兼容性 | 实际可用的工具、库、接口、版本和桌面会话 | 决定能否构建、部署、启动及使用具体功能 |
| 安装便利性 | [发行版安装说明](../README.zh-CN.md#1-准备依赖)、自动装包适配或手动准备依赖 | 决定如何获得依赖。不同仓库可以用不同包名提供同一接口 |
| 验证范围 | 对应版本的社区报告、CI 结果和[发布验收](Releasing.zh-CN.md) | 说明谁验证过哪些步骤、还存在哪些限制 |

构建时以所选组件实际需要的工具、头文件、库和接口为准，使用 CMake、`pkg-config` 等机制查找。
安装器可以根据发行版和包管理器推荐包名或协助安装。构建系统不得设置发行版白名单，也不得要求特定包管理器。
一种包名查不到时，仍需检查本机是否已有等价依赖。

运行时还要核对 [Plasma Wayland、Qt、Quickshell 和 KWin 的版本要求](GettingStarted.zh-CN.md#1-安装依赖)。
默认部署通过 `systemd --user` 管理 Shell、平台和数据服务。若环境没有可用的用户服务管理器，
即使编译成功，默认启动流程也无法工作。缺少可选集成时只记录对应的功能限制。

**KWin 特效有单独的 ABI 要求。** 开发文件、编出的插件和加载插件的合成器必须匹配。
系统升级后，即使依赖包全部在位，旧插件仍可能被拒载。按[插件重建说明](GettingStarted.zh-CN.md#系统升级-kwin-后重建插件)
处理，注销重登或重启后验证实际加载。SDK 编译结果只能证明该构建步骤通过。

## 兼容性状态

状态针对特定的 **NextKDE 修订、发行版版本或快照、架构、桌面组件版本和验证范围**。
同一系统的核心桌面、特效和可选功能可以有不同结论。

| 状态 | 适用条件 |
| --- | --- |
| **Officially Tested**（官方实测） | 开发团队在记录的环境中完成了所声明范围的验证。声称桌面可用需有部署、重新登录和真实会话检查记录 |
| **Community Supported**（社区支持） | 社区提供了可复现的适配步骤或测试报告。仅验证装包时，结论限于装包 |
| **Untested**（尚未验证） | 缺少该组合、该范围的可复核证据。没有专用条目或只有安装请求时默认使用此状态 |
| **Known Incompatible**（已知不兼容） | 存在可复现且尚未解决的冲突。须注明受影响的版本、功能、阻塞原因和跟踪链接 |

同一范围有已确认且未解决的阻塞时，优先展示 **Known Incompatible**，保留此前的成功记录。
修复后根据复测结果更新状态。新版本或其他分支需要各自的证据。单台机器缺包、包名变化或没有安装脚本，
都不足以判定整个发行版不兼容。只有发布流程规定的验收证据才能用于正式版声明。

## 兼容性记录与社区贡献

查阅[发布说明](README.zh-CN.md#用户与发布)和各安装条目所链接的证据。下表各项结论以指南记录的版本和范围为准。

| 环境 | 有据可查的范围 | 仍需验证 |
| --- | --- | --- |
| [Fedora 45 社区记录](GettingStarted.zh-CN.md#fedora-45社区提供) | Community Supported，记录了特定桌面组件版本下的安装和首次启动 | 其他 NextKDE 修订、升级、回退及官方发布验收 |
| [Arch Linux Plasma Wayland 兼容性报告](DistributionCompatibilityReport.zh-CN.md) | 手动安装、重启后桌面、GTK 3 Unicode 候选、隔离用户卸载和三个测试层通过 | 当前会话不支持两个 ABI 匹配的特效。原生 Wayland 输入和实际卸载未测 |
| [其他 Linux 发行版](GettingStarted.zh-CN.md#其他-linux-发行版) | 手动准备依赖，缺少对应环境证据时为 Untested | 在本机核对依赖、运行环境及 KWin ABI |

欢迎通过 [Issue](https://github.com/NextKde/NextKde/issues) 提交兼容性报告，或通过 PR 改进通用清单。
每个环境单独记录，未知项写明“未测”。

- **环境**　NextKDE 标签或提交、发行版及版本或快照、架构、Plasma、KWin、Qt、Quickshell 和会话类型。
- **安装方法**　软件源、包名或其他依赖来源、构建选项、可复现步骤。
- **验证结果**　分别注明依赖解析、构建、部署、重新登录、插件加载和相关功能的结果。
  失败时附首个错误、受影响范围、已尝试的解决方法和证据链接。提交前移除敏感信息。

具体操作以对应版本的安装指南为准。工具改进见[需求](DistributionSupportRequirements.zh-CN.md)和[开发计划](DistributionSupportPlan.zh-CN.md)。
