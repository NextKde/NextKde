# 外观架构

[English](AppearanceArchitecture.md)

面向 AI 贡献者。改动前读[项目边界](ProjectArchitecture.md)及[窗口渲染](WindowAppearance.zh-CN.md)。
本文说明当前设计，不是运行验收报告。

## 所有权和源码入口

| 所有者 | 契约 |
| --- | --- |
| `shell/desktop/modules/common/AppearanceConfigService.qml` | Shell 外观校验、迁移、快照 |
| 同目录 `AppearanceTokens.qml` | 派生视觉 Token，版本 10；消费者用 Token，不重复样式分支 |
| `IconAppearanceService.qml`、`BundledIcons.qml`、`BundledIcon.qml`、`SystemIconResolver.qml` | 图标持久化、命名资源及唯一与 provider 一致的系统主题解析边界 |
| `shell/desktop/modules/common/KWinEffectsService.qml`、`KWinEffectsProbe.mjs` | Shell 侧材质探测、兜底状态、警告/通知策略；纯 JS 状态机由 `tests/kwin-effects/run.mjs` 覆盖 |
| `shell/desktop/DesktopEnvironment.qml` | `appearance-settings` IPC |
| `apps/settings/` | 独立进程，经 IPC 编辑，不导入 Shell 内部 |
| `shared/qml/colorize/` | 纯 JS 调色/HCT 算法与 Shell 专用 Quickshell 采样器 |
| `shared/qml/controls/` 与 Shell 公共组件 | 通过显式主题输入复用表面和控件 |

配置归 `AppearanceConfigService`，颜色/几何/透明度/动效由 `AppearanceTokens` 派生。
Shell 形态（`windows12`/`macos`/`material`）、组件样式、玻璃预设（`liquid`/`soft`/`frosted`）、
Bar 融合/布局/显示及 Dock 配置相互独立。切换样式不重置 Dock 固定项、尺寸或独立状态。
独立应用偏好尚未与 Shell 同步，见[项目上下文](../PROJECT_CONTEXT.zh-CN.md)。

## 持久化与 IPC

`Quickshell.stateDir/appearance/config.json` 当前写入 schema **37**；完整字段以源码
`_save()` 和加载迁移为准，不用不完整示例覆盖用户整份 JSON。保留旧版迁移、各预设光学值、校验及范围裁剪。
图标另存 `appearance/icon-appearance.json`（schema 1），含旧 Dock 一次性迁移。
经防抖、`JsonConfigStore` → 平台 `state.write` → `QSaveFile` 保存，不从 QML 执行 shell 命令。

schema 37 新增数值字段 `textScale`。设置 → 主题 → 字体提供 90%、100%（恢复默认值）、
110%、125%、150%，只接受 0.9、1、1.1、1.25 和 1.5。读取时缺失或异常回退到 1，
更新时忽略非法值和重复值。仅 Shell 写文件，确认文件不存在后才初始化新档案。
空文件、损坏的 JSON、非对象顶层或不支持的版本会阻止迁移、编辑、保存和效果同步，直至成功重读。
Shell 通过 `profileLoaded` 通知设置页，拒绝编辑时返回原值。
可先修复档案，再重启 Shell。配套平台服务在此次读取时也拒绝非法 UTF-8。
传输失败后有限次重试，重连后重读或补写最新状态。

Settings 从同一文件读取首帧值，随后调用 `appearance-settings.snapshot`。
选择器独立于 KDE 字体 KCM，收到 Shell 返回的 `textScaleReady` 后启用。
旧 Shell 显示 100%，请求失败保留最后确认值。桥接层串行处理字号请求，
只保留最后一次待确认的选择。回执丢失后先读回再按需补发，最多重试三次，间隔为 0.5、1、2 秒。
设置合并目录变更通知，在后台读取已保存的比例。窗口激活时同步字号与字体名称，
即使上次重试耗尽，也保留其他正在编辑的预览。
Shell 立即提交首笔变更，随后 350 ms 内的连续选择合并保存。
`updateTextScale` 确认的是内存状态，异常退出仍可能丢失未写完的变更。Settings 不另存配置。

`TextScalePolicy.mjs` 对逻辑设计像素取整一次并限制到 1–512。Settings 和共享控件使用
`AppTheme.px(base)`，Shell 使用 `AppearanceTokens.typography.px(base)`，均传原始字号。
测量与绘制共用字体，按内容高度或 `extra(base)` 预留行高。保持 KDE 字号、应用密度、
输出 DPR、图标字形、字体样张和钟面独立。组件实装与预览通过 `appearance.textScale`
读取比例，老宿主回退到 1，固定网格可限制局部标签的最大比例。
图库将规范化的文字比例纳入预览缓存键。比例改变后，新图渲染完成时
会替换同一组件、同一尺寸的旧 PNG。
同步自 Demo 的内部实现保持原样，通过其公开字体属性对接。

schema 36 新增可选的启动画面背景：`splashBackgroundMode`（`solid`/`image`）与
`splashBackgroundImage`（本地绝对路径）。登录启动画面先于桌面树、以独立 Quickshell 实例运行，
因此直接读取同一份文件中的这两个字段，并在 60% 黑色遮罩后绘制图片；文件被删除或无效时回退纯色明暗背景。
写入方、启动画面与 Settings 共用 `shared/qml/foundation/SplashBackgroundPolicy.mjs`，远程 URL 和资源路径一律不接受。
Quickshell 不允许脚本 import 越出 shell 根目录，因此 `shell/splash/SplashBackgroundPolicy.mjs`
是指向该规范文件的符号链接，部署时会物化为 splash 入口旁的普通文件。

Settings 调用 `appearance-settings` 快照/更新并取得完整快照。新增项检查端点、范围、兼容别名及 Shell/平台不可用路径。
切换玻璃应用完整预设，Material 有独立模糊策略；重置玻璃强度不等于重置所有偏好。

## 色彩与对比度

用 `AppearanceTokens.isDarkTheme` 和语义内容 Token，特别是 `content.glassInk`，不直接用系统明暗标志选文字色。
`glassFollowsAppearanceMode` 为 false 时浅色桌面仍可能有深色玻璃，需要浅色文字。
材质填充透明度、scrim、背景模糊分开处理；染色/填充透明不意味着关闭模糊；协议材质透明度则衰减包括模糊在内的完整效果，协议见[窗口外观](WindowAppearance.zh-CN.md)。

`shared/qml/colorize/` 本地生成 Material 配色：`monet` 用 CAM16/HCT，`chinese`、`japanese` 用传统色数据和共用对比策略。
保持 sRGB 字节舍入、HCT 色域和对比度回归，不换成外部 `matugen` 或近似 Lab。
从原壁纸取色，不采 Plasma 黑白占位图；通过 `plasmashellrc` 当前 ShellPackage 定位配置，不硬编码旧 appletsrc。

源码 colorize 目录不是编译后的 `Kos.Ui` 模块。Shell/Settings 两种运行方式均需正确别名、`qmldir`、资源部署、相对导入。
共享/应用代码不导入 Quickshell 专属适配器。Material 卡片表面/花瓣模糊走公共组件，不把样式分支散落各控件。

## 图标、几何、动效

Shell 图案在 `BundledIcons` 用稳定名称登记，通过 `BundledIcon` 或注册表来源绘制，不依赖本机绝对路径或字体字形。
应用图标、媒体封面、文件缩略图各有契约。Dock 回收站等系统主题例外经 `SystemIconResolver` 集中候选和内置回退。

`SystemIconResolver.qml` 是生产 QML 中唯一调用 Quickshell 图标 provider 查询的边界。它使用
`Quickshell.iconPath(name, true)` 探测并返回 provider URL。该路径与 `image://icon` 共用
`QIcon::fromTheme()` 解析，包括当前主题、`Inherits` 继承链和 Qt 系统回退目录。不要用
`Quickshell.hasThemeIcon()` 判断图标能否渲染。它只检查完全同名的主题图标，可能拒绝 provider
实际能解析的名称。`tests/icons/resolver-boundary.test.mjs` 会拒绝生产 QML 中的
`hasThemeIcon`，也会拒绝 `SystemIconResolver.qml` 之外的直接 `iconPath` 调用。

应用图标按层选择。用户覆盖图标优先，其次是已声明的应用内置图片和分层主题映射。其余情况由
`AppPresentationService` 通过 `SystemIconResolver` 查询主题候选，再回退通用应用图标，最后由调用方
绘制占位图。未解析的裸主题名返回空来源，不能直接交给 `image://icon`，否则 provider 会绘制缺失图标
棋盘格，而不会让 `Image` 进入 `Image.Error`。

Activity 行使用同一解析契约。`ActivityAppRows.usableIconSource()` 只在共享解析器确认可渲染时保留
普通主题名。provider 包装的绝对路径仅在探测成功时保留。显式 URL 以及 Qt 资源或 data 来源直接保留。
`image://icon` 地址只接受一个非空 `fallback` 查询参数，且主名称或 fallback 至少有一个能解析。
`path`、`size`、未知或重复参数、空查询、错误百分号编码以及编码后的 scheme 或路径分隔符均会被拒绝。
裸绝对路径探测失败时转为 `file://`，让 `Image` 报告解码错误。`image://icon` 包装的绝对路径探测失败时
返回空来源。两种情况都不会落入 provider 的缺失图标棋盘格。

`IconThemeReloadService` 在 KDE 图标主题变化后递增 revision。`AppPresentationService` 清空已解析来源缓存，
`AppIcon` 在本次 Shell 会话余下时间内关闭 Qt Quick 的解码 pixmap 缓存。主题切换前后文本相同的
`image://icon` URL 不能继续复用旧主题像素。新启动的 Shell 会重新启用该缓存。

`tests/icons/runtime-render/` 的 offscreen 运行时夹具覆盖当前主题、继承主题、`hicolor` 回退、绝对路径和显式
来源、缺失与非法来源，以及通过生产主题刷新路径完成切换后的逐像素 PNG 校验。它只能证明隔离 Qt Quick
进程中的 provider 行为和渲染结果。已安装 Shell 加载、KDE 实时主题通知、GPU 渲染及多屏行为仍须在真实
Plasma Wayland 会话中验证。

登录启动画面是上述图标注册与 token 规则的明确例外：它先于桌面树运行，不加载 `BundledIcons` 或 `AppearanceTokens`，
而是直接加载 `shell/splash/nextkde-logo.svg` / `nextkde-logo-dark.svg`，并使用 `shell/splash/shell.qml` 中固定的明暗墨色。
两枚 SVG 需与 `apps/settings/icons`、`docs/images` 中的副本同步。

托盘身份在 `modules/bar/TrayIdentity.mjs` 解析：应用明确提供的提示标题、标题与专用 ID 优先于
按共享生成 ID 缓存的 daemon 回退名。两个匿名项共用 ID 时保持未解析；托盘增删会清空缓存并丢弃
过期的在途响应。单色模板使用精确应用别名，保留实时提醒/状态图案，替代模板加载失败时回退原始图标。

在独立顶栏上，按住 **Alt** 横向拖动日期或时间。拖到系统菜单旁可恢复原位，在空白处松开可自由定位，
拖过状态区图标可固定到最右侧。拖到顶栏上方或下方松开可取消。时钟靠近顶栏中央时会自动吸附。
顶栏较窄时，日期会缩短，为应用菜单的溢出按钮留出空间。悬停可查看完整日期。

`BarLayout.mjs` 按扣除顶栏边距后的可用空间计算布局。拖放完成后，`SysTrayOrderService` 将
`clockPosition` 保存到 `bar/tray-order.json`（版本 2）。0 表示位于应用菜单之前，1 表示位于状态区之后，
中间值表示时钟中心在内容宽度中的相对位置。字段缺失或无效时默认为 0。时钟不参与托盘排序和收纳。
顶栏与 Dock 融合后保留该偏好，使用 Dock 自己的时钟。

Dock、Bar、组件统一使用几何/动效 Token。窗口动画目标使用合成器全局坐标中的稳定槽位中心及静态图标尺寸，悬停放大不改变最小化落点。
桌面间距见[桌面图标](DesktopIcons.zh-CN.md)。Material 表面与连续窗口圆角渲染所有者不同，不重复裁剪或阴影。

## 合成器玻璃回退

`KWinEffectsService.qml` 经 `PlatformClient` 探测 `kwin.effects.status`。仅在确认 `glassLoaded=false`
且 `glassSupported=false` 后，glass 形态表面才用 `surface.panelFill` 绘制可读的 QML 底板；面板淡入淡出前的不透明度下限为 72%。
这两个状态无法区分插件未安装、版本不兼容或当前环境不支持等原因。特效受支持但未启用时，表面保持配置的材质，不发通知。

探测会先确认“不支持”的答复，对无响应或格式异常做有限次重试，并在降级期间每 30 秒复探。后续若报告特效已加载或受支持，便清除兜底。
纯 JS 状态机位于 `KWinEffectsProbe.mjs`，`KWinEffectsService.qml` 提供 QML 适配。每个 Shell 会话最多输出一条警告、提交一条由守护进程接受的通知请求，
引导用户打开 **设置 → 集成状态**。仅在确认 ABI 不匹配时重建，见[恢复指南](GettingStarted.zh-CN.md#系统升级-kwin-后重建插件)。
SDDM 登录界面先于 Shell 运行，没有该兜底。

## 启动器动画与文件夹层次

`AppLauncherConfigService.qml` 在版本 6 的启动台独立配置中保存 `motion.style`
（`"slide"` 或 `"spread"`，默认 `"slide"`）。`"slide"` 的上移距离固定为 96 逻辑像素，
不提供距离或速度选项。版本 5 的 `motion.enabled`/`motion.speed`/`motion.distance`
会迁移：启用映射为 `"slide"`，关闭映射为 `"spread"`，速度与距离字段丢弃。旧文件缺少字段时
沿用默认值；持久化值无效时记录警告并保留默认值。无效 IPC 更新返回错误且不改变状态。设置页
通过 `SettingsBridge` 调用 `applauncher-settings.snapshot` 与 `updateMotion(style)` 读写。

`LauncherMotion.qml` 提供两种入场样式：`"slide"` 让整个卡片从正 Y 偏移向上出现、
关闭时向下收回，网格布局与整体缩放保持固定，原生玻璃跟随布局的平移；`"spread"`
保持面板静止，沿用原有的图标散开与玻璃淡变。快速反向保留弹簧位置和速度。窗口保持映射
直至退场结束，输入则等待入场几何、淡变及图标任务完成；启用全局减少动画时各通道直接
到达目标。两种样式以下拉选择出现在启动台设置页。弹窗回归覆盖几何、反向与配置校验，
交互控制回归覆盖动画生命周期，设置页契约夹具覆盖提交与快照刷新。

`modules/applauncher/AppLauncherWindow.qml` 在文件夹打开时模糊主应用页，替代黑色压暗蒙版。
文件夹页位于被过滤的主应用页子树之外，文件夹内图标、文字及输入保持清晰。
220 ms 过渡同时驱动主应用页的 `MultiEffect`（最大模糊半径 32），并将玻璃背景 sigma
增强到至少 20；保留更强的用户模糊设置，关闭后恢复普通模糊绑定，不改写配置。
Material 沿用原有合成器模糊策略。文件夹内容拆除且模糊过渡结束后释放主应用页离屏层。
空白区域仅处理点击关闭，保留已有文件夹交互。

## Shell 文字渲染

`common/ShellText.qml` 在小字号文字静止时使用平台原生渲染，与顶部栏的原生标签一致。
`GlassText`、右键菜单行、启动器标签及 Dock 名称提示共用此策略；通知及历史、控制中心、
快速搜索、桌面组件和 Dock 信息弹窗通过 `GlassText` 继承。字体、字号、字重及系统 hinting
偏好仍由原调用方或平台设置负责。

`ShellText` 跟踪自身及祖先 Item 的缩放和旋转，变换期间使用距离场渲染，静止后恢复原生渲染。
使用显式 Scale/Rotation 变换列表的宿主需在变换生效时设置 `scalableRendering`。
启动器搜索及重命名输入框也跟随其动画容器，在静止时使用原生渲染。

右键菜单在胶囊展开期间及列表溢出时遮罩全部内容，避免滚动中的半行越过圆角。
无需滚动的菜单静止后，内缩的菜单行直接绘制到窗口。
`LiquidGlassPanel.maskContent: false` 时 QML 背景保留独立遮罩，使 Material 及回退背景仍有
正确圆角，无需把文字与背景栅格化到同一张离屏纹理。

## Settings 文字渲染

Settings 先初始化可用的 Plasma QML 主题，再将原生栅格化设为进程内 Qt Quick 的默认渲染方式，
避免主题在首次加载时覆盖 Settings 的选择。`AppTheme.textRenderType(item)` 读取宿主的默认
渲染方式。默认使用原生栅格化时，若控件自身或视觉祖先的 `scale` 不为 1、`rotation` 不为 0，
或变换列表包含 `Translate` 及单位 `Scale`/`Rotation` 之外的变换，则改用距离场渲染。

在分数设备像素比下，Qt 会用带缩放变换的字形缓存构建原生字形，FreeType 因而关闭这些字形的
hinting。Plasma 因此在分数缩放时改用距离场渲染，避免原生文字失真（QTBUG-126577）。
Settings 有意保留原生渲染，并把静止文字平移不到一个逻辑像素对齐到设备像素：栅格化后若仍
停在分数位置，线性采样会把细笔画拆到两个像素上。代价是分数比例下无法获得 hinting 后的
原生字形。缩放或旋转中的文字不对齐：局部平移不再对应设备像素。

## 验证与审阅

五档文字逐一交叉验证 100%、125%、150% 输出缩放，重点覆盖 Wayland 2560×1600、125%。
默认档与原版对照，检查重启、断连、切换字体家族、长标签、窄窗、中英文和明暗外观。
包含系统字体、组件和 Settings 测试组。

按[开发指南](Development.zh-CN.md)仅 VM/CI 验证。覆盖迁移、快照/IPC、浅/深/系统主题、浅桌面深玻璃、
玻璃/Material/配色、Bar/Dock 融合、源码/安装模块路径、图标回退、减少动态效果。
全屏/最大化/混合缩放另见[窗口外观](WindowAppearance.zh-CN.md)。offscreen Token 测试不能证明实时模糊、GPU 性能或多屏行为。
文字改动在 100%、125%、150%、200% 输出缩放及跨屏移动时对比中英文标签和输入框。
覆盖菜单展开、子菜单及滚动，启动器搜索、文件夹、编辑及拖放，以及开关动画反向；
在玻璃和 Material 主题下分别检查静止及运动中的文字。

合成器玻璃回退运行 `node tests/kwin-effects/run.mjs`（注册为 `kos-shell.kwin-effects-probe`）。在 VM 中使已安装的
`glass.so` ABI 不受支持后登录，确认可读底板、一条警告和一条通知。重建/恢复插件并重新登录后确认玻璃恢复。另需确认
插件受支持但 `glassEnabled=false` 时不绘制兜底、不发通知。greeter 不在本检查覆盖范围内。
