# Effect 自绘的色彩管理

归属：`kwin/common/colormanagement.h`，由 `kos-bridge`、`glass`、`kwin-effects-stageanim`
共用。本页描述当前契约、源码入口和人工验证要求，不是工作日志。

## 为什么需要它

KWin 把桌面画进一个 `RenderTarget`，它的 `ColorDescription` 携带输出亮度（屏幕调暗）、
夜间色彩、ICC 和 HDR 状态；KWin 自己的 item renderer 会把每个 item 转换进去。自定义
effect shader 不会：必须显式加 `ShaderTrait::TransformColorspace` 并设置源/目标
uniform，漏掉时没有任何报错。#482（红绿灯、Glass 高光、Stage 卡片不跟调暗）就是这类
遗漏的一个症状。

反方向同样容易出错：用 `GLFramebuffer::blitFromRenderTarget()` 拷贝屏幕得到的像素已经在
目标空间里，再按 sRGB 转换一次就会二次调暗。Glass 的背景 capture 和标题栏 gutter 探针
都属于这种拷贝。

## 契约

所有 effect 自绘都走 `kwin/common/colormanagement.h`：

1. **每次绘制必须声明源空间。**
   - `KOS::Color::sRGB()`：项目自己产出的像素——面板图、卡片 chrome、tint 与高光常量。
   - `KOS::Color::capturedFrom(target)`：从 RenderTarget 原样拷贝出来的像素。
   - 绑定 shader 后、绘制前调用 `KOS::Color::bind(shader, source, destination)` 或
     `bindTo(shader, source, target)`。
2. **目标永远是当前 `RenderTarget`。** helper 在绘制时读取它的描述，dim/夜间色彩变化
   不需要重建任何资源。
3. **每个离屏缓冲声明自己装的是什么。** 由 sRGB 资源渲染的内容显式构造
   `RenderTarget(fbo, ColorDescription::sRGB)`；capture 缓冲记录它拷贝自哪个描述。
   禁止默认构造 `RenderTarget(fbo)`。
4. **只在边界转换一次。**
   - 项目自绘的颜色保持 sRGB，最终合成时 sRGB -> target 一次。
   - 屏幕原始拷贝进入项目管线时 target -> sRGB 一次（Glass capture、标题栏 gutter），
     最终合成再转回，形成往返，不会越画越暗。
   - 由 CPU 消费的 capture（标题栏异步像素回读）在采样被接受时用
     `KOS::Color::toSrgb()` 转换。它是 `bind()` 的 CPU 对应物：每个接受样本做一次
     3x3 转换，发生在回读节奏上，不增加 GPU pass。除色调映射外与 KWin 的 GLSL
     转换一致；色调映射不可逆，所以 SDR 与单纯调暗可精确往返，HDR 源是近似值。
5. **自定义 shader 必须以色彩管线收尾。** 不是从 KWin `:/opengl/base.frag` 派生的
   fragment，必须 `#include "colormanagement.glsl"`，并把最终像素交给头文件里记录的
   转换块（Glass/Stage 中的 `kosColor()`）。只加 trait 只会定义宏，不会把转换注入任意
   shader 源码。
   这类 shader 必须用 `generateCustomShader()`/`generateShaderFromFile()` 创建
   （头文件的 `shader()`、`shaderFromFile()` 已如此封装）。KWin 6.6 的
   `loadShaderFromCode()` 完全不展开 include，用它构建的 shader 在 6.7+ 能编译、
   在 6.6 会失败——而且往往只是静默关掉它所在的特效路径。

## 应用位置

| 路径 | 源空间 | 说明 |
| --- | --- | --- |
| `kos-bridge/windowbuttons/buttonrenderer.cpp` | sRGB | 面板、红绿灯、平铺菜单、调节条；blit 时转换到目标。 |
| `kos-bridge/windowbuttons/titlebargputint.cpp` | capture -> sRGB | gutter 先原样 blit，再用 stock base.frag pass 转成 sRGB，之后直方图与面板调制都在 sRGB。 |
| `kos-bridge/windowbuttons/titlebarmetrics.cpp` | capture -> sRGB（CPU） | 标题栏异步回读及其回退 tint。原始字节用于行剖面比较；被接受的取色在成为面板调制前经 `toSrgb()` 转换。 |
| `glass/src/glass.cpp` | capture -> sRGB | `rawCaptureTexture` 接收原样 blit；`convert` pass 把受损区域归一化进 `captureTexture`。onscreen pass 再 sRGB -> target。blur 链始终在 sRGB。 |
| `kwin-effects-stageanim/src/stageanim.cpp` | sRGB | 卡片内容 FBO 显式 sRGB；live/card 合成 shader 转换到目标。 |
| `kwin-effects-stageanim` 软件光标 | target（恒等） | 与 KWin 硬件光标平面一致，不参与调暗。 |

## 失败形态

- **某元素不跟调暗 / 夜间色彩 / HDR**：该绘制没有 `bind()`，或 shader 缺少转换块。
  用 `KOS_COLOR_DEBUG=1` 查看每个 pass 的 `kos-colors <site>: source <nits> -> target
  <nits>`；调暗变化时这一对不变，说明该 pass 没有读取目标描述。
- **某元素比周围更暗**：把 capture 当成了 sRGB（或转换了两次）。原始拷贝用
  `capturedFrom(target)`，并且只转换一次。
- **色彩变化后 blur/高光出现色带**：离屏缓冲描述与内容不匹配；改 `RenderTarget`
  构造参数，不要改 shader。

## 验证

本领域不使用自动化测试，一律真机人工验证：

1. `kscreen-doctor output.<name>.dimming.30`，再 `.100`；Glass 高光、Stage 卡片和红绿灯
   必须跟随桌面变化。输出名用 `kscreen-doctor -o` 查。
   `KOS_COLOR_DEBUG=1` 要放进会话环境（Plasma 用 `~/.config/plasma-workspace/env/`
   下的脚本）；`systemctl --user set-environment` 不会传给 KWin。
2. 开关夜间色彩：Glass 背景不得双重染色，高光只被染一次。
3. 应用 ICC profile：对比玻璃表面与周围桌面。
4. Stage 关闭与开启两种情况下，红绿灯表现一致。

已知限制：HDR / 广色域行为在 SDR 开发机上未验证；测试 VM 不支持
`ext-background-effect-v1`，Glass 观感必须真机确认。

## 新增 effect 或离屏 pass

- 通过 `KOS::Color::shader()`、`shaderFromFile()` 和 `bind()` 绘制，不要直接调用
  `ShaderManager::generateShaderFromFile()`。
- 构造 `RenderTarget` 时显式给描述。
- 如果 pass 读取屏幕或其他 target，先在摄取时归一化并记录源描述。
- 如果由 CPU 回读像素，用 `toSrgb()` 转换被接受的样本，不要为几百字节加一个 GPU pass。
- 给 shader 加色彩转换块，并加一个 `KOS_COLOR_DEBUG` trace 点。
- 如果引入新的例外（例如必须留在色彩管理之外的软件光标），同步更新本页。
