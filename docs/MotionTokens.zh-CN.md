# Shell 与共享控件的动效时长

普通界面过渡的时长和曲线统一定义在 [MotionTokens.qml](../shared/qml/foundation/MotionTokens.qml)。Shell 通过 [AppearanceTokens.motion](../shell/desktop/modules/common/AppearanceTokens.qml) 使用这些值。共享控件从 foundation 或宿主传入的 `motionPolicy` 取值，无需导入 Shell 模块。

## 选择时长和曲线

| 档位 | 毫秒 | 适用场景 |
| --- | ---: | --- |
| `instant` | 100 | 小面积按压反馈 |
| `fast` | 120 | 悬停、颜色变化、轻量显隐 |
| `base` | 160 | 普通弹窗和状态切换 |
| `slow` | 220 | 通知和大面积显隐 |
| `page` | 300 | 页面切换和大跨度展示 |

从档位读取 `duration`，例如 `motionPolicy.fast.duration`。`instant` 仍有过渡时间。需要立即完成时使用 `0`，保留控件原有的“减少动效”判断。

| 场景 | 属性 | 默认曲线 | Material 曲线 |
| --- | --- | --- | --- |
| 进入、操作反馈 | `enterCurve` | `OutCubic` | `OutQuart` |
| 离开 | `exitCurve` | `InCubic` | `InQuart` |
| 双向重排 | `settleCurve` | `InOutCubic` | `InOutQuart` |

`isMaterial` 决定曲线。Liquid 控件可通过 `LiquidStyle.motionFor(materialForm)` 选择策略。`settleCurve` 从策略对象直接读取。

## 兼容属性

- Shell 的 `fastDuration`、`normalDuration`、`slowDuration` 分别对应 `fast`、`slow`、`page`。`standardEasing` 对应 `enterCurve`。普通弹窗的 `popupOpenDuration` 和 `popupCloseDuration` 均取 `base`。
- [AppTheme](../shared/qml/foundation/AppTheme.qml) 的 `motionFast` 和 `motionNormal` 分别取 `fast` 和 `slow`。启用 `reduceMotion` 后两者均为 `0`。

## 独立计时的场景

- 弹窗、开关、分段控件和滑块的几何运动沿用弹簧参数。拖动滑块时位置应跟随指针，等待提交回执期间避免补间把滑块拉回旧值。颜色与透明度仍可用上表的档位。
- [上下文菜单](../shell/desktop/modules/common/ContextMenu.qml) 为快速切换单独设置 `springResponse` 为 `0.08`，打开和关闭分别为 45 和 35 毫秒，子页退出和进入分别为 20 和 30 毫秒。
- [首屏动画](StartupReveal.md) 有独立的预热与时长设置。循环周期、长按判定、通知超时和数据刷新间隔都由各功能管理。

## 人工核对

在两种曲线下快速反向开关菜单、连续切换开关、拖动并释放滑块。确认控件停在最后一次选择的位置，关闭后的弹窗不再拦截输入。开启“减少动效”后，检查跳过过渡时的焦点、最终位置和通知移除行为。Dock 悬停与放大的命中范围、玻璃合成效果需在实际桌面上观察。
