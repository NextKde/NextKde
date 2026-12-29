# 文档索引

[English](README.md)

英文为默认；双语指南顶部提供中文对照。项目介绍提供 [English](../README.md)、[简体中文](../README.zh-CN.md)、[日本語](../README.ja.md)、 [Español](../README.es.md)、[العربية](../README.ar.md)版本；详细操作由以下指南负责。

## 用户与发布

| 主题 | 权威入口 |
| --- | --- |
| 签名目录、第三方应用、更新提示与应用上架 | [应用与服务](app-store/SignedCatalog.zh-CN.md)、[appCatalog / Qt runtime](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md) |
| 依赖、安装、更新、卸载 | [开始使用](GettingStarted.zh-CN.md) |
| 发行版兼容性和实测范围 | [兼容性政策](DistributionCompatibilityPolicy.zh-CN.md)、[兼容性报告](DistributionCompatibilityReport.zh-CN.md)、[其他 Linux 发行版](GettingStarted.zh-CN.md#其他-linux-发行版) |
| NixOS 声明式安装 | [NixOS](nixos-quickstart.zh-CN.md) |
| 窗口动画选择、原生神灯及回退 | [窗口动画](WindowAnimations.zh-CN.md) |
| 维护、验收、发布 | [发布流程](Releasing.zh-CN.md) |
| 正式版本 | [v0.2.0](https://github.com/NextKde/NextKde/releases/tag/v0.2.0) |
| 各版改动与实际证据 | [v0.1.1](releases/v0.1.1.zh-CN.md)、[v0.1.0](releases/v0.1.0.zh-CN.md) |
| 发布说明格式 | [模板](releases/TEMPLATE.zh-CN.md) |

## 第三方开发者

[开发第一个桌面或 Dock 组件](plugins/GettingStarted.zh-CN.md) · [示例源码](../examples/widgets/) · [提交 Flatpak 应用](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md#开发者如何上架)

## AI 贡献者参考

先读[项目上下文](../PROJECT_CONTEXT.zh-CN.md)、[贡献规范](../CONTRIBUTING.zh-CN.md)和
[开发指南](Development.zh-CN.md)。架构文档说明当前契约及源码所有权，不是工作流水账，也不是运行验收证明。

| 模块/主题 | 参考 |
| --- | --- |
| 运行产品、服务边界 | [项目架构](ProjectArchitecture.md) |
| 跨发行版依赖检查、安装与兼容性证据 | [需求文档](DistributionSupportRequirements.zh-CN.md)、[开发计划](DistributionSupportPlan.zh-CN.md)、[兼容性政策](DistributionCompatibilityPolicy.zh-CN.md)、[兼容性报告](DistributionCompatibilityReport.zh-CN.md) |
| kosctl 模块化重构 | [需求文档](KosctlModularizationRequirements.zh-CN.md)、[开发计划](KosctlModularizationPlan.zh-CN.md) |
| 平台接入与 IPC | [平台架构](PlatformArchitecture.md)、[通信契约](../shared/contracts/platform.v1.md) |
| 持久数据、socket 与并发 | [数据服务](DataServiceArchitecture.md) |
| 外观、Token、图标 | [外观](AppearanceArchitecture.zh-CN.md)、[桌面图标](DesktopIcons.zh-CN.md) |
| 窗口裁剪、阴影、资源限制及 VM 审阅 | [窗口外观](WindowAppearance.zh-CN.md) |
| GPU 占用、重绘排查与 QML/KWin 性能注意事项 | [GPU 与重绘排查手册](PerformanceTroubleshooting.zh-CN.md) |
| GTK 原生三色按钮与浮层回退 | [GTK 窗口按钮](GtkWindowButtons.zh-CN.md)；GTK 4 归属细节见[实现契约](Gtk4NativeControlsPlan.zh-CN.md) |
| Firefox 原生按钮与主题兼容 | [Firefox 窗口按钮](FirefoxWindowButtons.zh-CN.md) |
| 自有应用预留位置、透明按钮与自动回退 | [协作式窗口按钮](CooperativeWindowControls.zh-CN.md) |
| KDE 应用的原生装饰器按钮 | [原生窗口装饰](NativeWindowDecoration.zh-CN.md) |
| Dock 输入、生命周期、动画与内容几何 | [Dock](DockArchitecture.md)、[内容边距](DockContentInsets.md)、[macOS 图标几何](MacDockIconGeometry.zh-CN.md) |
| 壁纸所有权及主题格式 | [壁纸](WallpaperArchitecture.zh-CN.md)、[主题包](ThemePackFormat.zh-CN.md)、[深度引擎](DepthEngine.md) |
| 网络、PIM、天气 | [网络](NetworkArchitecture.md)、[PIM](PimArchitecture.md)、[天气](WeatherArchitecture.md) |
| 独立应用与生命周期 | [应用](../apps/README.zh-CN.md)、[安装与数据归属](app-store/IndependentApps.zh-CN.md)、[ListenFree](https://github.com/NextKde/ListenFree) |
| 第三方桌面与 Dock 组件开发 SDK | [桌面组件开发指南](plugins/WidgetSDK.zh-CN.md)、[Dock 组件开发指南](plugins/DockWidgetSDK.zh-CN.md) |
| 输入法集成与应用兼容性 | [输入法集成](InputMethodIntegration.zh-CN.md) |
| 可复用 QML 组件、Gallery 与侧栏 Demo | [nextkdeAppDemo](https://github.com/NextKde/nextkdeAppDemo) |

组件 Gallery 与侧栏 Demo 由 `nextkdeAppDemo` 独立维护，NextKde 不再附带它们的预览入口。
主仓库保留运行时使用的共享 QML 组件和 Shell 玻璃实现；Demo 仓库的改动不会自动同步到这里。

## 持续维护

代码改动同步更新权威页面及维护中的译文，用链接代替重复实现细节。
文档与契约/源码冲突时以契约/源码为准，并在同一 PR 修正文档。已知限制、未来计划、实测结果分别说明。

跨发行版支持文档各自承担不同职责。需求文档定义所需行为和验收标准，开发计划记录实施阶段和未完成工作，
兼容性政策定义状态含义和证据格式，兼容性报告保存特定验证环境中的环境信息、命令、结果及限制。

`docs/` 不提交会话日记、过程截图、抓取日志及临时 review 报告。临时资料放忽略的 `tmp/`；
长期发布证据放 CI/Release 制品。保留项目插图、必要资源及第三方来源。
当前树删除文件不等于清除历史 Git 对象；浅克隆可避免下载旧历史。常规文档清理不改写已发布历史。

[开发者测试模式](app-store/DeveloperTesting.zh-CN.md)：测试源、Release 选择与手动恢复。
