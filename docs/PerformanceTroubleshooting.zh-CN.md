# GPU 占用与桌面重绘排查手册

[文档索引](README.zh-CN.md) · [开发指南](Development.zh-CN.md)

本文记录 NextKde（Shell + KWin 插件）在 Wayland 合成场景下排查周期性 GPU 冲高、桌面闪烁与空转重绘的标准流程，以及开发 QML / KWin 渲染路径时必须遵守的性能注意事项。

## 三步快速定位“周期性 GPU 冲高 / 界面闪烁”

当出现“无操作时 GPU 周期性从低位冲高”或怀疑桌面组件持续触发合成时，按以下顺序定位（全程无需注销，测完立即恢复）：

1. **开启 KWin 绘制高亮（Show Paint）并最小化普通窗口**
   ```sh
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect showpaint
   # 排查完成后关闭：
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect showpaint
   ```
   - 观察手离鼠标时屏幕哪块区域在闪烁。
   - **最小化所有普通应用窗口**：若只留桌面后停止闪烁，元凶是应用窗口（含 GPU 监控工具、终端光标或浏览器后台动画）的观测者效应/持续提交帧；若空白桌面仍在闪，继续下一步。

2. **检查并临时卸载 KWin 特效插件（即时生效）**
   ```sh
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.activeEffects
   # 正常静止桌面下应仅包含常驻基础设施（如 glass、kos_bridge 等），不应长期卡着动画特效。
   # 若怀疑特效自身重绘，可临时卸载并观察 showpaint 是否立即停止：
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect glass
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect kos_bridge
   # 测完恢复：
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect glass
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect kos_bridge
   ```
   - 卸载后若依然闪烁，说明并非 KWin 特效主动空转，而是底层 Wayland 客户端仍在持续提交新帧。

3. **3 秒暂停法与 `WAYLAND_DEBUG` 逐表面抓帧**
   ```sh
   pkill -STOP quickshell && sleep 3 && pkill -CONT quickshell
   ```
   - 若暂停的 3 秒内桌面彻底静止不闪，100% 确认是 `quickshell` 的表面在持续提交 `damage` 触发 KWin 合成。
   - 若 `qt.scenegraph` 日志被过滤，可直接用 `WAYLAND_DEBUG=client` 统计每个 Wayland 表面的提交次数（实测最准确）：
     ```sh
     systemctl --user stop kos-shell.service
     WAYLAND_DEBUG=client timeout 10 quickshell --no-duplicate -c kos 2>/tmp/qs_wl.log >/dev/null
     systemctl --user start kos-shell.service
     grep "get_layer_surface" /tmp/qs_wl.log
     grep -o "wl_surface#[0-9]*\.commit" /tmp/qs_wl.log | sort | uniq -c | sort -rn | head -n 15
     ```

---

## Shell / QML 防空转开发注意事项

1. **禁止在返回新对象或新数组的快照属性里误绑高频信号（如 1 秒时钟）**
   - 在 Wayland 下，全屏窗口（如 `DeskCenterWindow`）里即使只有很小一块区域刷新，也可能带动整屏提交 buffer damage，并连带唤醒上层或同层的 Glass 毛玻璃重绘。
   - **反面案例**：[WidgetHostService.qml](../shell/desktop/modules/deskcenter/WidgetHostService.qml) 中的 `activityUsageSnapshot()` 原本只需每天变化一次的日期字符串，却读取了每秒更新的 `host.now.getTime()`，导致 [ActivityUsageService.qml](../shell/desktop/modules/deskcenter/ActivityUsageService.qml) 明明 10 秒才拉一次数据，桌面 `activity` 快照却**每秒**都返回新对象与新数组。结果 [ActivityContent.qml](../widgets/org.nextkde.widget.activity/ActivityContent.qml) 里的 5 个 `Repeater` 与 `Image { asynchronous: true }` 每秒整批销毁重建并异步解码图标，造成全屏 `DeskCenterWindow` 一秒闪好几次。
   - **正确做法**：将仅按天变化的 `_todayKey` 拆成独立状态属性，仅在跨天日期字符串真正变化时更新；所有给 `Repeater` / 列表提供数据的快照都不得依赖每秒跳动的 `now`。

2. **所有 `Canvas.requestPaint()` 必须加可见性门控并监听显隐切换**
   - 许多弹窗或切换分支在界面关闭或切走后依然保持实例化（例如 `AnimatedPopupWindow` / `PopupWindow` 关闭时是把窗口隐藏，子项自身的 `Item.visible` 仍可能保持 `true`）；未做可见性门控的 `Canvas` 仍会在后台持续响应数据变更调用 `requestPaint()`。
   - **标准写法**：
     - 窗口内组件推荐绑定 `readonly property bool shouldPaint: visible && (!Window.window || Window.window.visible)`（保留 `!Window.window` 以兼容离屏预览渲染，参考 [TrafficChart.qml](../shell/desktop/modules/bar/networktraffic/TrafficChart.qml)）。
     - 若只需拦截元素自身被 `visible: false` 隐藏的分支，也可直接判断 `visible`（参考 [ClockContent.qml](../widgets/org.nextkde.widget.clock/ClockContent.qml) 中的 `secondsRing`）。
     - 信号处理：`onXxxChanged: if (shouldPaint) requestPaint()`、`Component.onCompleted: if (shouldPaint) requestPaint()`，并补充 `onShouldPaintChanged: if (shouldPaint) requestPaint()`（或 `onVisibleChanged`）确保重新打开时立刻补绘最新数据。

3. **区分“值相等自动去重”的标量与“每次必触发变更”的新建容器**
   - 像 [MetricsService.qml](../shell/desktop/modules/common/MetricsService.qml)（10 秒轮询）+ [CpuTemperature.qml](../shell/desktop/modules/bar/CpuTemperature.qml) 对外暴露取整后的整数 `currentC`，值不变时 Qt 不会重绘 `Text`。
   - 返回新 `{}` 或 `[]` 的属性永远视为引用变化，一旦下游挂了 `Repeater`、图形重算或异步图片加载，就会引发全量重建。

4. **高频数字变化区域使用固定列宽，禁止引发重排连锁反应**
   - 像顶栏网速 [NetworkService.qml](../shell/desktop/modules/bar/NetworkService.qml)（1 秒采样）+ [NetworkTraffic.qml](../shell/desktop/modules/bar/NetworkTraffic.qml) 通过预设最大分支宽度与等宽数字（`tnum`）锁定列宽，避免数字位数变化牵动整条顶栏托盘重新排版。

5. **隐藏轮播页/卡片必须同步关闭 `visible`（不能只设 `opacity: 0`）**
   - 仅把 `opacity` 设为 `0` 时，子项的 `visible` 仍为 `true`，内部所有周期 `Timer` 与动画会继续在后台驱动整窗 `wl_surface.commit`（尤其带有 Glass 毛玻璃的 Dock 窗口还会被持续唤醒模糊）。
   - **反面案例**：[DockInfoCarousel.qml](../shell/desktop/modules/dock/DockInfoCarousel.qml) 切换轮播页时只将非当前页 `opacity` 设为 `0`，而 `visible` 保持 `true`，导致已切走隐藏的 [org.nextkde.dock.eyes](../widgets/org.nextkde.dock.eyes/Widget.qml) 仍在后台每 45ms + 220ms 持续触发 Dock 窗口提交帧。
   - **正确做法**：淡出完成后立即关闭 `visible`（`visible: carousel.cardVisibleId(cardId) && (shown || opacity > 0.001)`），既保留过渡动画、又让隐藏卡片的组件与后台定时器彻底休眠（并配合 `_activeVisible: root.visible && (!Window.window || Window.window.visible)` 在窗口整体隐藏时也暂停）。

---

## KWin 插件（`kos-bridge` / `glass`）性能注意事项

1. **静态未变换窗口拆分内区直绘与外圈裁剪**：在 [bridge.cpp](../kwin/kos-bridge/bridge.cpp) 与 [continuousclip.cpp](../kwin/kos-bridge/windowappearance/continuousclip.cpp) 中，静止未变换连续圆角窗口内部直接走 `Effect::drawWindow`，仅外圈边缘与圆角走 `ContinuousClip` 离屏合成，避免大面积窗口每帧整窗经过 FBO，同时保留最大化窗口的连续圆角效果。
2. **高成本遮挡剔除**：上层不透明连续圆角窗口覆盖区域从下层窗口及 [glass.cpp](../kwin/glass/src/glass.cpp) 模糊区域的 `deviceRegion` 中剔除，防止被全屏/最大化窗口挡住的桌面组件仍在后台执行 Kawase 模糊与 FBO 捕获。
3. **sRGB 目标跳过冗余色彩转换 pass**：[titlebargputint.cpp](../kwin/kos-bridge/windowbuttons/titlebargputint.cpp) 与 [glass.cpp](../kwin/glass/src/glass.cpp) 在标准 sRGB 目标上跳过不必要的色彩空间转换 pass 与 FBO 分配；仅在 [buttonrenderer.cpp](../kwin/kos-bridge/windowbuttons/buttonrenderer.cpp) 等涉及 `Modulate | TransformColorspace` 混合时注意将常数调制定标转换到线性空间，避免双伽马发白发灰。
4. **保持多版本 KWin SDK 兼容**：CI（[tests.yml](../.github/workflows/tests.yml)）覆盖 KWin 6.6 / 6.7 / 6.8，[glass CMakeLists](../kwin/glass/CMakeLists.txt) 最低要求 6.4+。跨版本 API 差异（例如 `Item::opaque()` 在 ≤6.6 返回 `KWin::Region`、≥6.7 返回 `KWin::RegionF`，以及 6.4+ 原生圆角属性）统一通过 `if constexpr` / `requires` 分支隔离。

---

## 已排查并补齐门控的同类 `Canvas` 组件

以下此前缺少可见性门控的 `Canvas` 组件均已补齐 `shouldPaint`（`visible && (!Window.window || Window.window.visible)`）及 `onShouldPaintChanged` 补绘：

- **1Hz 网速/连通性图表**（位于 `AnimatedPopupWindow` 内，此前关闭面板后仍在后台每秒重绘）：
  - [TrafficChart.qml](../shell/desktop/modules/bar/networktraffic/TrafficChart.qml)
  - [ConnectivityGrid.qml](../shell/desktop/modules/bar/networktraffic/ConnectivityGrid.qml)
- **10 秒随 `MetricsService` 更新的系统图表 `Canvas`**：
  - [UsageSparkline.qml](../shell/desktop/modules/bar/UsageSparkline.qml)、[UsageRing.qml](../shell/desktop/modules/bar/UsageRing.qml)
  - [SystemContent.qml](../widgets/org.nextkde.widget.system/SystemContent.qml)、[org.nextkde.dock.system/Widget.qml](../widgets/org.nextkde.dock.system/Widget.qml)

---

## 本页适用范围

- 仅排查由本仓库 Shell QML 或 KWin 插件引起的周期性唤醒与重绘；不包含显卡驱动省电降频（低频状态下单帧合成也会拉高百分比读数）及第三方 Electron/浏览器内部动画。
