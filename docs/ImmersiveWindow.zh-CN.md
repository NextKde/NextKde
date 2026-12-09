# 沉浸式窗口（标题栏 / 顶栏取色）

窗口的无边框感来自一条链路：**KWin 在合成器里采样窗口自己的客户区顶端像素**，
把同一份调色板同时交给服务端装饰和顶栏。全程不截屏、不读屏幕后缓冲，也不改全局配色。

## 开关

设置 → **窗口和动画** → **沉浸式窗口**：

| 选项 | 配置键 | 默认 | 作用 |
| --- | --- | --- | --- |
| 标题栏跟随窗口内容取色 | `contentAdaptiveTitlebar` | 关 | KOS 装饰用窗口顶端像素画标题栏，横向连续、纵向柔和高光，标题文字按 WCAG 对比度切黑/白 |
| 顶栏跟随最大化窗口 | `contentAdaptivePanel` | 关 | 活动、完全最大化、非全屏的窗口给顶栏上色，其余状态保持主题 |
| 采样精度 | `adaptivePanelSegments` | 320 | 横向段数，16–320 |
| 采样帧率 | `adaptivePanelFps` | 60 | 采集帧率，1–60 |

配置写在 `~/.config/kos/window-integration.json`（与 `originalDecoration` 等键共存，
手改时不要删别的键）。设置里改完即时写盘；合成器通过文件监视重载，
`reconfigureEffect kos_bridge` 只是收不到监视事件时的兜底。

**KWin 插件与装饰是插件二进制：重新编译后必须注销重登，不能热加载。**

## 链路

```
窗口像素 ─▶ kos_bridge effect
              ├─ TitlebarBlend（采样调度 + 离屏 FBO）
              ├─ ContentColors（条带 → 段色，纯函数）
              └─ TitlebarPixelReadback（PBO 异步回读）
        ┌──────┴───────────────┐
        ▼                      ▼
 装饰动态属性              会话 D-Bus
 `_kos_titlebar_content_colors`   org.kos.TitlebarBlend
                                    ├ snapshot()        （只读，供按需查询）
                                    └ paletteChanged()  （调色板变化时推送）
                                         │
                                    kos-platform（转发）
                                         │  JSONL 事件 titlebar.palette
                                         ▼
                                      KOS Bar（渐变底 + 对比色墨）
```

- 采样在特效的 **screen pass** 里做，不在被采样窗口自己的 `drawWindow` 里：把特效链嵌进
  窗口绘制会让合成器的 framebuffer 栈停在离屏目标上，窗口随之丢失（也表现为红绿灯闪烁）。
- 装饰消费者走 QObject 动态属性，没有 IPC。
- 顶栏消费者走 D-Bus → platform 守护 → Shell 的 JSONL 套接字：Quickshell 没有通用
  D-Bus 客户端，所以由 platform 转发；Bar 不轮询，静态窗口不产生任何事件。
- `screen` 字段是窗口所在输出名，**只有同屏的顶栏才采用**，多屏不会串色。

## 行为边界

- 顶栏只跟**完全最大化、非全屏、活动**窗口；平铺、半最大化、全屏一律 `available:false`。
- 不可用（无窗口 / 选项关闭 / 内容半透明）时立即推送 `{"available":false}`，
  顶栏回落主题色，不会残留上一个窗口的颜色。
- 自绘标题栏的应用（CSD，如 Chrome）不受标题栏取色影响。
- 取色来自窗口自身内容顶端，不是「顶栏下方屏幕上实际显示的画面」——这是不截屏的代价。

## 资源边界

- 每窗口一个 2048×4 纹理 + PBO + 两个 CPU 缓冲 ≈ 128 KiB；上限 64 窗口。
- 同一窗口同一时刻只有一个未完成回读，500 ms 超时丢弃。
- 最小化 / 切桌面 / 关窗 / 重载配置 / 特效析构 → 立即释放。
- 条带之外不重绘；被完全遮挡的窗口最多保留一个待处理请求。
- 顶栏把 320 段降采样到 ≤96 段再上 Canvas（配图光边不会变成噪声），
  Canvas 只在调色板变化时重绘。

## 验证

```sh
# 采样帧率（分钟级，只看 sampleSerial 增量 ÷ 墙钟）
python3 tools/check-adaptive-panel-rate.py --seconds 15
python3 tools/check-adaptive-panel-rate.py --seconds 15 --titlebar

# 调色板契约
qdbus6 org.kos.TitlebarBlend /org/kos/TitlebarBlend org.kos.TitlebarBlend.snapshot
```

- 段色归约单测：`contentcolors_test`（`KOS_BRIDGE_BUILD_TESTS=ON`）
- 设置后端单测：`kos-window-settings-test`（含范围截断、锁冲突、持久化）
- 手动：最大化一个不透明窗口 → 顶栏变色、标题栏与内容无缝；还原 → 立即回落主题

## 回退

- 只关顶栏：设置里关「顶栏跟随最大化窗口」（或 `"contentAdaptivePanel": false`）。
- 同时关标题栏：关「标题栏跟随窗口内容取色」。
- 降低开销：采样精度 32、采样帧率 20。
- 插件被旧版本覆盖时，`snapshot` 直接返回 `available:false`，顶栏与装饰自动回退，
  不需要额外清理。
