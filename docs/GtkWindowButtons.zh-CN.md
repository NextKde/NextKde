# GTK 原生三色窗口按钮

GTK 与 Qt 共用设置中的 **KOS window appearance（KOS 窗口外观）** 总开关，
以及 **Window button icons（窗口按钮图标）** 的“始终显示 / 悬停显示”选项。
无需单独安装或启用 GTK 样式。

- 开启窗口外观：同步 GTK 3/4 原生三色按钮样式，按钮默认位于右侧。已有的右侧布局、菜单位置和按钮顺序保持原样。
- 关闭窗口外观：恢复原 GTK 样式和布局，保留已记录的应用适配规则，重新开启时继续使用。
- 修改图标模式：GTK 原生按钮与 Qt/KWin 按钮采用相同配置。悬停模式只隐藏符号，保留三色圆点。
- 安装、升级执行窗口默认配置时同步 GTK；保留已经关闭总开关或改用其他装饰的用户选择。

绿色按钮使用 GTK 自带的最大化/还原，不进入全屏。GTK 应用需重启后读取更新的样式；
重新登录会同时应用原有 Qt 装饰切换与 GTK 样式。仅窗口控制按钮被修改，工具栏保持原主题。

标准 GTK 3 标题栏现在通过随项目安装的 `libkos-gtk-window-controls.so` 自动识别，
不需要登记应用名称。模块检查实际 `GtkHeaderBar`、可见的标准关闭按钮以及窗口映射状态：
确认存在原生按钮后，Wayland 使用窗口控制协议声明客户端绘制，XWayland 使用窗口属性通知 KWin。
KWin 停止该窗口的浮层、输入拦截和背景采样。按钮隐藏或移除时撤销声明，恢复原有浮层策略。
识别由 GTK 控件事件触发，不轮询进程、像素或标题栏，也不依赖 Remmina 等应用名单。

未知窗口继续使用浮层。GTK 4 没有 `GTK_MODULES`：标准 GTK 4 标题栏由随项目安装的
`libkos-gtk4-window-controls.so` 自动识别。启动片段把它加入 `LD_PRELOAD`，观察者在
`GtkApplication` 启动后或窗口 `present` 时检查实际的 `GtkWindowControls`
（`GtkHeaderBar` 和 libadwaita 的 `AdwHeaderBar` 都内嵌它）。看到可见的 `windowcontrols` 关闭按钮后，
沿用 GTK 3 的声明：Wayland 发送空 `set_buttons` 且 `enabled=0`，XWayland 设置
`_KOS_GTK_NATIVE_CONTROLS_V1`。KWin 停止该窗口的浮层、输入拦截和背景采样。
按钮隐藏、窗口解除映射或关闭时撤销声明。关闭和最小化的行为见
[GTK 4 归属契约](Gtk4NativeControlsPlan.zh-CN.md#判定)。观察者不绘制、不隐藏按钮，不按应用 ID、
标题或可执行文件名判断，也不轮询像素。

观察者没有初始化构造函数或工具包链接依赖，只使用 libc 以及系统单独提供的 libdl。
在未加载 GTK 4 的进程（包括 KWin、Plasma 和 shell）中，观察者不解析 GTK、Wayland
或 X11 符号。Flatpak 会清空宿主
`LD_PRELOAD`，沙箱内应用、Chromium/Edge 自绘标题栏，以及没有标准 `windowcontrols`
的窗口继续使用浮层。服务端装饰继续使用装饰器原生按钮。

安装与升级都会部署模块并同步现有总开关。首次安装模块或从旧版本升级后，完整注销登录一次，
让 Plasma 自动加载生成的 `plasma-workspace/env/kos-gtk-window-controls.sh`；不需要手动导出
环境变量。之后新启动的标准 GTK 3 应用自动参与识别，GTK 4 应用在重新登录后由同一脚本
预加载观察者。此脚本保留已有 `GTK_MODULES` 和 `LD_PRELOAD` 项，重复同步不重复添加；
关闭开关会恢复样式并移除受管理的启动配置，已经运行的应用需退出后重开，
会话环境的完全恢复在下次登录生效。用户原先关闭总开关的状态会在升级中保留。

`WindowSettings` 使用内置资源同步 GTK，不依赖源码目录。用户原有 CSS、其他 GTK 设置及
GSettings 布局会备份并在关闭时恢复；升级会从原始备份恢复先前被强制移到左侧的右侧布局，
没有可用右侧配置时采用 `:minimize,maximize,close`。Chrome/Chromium 继续使用右侧覆盖式按钮，
不因这项布局修正禁用浮层。用户后续更改的无关配置会保留。不能写入配置时向设置页
报告错误，不把失败当作启用成功。受声明式管理的符号链接不会被覆盖。

旧版兼容性维护工具仍可添加或移除人工确认的规则；标准 GTK 3 自动识别不使用这些规则：

```sh
./tools/kosctl gtk-buttons adapt org.example.Application
./tools/kosctl gtk-buttons fallback org.example.Application
```

这不是另一套用户开关。安装/卸载低层样式命令仅供开发验证，不作为日常启用步骤。
所有项目安装、运行和验证只在虚拟机执行。测试入口与边界见[英文说明](GtkWindowButtons.md#vm-acceptance)。
`run-vm.py` 在深浅色下验证 GTK 3、GTK 4 和 libadwaita。libadwaita 夹具还会检查失焦时
实际绘制的圆点和边框颜色。需要 PyGObject、Pycairo、Pillow 及 GTK 和 libadwaita 的自省包。

Firefox 的标题栏需要单独的[原生适配](FirefoxWindowButtons.zh-CN.md)，登记后共用上述开关。

自动识别验收入口为 `tests/gtk-buttons/automatic-vm.py`，覆盖无应用规则的 GTK 3/4
Wayland/XWayland 窗口、按钮隐藏/恢复、真实 Remmina、全新安装和已有配置升级。
运行器还会在开关前后启动新进程检查预加载。GNOME 2048 的结果单独写入
`2048-result.txt`，缺少宿主包时明确标为跳过。预加载和 Wayland 生命周期检查见
[GTK 4 实现契约](Gtk4NativeControlsPlan.zh-CN.md)。
外层会话使用 Wayland 时传入 `--outer-wayland`，仍检查两种客户端后端，只省略可选的 Remmina 截图。
构建依赖增加 GTK 3、GTK 4 开发包和 Wayland scanner；`kosctl deps` 与 Nix 打包均包含
所需依赖。安装目录缺少模块或观察者时会明确失败，不会将仅安装样式报告为识别已启用。

### GTK 按钮外观

模块直接绘制标准 GtkHeaderBar 中已有的 GtkButton，保留 GTK 的点击行为和无障碍语义，不创建浮层。圆点使用与 KWin 装饰器相同的 14 像素尺寸、0.75 像素边框、颜色及符号比例；按钮点击区域至少 28 像素。绿色按钮在最大化和还原时切换双三角符号，并遵循统一的符号显示设置。关闭集成、移除托管样式后，绘制回调让回 GTK 默认外观。

GTK 4 使用同一套几何尺寸，但不接管绘制：`gtk-4.0.css` 在原有 `windowcontrols` 图像节点上画出固定尺寸的图层，并接管按钮间距，使 GTK 与 libadwaita 的样式都保持装饰器的 28 像素中心距。7 像素透明边框让每个图像至少拥有 28 像素画布；即使 GTK 分配更大的图像，14 像素圆点、1 像素内嵌边框和符号仍保持原尺寸。28 像素悬停光环也是图像图层，位于圆点下方。`AdwDialog` 以浮动方式呈现时使用 libadwaita 的 `AdwSheetControls`，其关闭图像可能填满按钮；应用主题（如 LACT 的 Breeze 样式）也可能以高于用户 CSS 的优先级重置标题栏按钮背景。两者都不会拉伸绘制或抹掉光环：图像图层使用固定的背景尺寸，按钮只提供点击区域和间距。圆点颜色、失焦颜色以及符号 SVG（含最大化/还原切换与始终/悬停显示偏好）均与 KWin 装饰器及 GTK 3 模块一致。

修改 GTK 4 图层时，请在[生成脚本](../tools/assets/generate_gtk4_window_buttons.py)中编辑共用的符号和配色，再运行 `python3 tools/assets/generate_gtk4_window_buttons.py`，将生成的样式表与源代码一并提交。GTK 和 Qt 设置仍使用自包含的样式表。
