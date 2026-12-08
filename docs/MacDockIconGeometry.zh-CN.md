# macOS Dock 图标几何

[English](MacDockIconGeometry.md)

Apple 的“大小”控件控制的是 Dock 的**图块尺寸**（`tilesize`，16–128 的整数），Mac 使用手册也称之为“Dock 大小”。Apple 没有把该值记录为玻璃条的厚度，也没有公布图块如何映射到背景高度、边缘留白或运行点的直径。以下来源中唯一量化布局模型是 Plank 的模型，而 Plank 并未将其称为 macOS 的实测值。

## “大小”滑块控制什么

该滑块设置的是图块尺寸，而不是另行规定的横条高度。

- Apple 的 Dock 配置 schema 将 `tilesize` 称为“图块尺寸”，范围为 16–128。下一个键 `size-immutable`“锁定大小滑块”。[com.apple.dock.yaml](https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.dock.yaml)（payload `com.apple.dock`，自 macOS 10.7 起）。2019 年的 Configuration Profile Reference 使用相同措辞：“图块尺寸。值必须在 16 到 128 之间。”[Configuration Profile Reference (PDF)](https://developer.apple.com/business/documentation/Configuration-Profile-Reference.pdf)。
- Mac 使用手册的桌面与 Dock 表格将该控件标为“大小”，并写道“拖动滑块以更改 Dock 大小”。同一页面的“放大”行才写着“放大图标”。[更改桌面与 Dock 设置](https://support.apple.com/guide/mac-help/change-desktop-dock-settings-mchlp1119/mac)。拖动 Dock 分隔条也被同样描述为“调整 Dock 大小”。[使用 Dock](https://support.apple.com/guide/mac-help/open-apps-from-the-dock-mh35859/mac)。
- 辅助功能指南将同一个大小滑块放在放大图标下，并说明放大小滑块会让“Dock 中的图标变大”。[增大字体与图标](https://support.apple.com/guide/mac-help/increase-font-size-and-icons-mchld786f2cd/mac)。

Apple 从未说该滑块是磨砂条的高度。面向用户的说法是“Dock 大小”；它锁定的偏好项是“图块尺寸”。schema 没有说明单位（点还是像素），也没有给出默认值。

`magnification`（“若为 `true`，启用放大”）和 `largesize`（“最大放大尺寸”，同样是 16–128）是独立键。`magsize-immutable` 锁定放大小滑块，而不是大小滑块。`orientation` 为 `bottom`、`left` 或 `right`。`mineffect` 表示“最小化效果”，取 `genie` 或 `scale`——这是窗口最小化动画，不是运行应用的标记。均来自同一个 YAML 文件。

## 外壳高度与图块

Apple 未规定。

当前应用图标的人机界面指南（Human Interface Guidelines）将 macOS 图标描述为 1024×1024 px 的方形，由系统遮罩成圆角矩形并缩小。指南没有说明 Dock 如何缩放该图块，也没有说明 Dock 背景相对于它有多高。[应用图标](https://developer.apple.com/design/human-interface-guidelines/app-icons)。[Dock 菜单](https://developer.apple.com/design/human-interface-guidelines/dock-menus)只涵盖菜单内容。

Plank（提交 `396b871`）根据图标尺寸加主题留白计算自己的外壳。这是 Plank 的渲染器，不是有出处可引的 macOS 实测。在 `lib/PositionManager.vala` 中，`update_caches` 按 `IconSize / 10` 缩放主题度量：

```vala
var scaled_icon_size = IconSize / 10.0;
IconShadowSize = (int) Math.ceil (theme.IconShadowSize * scaled_icon_size);
IndicatorSize  = (int) (theme.IndicatorSize * scaled_icon_size);
HorizPadding   = (int) (theme.HorizPadding  * scaled_icon_size);
TopPadding     = (int) (theme.TopPadding    * scaled_icon_size);
BottomPadding  = (int) (theme.BottomPadding * scaled_icon_size);
ItemPadding    = (int) (theme.ItemPadding   * scaled_icon_size);
```

`update_dimensions` 接着将背景厚度设为 `IconSize + top_offset + bottom_offset`，其中 `top_offset = theme.get_top_offset() + TopPadding`，`bottom_offset = theme.get_bottom_offset() + BottomPadding`。`ZoomIconSize` 不在该求和中。`lib/Drawing/Theme.vala` 中，`get_top_offset()` 为 `2 * LineWidth`；只有 `BottomRoundness > 0` 时 `get_bottom_offset()` 才为 `2 * LineWidth`，否则为 0。`LineWidth` 默认值为 1。

主题说明称这些留白是“IconSize 的十分之一个百分点”（`lib/Drawing/DockTheme.vala`）。代码却乘以 `IconSize / 10`，即图标的十分之一，而不是百分之零点一。`DockTheme.reset_properties` 中的默认值同样写在 `data/themes/Default/dock.theme`：

| 键 | 默认值 | 按 `/10` 代码，在图标尺寸 S 下的像素值 |
| --- | ---: | --- |
| `HorizPadding` | 0 | 0 |
| `TopPadding` | −11 | 约 −1.1 S |
| `BottomPadding` | 2.5 | 约 0.25 S |
| `ItemPadding` | 2.5 | 约 0.25 S |
| `IndicatorSize` | 5 | 约 0.5 S（发光表面，见下文） |
| `IconShadowSize` | 1 | 约 0.1 S，向上取整 |

负的 `TopPadding` 使 Default 背景变成一块矮搁板，并让图标从上方伸出。`update_dimensions` 会扩大窗口以覆盖这部分溢出（`if (top_offset < 0) height -= top_offset`），但让 `DockBackgroundHeight` 保持为 `max(0, IconSize + top_offset + bottom_offset)`。捆绑的 Matte 主题把垂直留白翻为正值（`data/themes/Matte/dock.theme` 中为 `TopPadding=1.5`、`BottomPadding=2`、`HorizPadding=1`、`IconShadowSize=0`），使图标位于横条内部。这仍是 Plank 主题，不是 macOS 实测值。

`HideManager`（`lib/HideManager.vala`）只决定何时隐藏。其类注释为“Handles checking if a dock should hide or not.”。它没有图块或留白公式。压力阈值为常量 `60.0`，注释是“FIXME Use an IconSize-based value?”。

## 运行指示点

Apple 当前使用手册：“应用打开时，在 Dock 中其图标下方显示一个小圆点。”同一设置页与大小滑块相同。MacBook Air 指南说“打开的应用在 Dock 下方有一个黑点。”[Are you new to Mac?](https://support.apple.com/guide/macbook-air/are-you-new-to-mac-apd1f14ec646/mac)。schema 键 `show-process-indicators` 为：“若为 true，显示进程指示器。”没有直径、间距，也没有说明该点会缩小图块。

这些 Apple 页面没有描述更早的下划线或短横标记。`mineffect` 是最小化动画，不是该标记。

Plank 绘制独立指示器，而不是缩小 `IconSize`。`DockTheme.create_indicator` 构建一个边长为 `IndicatorSize`（缩放后的值）的方形表面，并填充径向渐变：中心不透明，半径处 alpha 为 0。可见核心小于该表面；Plank 没有说明哪个色标对应 macOS 上的任何内容。`DockRenderer.draw_indicator_state` 将其放在项缓冲区的屏幕边缘一侧——底部 Dock 的下边、左侧 Dock 的左边、右侧 Dock 的右边——内缩 `2 * get_bottom_offset()` 加上指示器表面的 1/24。若存在第二个标记，会沿 Dock 方向偏移 `IconSize / 16`。cDock 的变更日志说它可以“调整默认指示器大小”，并且自定义指示器曾画在图标后面（[cDock releases](https://github.com/w0lfschild/cDock/releases)）。这证明实际 Dock 的指示器是独立图层。cDock 没有公布默认尺寸。

## 留白是常量还是比例？

Apple 未说明。

在 Plank 中，上述每个内容留白都是 `IconSize` 的比例，再加上顶部的 `2 * LineWidth` 像素描边项（默认 2）；只有底部圆角时底部也加同样的描边项。末端留白（`HorizPadding`）与项间距（`ItemPadding`）使用相同比例。默认末端留白为 0。顶部与底部不相等：Default 是很大的负顶部和正底部；Matte 顶部为 1.5、底部为 2，均使用相同的主题单位。

## 放大

Apple 将其视为第二个尺寸，而不是对 `tilesize` 的改动。`largesize` 是“最大放大尺寸”。用户指南：“将指针移到图标上时放大图标。拖动滑块选择放大尺寸。”Apple 没有说明悬停是改变静止图块、增大横条，还是只变换图标。

Plank 的静止图标和背景高度公式仍以 `IconSize` 为基础。启用缩放时，`ZoomIconSize = round(IconSize * ZoomPercent)`，其中 `ZoomPercent` 为偏好值除以 100（`PositionManager.update_caches`）。指针位于 Dock 上时，`update_draw_values` 按 `1 - offset²` 衰减缩放每个图标，并移动相邻中心使其展开。背景**宽度**由第一个和最后一个缩放后中心重建；背景**高度**保持为 `DockBackgroundHeight`。因此，在 Plank 中放大不是固定槽位：静止尺寸不变，但相邻项会移动，横条不会变厚。

## 侧边 Dock 与底部 Dock

Apple：Dock 可位于左、底或右边缘（`orientation`；使用手册“Dock 在屏幕上的位置”）。关于指示器的句子总是说“下方”。它没有说明 Dock 在侧边时圆点应在哪里。

Plank 使用一套厚度公式并旋转它。`DockTheme.create_background` 先绘制底部形状，再为左侧 Dock 旋转 π/2、为右侧 Dock 旋转 −π/2。`PositionManager.update_dimensions` 对垂直 Dock 交换厚度和长度。指示器保持在该局部“底部”的屏幕边缘一侧，如 `draw_indicator_state` 中的坐标所示。比例相同；没有额外的侧边专用留白。

## 尚未确定的内容

- 从 `tilesize` 到玻璃高度、到图标上方间距、或到指示器一侧间距的任何 Apple 公式或比例。
- 运行圆点的直径或间距（点或像素），以及它占据图块内部空间，还是只占据图稿外部的留白。
- 该留白是固定的点数，还是图块的比例。未找到带有明确 OS 版本和明确像素测量方法的 macOS 实测截图。
- macOS 上的放大是保持固定槽位、推开相邻项，还是增大横条。只有 Plank 的行为被说明，而且并未归因于实测。
- 圆点在左侧或右侧 Dock 上的位置。
- `tilesize` 的单位（点还是像素）及其默认值。schema 两者都未给出。
- 圆点出现前运行标记（三角形、短横或下划线）的几何。当前使用手册或 Dock payload 中都没有。
- Dash to Dock（`micheleg/dash-to-dock`）与 Latte Dock（`KDE/latte-dock`）：没有找到记录 macOS 实测图块、留白或指示器常量的文件。Latte 的 README 描述其自己的抛物线缩放。Dash to Dock issue [#357](https://github.com/micheleg/dash-to-dock/issues/357) 请求将类似 macOS 的悬停缩放作为新行为。cDock 可以给真实 Dock 换主题，但也没有公布这些测量值。

## NextKde 对照

本节描述 NextKde，不是 macOS。

设置滑块是 Dock 外壳厚度，40–100 逻辑像素（`DockSettingsPage.qml` 用 `40 + position * 60` 映射滑块，并把该值作为 `baseHeight` 发送）。`AdaptiveMath.mjs` 将其作为厚度 `H`，然后在每条长边固定保留 6 的 `CONTENT_INSET`，因此内容厚度为 `H − 12`。图稿填满该内容厚度（`iconSizeForThickness`）；运行标记画在屏幕边缘侧的内边距带中，不占图稿空间。使用 macOS 预设时，`computeLayout` 在高度 60 时给出图稿 48，在高度 40 时给出 28。更改内边距之前，macOS 预设在首选厚度 60 时使用厚度 59，图稿周围直边留白约为 8.5 px，因此图稿约为 42（`docs/DockContentInsets.md`）。

与 Apple 实际规定的差异：Apple 的滑块是图块尺寸，横条高度未公布。NextKde 的滑块是横条，所以同一个数字含义不同：在 60 时图稿为 48，而 Apple 的 `tilesize` 60 会直接作为图稿本身。
