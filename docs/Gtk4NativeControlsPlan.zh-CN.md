# GTK 4 原生按钮自动识别

[English](Gtk4NativeControlsPlan.md) · [用户指南](GtkWindowButtons.zh-CN.md)

本文记录已经实现的契约与设计依据：`shared/gtk4/observer/observer.c` 由启动片段预加载，
按窗口声明标准 GTK 4 标题按钮。GTK 3 自动识别保持原样。

GNOME 2048 这类 GTK 4 / libadwaita 窗口曾叠两组三色圆点：`gtk-4.0.css` 已经把
`GtkWindowControls` 画成圆点，KOS Bridge 又因为该窗口没有声明客户端按钮而再画一层。
2048 上 Bridge 报 `declared=false`、`nativeControls=false`。现在**有标准标题按钮的
GTK 4 窗口**会自动声明，浮层停下；不按应用 ID 登记，也不把绘制权交给 KWin。

## 结论

在进程内观察真正的 `windowcontrols` 关闭按钮，沿用 GTK 3 模块已经使用的声明：Wayland 上对 `kos_window_controls_v1` 发送空列表且 `enabled=0`，XWayland 上设置 `_KOS_GTK_NATIVE_CONTROLS_V1`。协议写明声明本身就退出旧浮层，`enabled=0` 只表示继续由客户端绘制。CSS、点击和无障碍仍留在 GTK。

不实现 Mutter 私有的 `gtk_shell1`，也不从合成器读 AT-SPI。这两条都证明不了“这个 surface 上有可见的标准关闭按钮”。

## 判定

对每个 `GtkWindow` 单独判断，不看应用 ID、窗口标题或可执行文件名。

算作有原生按钮，须同时满足：

- 窗口已映射，并且有对应的 `GdkSurface`。
- 控件树里有 CSS 名为 `windowcontrols` 的控件。
- 它里面有可见的、带 CSS 类 `close` 的按钮。GTK 4.24 的 `GtkWindowControls` 就是这样创建关闭按钮的，动作名是 `window.close`。
- `GtkHeaderBar` 和 `AdwHeaderBar` 都内嵌这对控件。libadwaita 1.10 的标题栏节点是 `windowcontrols.start` / `windowcontrols.end`。观察者只链接 GTK 4 的公开 CSS 名和类，不链接 libadwaita，也不列举应用。

以下不算，继续浮层：

- 只有客户端装饰、没有上述关闭按钮。全屏、不可关闭、或 `show-start-title-buttons` / `show-end-title-buttons` 把按钮关掉时，撤销声明。
- 自绘框，例如 Firefox、Chromium/Edge。它们没有 `windowcontrols`。
- `GtkWindowControls:use-native-controls`。GTK 写明该属性只在 macOS 换成系统按钮，在 Linux 上没有效果，不能当作“改由合成器绘制”。

按钮隐藏、窗口解除映射或 surface 更换时撤销声明，与 GTK 3 模块相同。最小化或关闭时，合成器用客户端最后一帧播放动画；声明随表面消失后，浮层也不会补画到这一帧上。窗口被遮挡时，Bridge 仍记录归属声明及已提交的接管状态。已接管的协作控件继续绘制；声明撤销后，活动窗口绘制回退浮层时清除记忆的归属状态。识别由控件的 map/unmap 事件触发，不轮询进程、像素或标题文字。

关闭按钮的无障碍标签是 `_("Close")`，会随语言变成“关闭”等译文。AT-SPI 动作描述同样走翻译。所以不能在合成器里匹配英文字符串 `Close`。进程内的 CSS 类 `close` 和动作名 `window.close` 不随语言变化。

## 为什么不能复用 GTK 3 模块

GTK 4.24 没有 GTK 3 的模块加载器：

- 4.24.0 树里不存在 `gtk/gtkmodule.c`（GTK 3 用它读取 `GTK_MODULES` 并调用 `gtk_module_init`）。
- 留下的 `gtk/gtkmodules.c` 只计算搜索路径。调用点是输入法（`immodules`）、打印后端（`printbackends`）和媒体后端（`media`），没有通用模块初始化。
- [运行环境说明](https://docs.gtk.org/gtk4/running.html) 列出 `GTK_PATH`、`GTK_IM_MODULE`、`GTK_A11Y` 等，没有 `GTK_MODULES`。`GTK_PATH` 还被 GTK 2/3 读取，文档明确说不适合做成会话级变量。

因此不能把 `libkos-gtk-window-controls.so` 加进 `GTK_MODULES`，也不能把一个 `.so` 放进 `libdir/gtk-4.0/modules` 就指望每个 GTK 4 进程加载它。

## 加载

实现为 `shared/gtk4/observer/observer.c`，安装为 `lib/libkos-gtk4-window-controls.so`。它不绘制按钮。

约束：

- 动态依赖限于 libc 和系统单独提供的 libdl。尤其不能链接 `libgtk-4.so.1`、`libadwaita` 或 `libwayland-client`，以免 Plasma 会话中包括 KWin 在内的进程被拉入工具包依赖。
- 没有构造函数。`g_application_run`、`gtk_window_present` 和 `g_module_symbol` 是仅有的导出入口；它们用 `dlsym` 转调原实现。`g_application_run` 和 `gtk_window_present` 在 GTK 3/4 中 ABI 相同，GTK 3 进程只会多一次转发；`gtk_window_present` 再按窗口类型分派，避免混合进程把 GTK 3 窗口交给 GTK 4。`g_module_symbol` 则用于在 PyGObject、GJS 等通过 `libgirepository` 直接对动态库句柄查表调用时拦截上述两个符号。只有在 `dlopen` 确认 `libgtk-4.so.1` 已加载时才挂观察者。`g_application_run` 在主循环第一个 idle 启动，避开 GtkApplication 内部可能不经过符号拦截的 `gtk_init`。
- 不拦截 `gtk_init` / `gtk_init_check`：GTK 3 的原型是 `(int *, char ***)`，GTK 4 是 `(void)`，全局覆盖会让会话里的每个 GTK 3 应用按错误 ABI 调用。纯 GTK 4 应用经 `gtk_window_present` 接入；不走 `GtkApplication` 又不用 `present` 的窗口继续使用浮层，可用 `kosctl gtk-buttons adapt` 人工确认。
- 启动时先 `dlopen("libgtk-4.so.1", RTLD_NOLOAD)`；只有这个进程已经加载 GTK 4 时才 `dlsym` 其余符号。没有 GTK 的进程不会解析 GTK、Wayland 或 X11 符号。
- Wayland 与 Xlib 函数同样通过 `RTLD_NOLOAD` 取得；对应库不在进程里时保持空指针并跳过该后端。
- 符号解析限定 GTK 4.0 就有的 API（`gtk_widget_get_css_name`、`gtk_widget_has_css_class`、`gtk_native_get_surface`、`gdk_wayland_surface_get_wl_surface`）。不要求 4.18 的 `use-native-controls`，也不要求 4.22。

安装位置和生命周期对齐现有 GTK 3 启动片段：总开关开启时写 `plasma-workspace/env/` 下的脚本，把该库加入 `LD_PRELOAD`；关闭时删掉这段。不写入 `/etc/ld.so.preload`。首次生效仍需注销登录；已经运行的进程保持原环境。脚本不得覆盖用户已有的 `LD_PRELOAD` 项。

`gtk_shell1` 版本 7 的 `set_a11y_properties` 只递交 AT-SPI 总线名和顶层对象路径，不包含按钮有无或几何。

## 声明

Wayland：`get_controls` 之后 `set_buttons` 空数组、`enabled=0`，然后提交 surface。这与 `shared/gtk/module/module.c` 的 GTK 3 路径相同。协议规定空列表不绘制、不拦截；`enabled=0` 保留声明并要求客户端继续画。Bridge 现有的 `declared` 路径会停掉浮层、输入拦截和背景采样。

每个 Wayland 显示连接各自管理 registry、manager 和窗口声明。manager 全局对象被移除时，
只销毁本地 manager 和 controls 代理，不发送协议请求。保留 registry 以发现替代对象，并为
仍符合条件的窗口重新声明。显示连接关闭时也销毁 registry。

XWayland：同一原子 `_KOS_GTK_NATIVE_CONTROLS_V1`，值为 `CARDINAL` 1。Bridge 已经把它记入 `nativeControls`。撤销时删除该属性。

不新增协议，不把按钮矩形交给 KWin，也不隐藏 GTK 按钮。圆点继续由已安装的 `gtk-4.0.css` 画在 GTK 的 image 节点上；点击仍走 `window.close` / `window.minimize` / `window.toggle-maximized`。

一个 surface 一份声明。对话框只要有可见关闭按钮就声明。同一应用的另一个没有标题按钮的窗口不跟着声明。

## 不覆盖的范围

Flatpak 会清掉宿主的 `LD_PRELOAD`（`flatpak-run.c` 的 `default_exports` 把 `LD_PRELOAD` 设为空）。观察者不在沙箱运行时里，宿主库也进不去。不为这件事放宽 Flatpak 权限或加载宿主 `.so`。沙箱内的 GTK 4，包括 Flatpak 版 2048，继续用浮层。Snap 一类会清掉宿主预加载的封装同样保留浮层。

`kosctl gtk-buttons adapt` 仍只给无法用上述判定的自绘窗口做人工确认，不参与这条自动路径。

服务端装饰继续走装饰器按钮。协作协议已经声明过的窗口保持现有优先级。

## 验收

只在虚拟机里做，入口是 `tests/gtk-buttons/automatic-vm.py`，不新增一套会话。

1. 无应用规则的 GTK 4 夹具，Wayland 和 XWayland 各一次：带 `GtkHeaderBar` 或 `AdwHeaderBar` 的窗口在映射后 `declared` 或 `nativeControls` 为真，且 `painted` 为假；关掉关闭按钮后恢复浮层；再打开后再次声明。
2. 不加载观察者的同一夹具保持今天的浮层，防止测试假阳性。
3. 已安装的 GNOME 2048 宿主包不写 adapt 规则。窗口只剩一组圆点，Bridge 对该窗口不再 `painted`。缺包时将此项标为跳过。
4. 总开关关闭后，从新进程的加载映射确认没有观察者，并检查 GTK 4 样式文件恢复原样。
5. `readelf` 检查无工具包依赖。用一个非 GTK 程序和一个已加载但未初始化 GTK 的程序在 `LD_PRELOAD` 下启动，确认运行成功且加载器追踪中没有观察者发起的工具包符号绑定。

离线 CTest `kos-window.gtk4-wayland-lifecycle` 检查本地销毁、重新绑定和连接隔离。
图形验收时，合成器重启会断开旧 Wayland 客户端。在新会话启动 GTK 客户端，确认能自动恢复归属声明。
Bridge 的 `rules_test` 覆盖两次绘制之间发生的归属变化。VM 中还需检查先遮挡窗口、
恢复客户端按钮再关闭的动画，以及协作窗口刚完成接管就最小化的动画。确认动画中始终
只显示一组按钮，并确认活动 GTK 窗口隐藏按钮后恢复浮层。

## 来源

- GTK 4.24.0 `gtk/gtkmodules.c`、`gtk/gtkimmodule.c`、`gtk/print/gtkprintbackend.c`、`gtk/gtkmediafile.c`；`gtk/gtkmodule.c` 在该树中不存在。运行期变量：[Running and debugging GTK Applications](https://docs.gtk.org/gtk4/running.html)。
- 按钮节点、`close` 类、`window.close`，以及 Linux 上无效的 `use-native-controls`：[gtkwindowcontrols.c @ 4.24.0](https://raw.githubusercontent.com/GNOME/gtk/4.24.0/gtk/gtkwindowcontrols.c)。无障碍标签使用 `_("Close")` / `_("Minimize")` / `_("Maximize")`。
- libadwaita 1.10 标题栏内嵌 `windowcontrols`：[adw-header-bar.c](https://raw.githubusercontent.com/GNOME/libadwaita/1.10.0/src/adw-header-bar.c)。
- `gtk_surface1.set_a11y_properties` 自版本 7 起，只有总线名和对象路径：[gtk-shell.xml @ 4.24.0](https://raw.githubusercontent.com/GNOME/gtk/4.24.0/gdk/wayland/protocol/gtk-shell.xml)。
- Flatpak 1.16.2 清空宿主 `LD_PRELOAD`：`common/flatpak-run.c` 的 `default_exports`。
- 本仓库声明契约：`shell/native/surface-shape/kos-window-controls-v1.xml`，GTK 3 实现：`shared/gtk/module/module.c`。
