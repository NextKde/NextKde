# 开发第一个 NextKDE 组件插件

[English](GettingStarted.md) · [桌面组件 SDK](WidgetSDK.zh-CN.md) · [Dock 组件 SDK](DockWidgetSDK.zh-CN.md)

从[时钟示例](../../examples/widgets/org.nextkde.example.clock/)开始。一个 QML 包提供指针、数字两种时钟，都可以放在桌面或 Dock 上。修改组件无需重新编译 Shell。

> **只导入可信的代码。** 即使在图库预览中，组件的 QML 也会在 Shell 进程中执行，可以访问用户文件和网络。

## 改出自己的时钟

1. 将整个时钟目录复制到自己的工作区，用自己控制的反向域名 ID 命名，例如 `org.example.myclock`。
2. 在 [metadata.json](../../examples/widgets/org.nextkde.example.clock/metadata.json) 中替换所有 `org.nextkde.example.clock` 前缀，包括 `.analog` 子项。修改 `widgets` 和 `i18n` 中的名称，方便在图库中找到自己的版本。保留 `sdkVersion` 为 `1`。
3. 示例使用 `macos`（液态玻璃）风格，桌面尺寸为 `1×1`，Dock 占三个图标单位。使用 Material 桌面时，把 `style` 改为 `material`。要同时支持两种风格，可参考 [Dock 时钟](../../widgets/org.nextkde.dock.clock/metadata.json)，为每种风格声明独立的子项 ID。
4. 修改 [Snapshot.qml](../../examples/widgets/org.nextkde.example.clock/Snapshot.qml) 中的 `time24h` 和 `time12h`，改变图库中数字时钟的示例时间。桌面上的 [Widget.qml](../../examples/widgets/org.nextkde.example.clock/Widget.qml) 从 `host.clock` 读取实时时间。[Settings.qml](../../examples/widgets/org.nextkde.example.clock/Settings.qml) 负责数字时钟的 24 小时制开关。

## 打包与导入

在组件目录的上一级执行下方命令，把示例 ID 换成自己的包名。

```bash
tar -czf org.example.myclock.tgz org.example.myclock/
```

打开**设置 → 应用与服务 → 插件 → 导入插件**，选择 `.tgz` 或 `.tar.gz`。`metadata.json` 放在压缩包根目录或唯一的一级子目录内。打包时包含相对引用的 QML 文件和素材，排除符号链接和包外的独立预览器。

打开组件图库，按新名称查找。图库应显示示例时间，放到桌面后应显示本地时间。如果找不到组件，先核对当前桌面风格，再根据导入提示检查 ID 前缀和入口路径。要增加 Dock 悬停面板，可参考 [Popup.qml](../../widgets/org.nextkde.dock.clock/Popup.qml)。要控制播放器，可参考[音乐组件](../../examples/widgets/org.nextkde.example.music/)。

## 分享插件

在自己的 GitHub Release 上传压缩包和[发行清单](WidgetSDK.zh-CN.md#81-作者仓库-release-附件格式)。每个版本向 [NextKde/appCatalog](https://github.com/NextKde/appCatalog) 提交一个 PR，包含 `widgets/<appId>.json`（`format` 为 `qml-widget`）及 `releases/` 下的原始清单。附上许可证、截图、支持的风格和发行链接。签名目录发布前，用户可以直接导入插件包。

独立 Flatpak 应用请走[应用投稿流程](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md#开发者如何上架)。修改 NextKDE 本身请参阅[开发指南](../Development.zh-CN.md)和[贡献规范](../../CONTRIBUTING.zh-CN.md)。
