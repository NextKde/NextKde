# Consistent Dock content insets

[简体中文](#统一-dock-内容边距)

**Status** — Implemented. `AdaptiveMath.mjs` solves the surface thickness and the shared content frame together; the icon, card, accessory and divider-slot hosts bind their cross-axis size to that frame, the artwork fills it, and the running marker is painted in the screen-edge inset band. `tests/dock/policy.test.mjs` covers the first acceptance bullet and host wiring. The table below records the layout before this change for comparison; graphical VM measurement remains outstanding. The macOS comparison is in [macOS Dock icon geometry](MacDockIconGeometry.md).

## Previous geometry

The Settings slider specifies a preferred thickness of 40–100 logical pixels. The adaptive solver picks an icon size `S` that fits the available length and derives the actual thickness `H`. Icons are centered and reserve an active plate of thickness `S + 2G`, where `G` grows with the icon size. Both card carousels use a thickness of `1.2 × S`. The row's end padding also grows with `S`. These rules leave different amounts of space inside the same Dock. [Settings](../apps/settings/pages/DockSettingsPage.qml) · [Adaptive solver](../shell/desktop/modules/dock/AdaptiveMath.mjs) · [Icon](../shell/desktop/modules/dock/DockIcon.qml) · [Bottom cards](../shell/desktop/modules/dock/DockInfoCarousel.qml) · [Side cards](../shell/desktop/modules/dock/DockSideInfoCarousel.qml)

With the macOS preset, square artwork and ample room along the Dock, the previous formulas gave these approximate straight-edge clearances in logical pixels.

| Preferred thickness | Actual thickness | Icon artwork | Active plate | Card |
| ---: | ---: | ---: | ---: | ---: |
| 40 | 39 | 5.5 | 2.3 | 2.7 |
| 60 | 59 | 8.5 | 3.8 | 4.3 |
| 100 | 99 | 14.0 | 6.0 | 6.9 |

## Implemented layout

Use **6 logical pixels** as the initial rest-state inset from the Dock surface's straight long edges to the icon slot and card frame. Every content frame spans the thickness that remains, and the artwork fills its frame. The running marker is painted in the screen-edge inset band, outside the content frame, so showing or hiding it never changes the artwork. This keeps state changes from moving neighboring items and allows artwork from different icon themes to keep its original proportions.

Separator slots use the same content thickness. Their painted hairline retains its existing fraction of the full Dock height, so this aligns the row frame without changing the separator's visible length.

1. In `AdaptiveMath.mjs`, solve thickness and length together. For each candidate thickness `H` up to the configured target, use a content thickness of `H − 2 × inset`. The artwork fills that content thickness; use the rendered slot lengths, spacings, separators, accessory reserves and end insets to evaluate the length budget. In tight layouts, reduce the candidate thickness and icon size together, using the existing icon floor and card visibility policy. Measure the row using the same dimensions and rounding as the solver. If even the minimum layout exceeds the length budget, record that it exceeds capacity and keep the inset while applying the existing compact-layout policy.
2. In `DockContainer.qml`, pass the solved thickness and per-end insets to the icon, carousel, divider and accessory hosts. The side Dock uses the same geometry before the row rotates. Start each end at 6 logical pixels and increase it only as required by the rounded outline. Validate the first and last occupied frames against that outline. A flush taskbar can use the straight-edge inset directly. Space added by relaxed distribution remains part of the layout.
3. The artwork fills the content frame; nothing is reserved inside it for the running marker. Paint the marker in the screen-edge inset band, capped to that band, with its outer edge on the surface edge; a marker taller than the band overlaps the artwork instead of shrinking it. Cancel the icon's hover-scale displacement for the marker so it stays in the band while the artwork magnifies. Bind each carousel's cross-axis size to the content thickness. Derive its inner radius from the actual outer geometry and clamp it to the card's dimensions. Existing widget entry points keep receiving their host layout through their current interface.
4. Give the integrated status area the same space budget. Center its controls in the frame, preserve the minimum tray cell size, and allow two rows only when the budget fits both. Continue reserving the single-row length before solving the Dock geometry so changing the tray row count cannot feed back into the thickness calculation. Hover, launch bounce and dragging apply their visual transforms after rest geometry is computed. The gap between the Dock and screen edge remains governed by `DockWindow.qml`. [Container](../shell/desktop/modules/dock/DockContainer.qml) · [Status area](../shell/desktop/modules/bar/BarStatusArea.qml) · [Tray](../shell/desktop/modules/bar/SysTray.qml) · [Dock window](../shell/desktop/modules/dock/DockWindow.qml)

## Acceptance

- `tests/dock/policy.test.mjs` covers settings of 40, 60 and 100, adjacent slider values, and length-constrained layouts. It checks the same inset in every feasible result, fit at the icon floor, an accessory-only row, empty geometry when there is no content, and host wiring for every content and divider slot.
- In a dedicated graphical VM, measure the shipping icon plate and card relative to the Dock surface at rest, within **1 logical pixel** of the target on both long edges. Cover bottom, left and right positions, floating and taskbar styles, compact and relaxed distribution, and both carousel modes. Check square artwork, running indicators and badges, rounded ends, integrated tray row transitions, and at least one fractional output scale.
- Change the height live and check that focusing an app keeps neighbors stationary. Verify click targets and hover magnification, then check that auto-hide and workspace reservations follow the actual surface dimensions. [Dock test organization](DockArchitecture.md#test-organization)

---

## 统一 Dock 内容边距

**状态**　已实施。`AdaptiveMath.mjs` 联合求解外壳厚度与统一内容区，图标、卡片、附属区和分隔线槽位宿主都绑定到该内容区，图稿填满内容区，运行标记改画在靠屏幕一侧的边距带内。`tests/dock/policy.test.mjs` 已覆盖第一条验收及宿主接线。下表为改动前的布局，仅用于对照；图形 VM 实测仍待完成。macOS 对照见 [macOS 图标几何](MacDockIconGeometry.zh-CN.md)。

### 原有布局

设置中的 40–100 是 Dock 的目标厚度，单位为逻辑像素。自适应布局根据可用长度选择图标尺寸 `S`，再算出实际厚度 `H`。图标居中，激活底板的厚度为 `S + 2G`，其中 `G` 随图标尺寸变化。横向和侧边信息卡片则都取 `1.2 × S`。内容行的两端留白也随 `S` 缩放。因此，同一个 Dock 内，图标、激活底板和卡片与边缘的距离各不相同。 [设置](../apps/settings/pages/DockSettingsPage.qml) · [自适应布局](../shell/desktop/modules/dock/AdaptiveMath.mjs) · [图标](../shell/desktop/modules/dock/DockIcon.qml) · [横向卡片](../shell/desktop/modules/dock/DockInfoCarousel.qml) · [侧边卡片](../shell/desktop/modules/dock/DockSideInfoCarousel.qml)

以 macOS 预设、方形图标且 Dock 长度充足为例，改动前的公式给出如下距离，单位为逻辑像素。

| 目标厚度 | 实际厚度 | 图标图稿 | 激活底板 | 信息卡片 |
| ---: | ---: | ---: | ---: | ---: |
| 40 | 39 | 5.5 | 2.3 | 2.7 |
| 60 | 59 | 8.5 | 3.8 | 4.3 |
| 100 | 99 | 14.0 | 6.0 | 6.9 |

### 已实施方案

将静止状态下 **Dock 两条长直边到内容外框的距离**统一为 **6 个逻辑像素**。内容区厚度取 `H − 2 × 内边距`，图稿直接填满该内容区。运行标记画在靠屏幕一侧的 6 像素边距带内，位于内容区之外，显示或隐藏都不改变图稿。切换焦点时相邻项无需移位，图标也可以保留各自的原始比例。

分隔线槽位同样采用统一内容厚度。其可见细线继续按完整 Dock 高度的既有比例绘制，因此这里只对齐内容行框架，不改变分隔线的可见长度。

1. 在 `AdaptiveMath.mjs` 中同时计算厚度与长度。以设置值为候选厚度 `H` 的上限，内容区厚度取 `H − 2 × 内边距`。图稿填满该内容区，再用实际槽位、间距、分隔线、附属区预留长度和两端留白检查总长度。空间不足时一起降低厚度和图标尺寸，沿用现有图标下限及卡片显隐策略。布局渲染与求解器采用同一组尺寸和取整规则。若最小布局仍超过可用长度，明确标记容量不足，维持内边距并按现有紧凑布局策略处理。
2. 在 `DockContainer.qml` 中将内容区厚度和两端留白传给图标、轮播、分隔线和附属区宿主。侧边 Dock 在内容行旋转前使用同一套几何。两端各以 6 个逻辑像素为起点，只有外壳圆角需要避让时才增加，依据实际外轮廓检查首尾内容。直角任务栏可以直接使用直边留白，宽松布局额外分配的空间继续由布局处理。
3. 图稿填满内容区，不再为运行标记预留内部空间。运行标记画在靠屏幕一侧的 6 像素边距带内，限制在该边距带中，外缘贴外壳边缘；标记高于边距带时压住图稿底边，而不是缩小图稿。放大时抵消图标的缩放位移，使标记保持在边距带内。两个轮播直接使用统一内容区厚度，内圆角由外壳几何推导并限制在卡片尺寸内。组件继续通过现有宿主接口获取布局。
4. 集成状态区使用同一内容区预算，控件居中并保留托盘单元的最小尺寸，能容纳两行时才折为双行。求解前仍按单行预留长度，避免折行后的长度反过来触发厚度重算。悬停放大、启动弹跳和拖拽在静态布局完成后叠加。Dock 与屏幕边缘的外部间距继续由 `DockWindow.qml` 管理。 [容器](../shell/desktop/modules/dock/DockContainer.qml) · [状态区](../shell/desktop/modules/bar/BarStatusArea.qml) · [托盘](../shell/desktop/modules/bar/SysTray.qml) · [Dock 窗口](../shell/desktop/modules/dock/DockWindow.qml)

### 验收

- `tests/dock/policy.test.mjs` 已覆盖设置值 40、60、100、相邻档位及可用长度受限用例。检查所有可容纳内容的结果采用同一内边距，并覆盖图标缩到下限、只有附属区、完全空置以及所有内容和分隔线槽位的宿主接线。
- 在专用图形 VM 测量实际图标底板和卡片外框到两条长直边的距离，静止时与目标的误差均应在 **1 个逻辑像素**内。覆盖底部、左侧、右侧，浮动与任务栏样式，紧凑与宽松布局，轮播与展开模式。检查方形图稿、运行标记、徽标、圆角端头、集成托盘折行及至少一种分数缩放。
- 实时调整高度后，检查激活应用时相邻项位置稳定，点击区域与悬停放大仍可用，自动隐藏和工作区预留随实际外壳尺寸更新。 [Dock 测试组织](DockArchitecture.md#test-organization)
