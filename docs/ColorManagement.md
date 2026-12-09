# Colour management for effect drawing

Owner: `kwin/common/colormanagement.h`, shared by `kos-bridge`, `glass` and
`kwin-effects-stageanim`. This page describes the current contract, the source
entry points and the manual verification; it is not a work log.

## Why this exists

KWin renders the desktop into a `RenderTarget` whose `ColorDescription` carries
the output's brightness (screen dimming), night light, ICC and HDR state. Its
item renderer converts every item into that space. A custom effect shader does
not: opting in requires `ShaderTrait::TransformColorspace` plus the
source/destination uniforms, and forgetting them is silent. Issue #482 (traffic
lights, glass highlights and Stage cards ignoring dimming) is one symptom of
that gap.

The failure is also easy to introduce in the other direction. An effect that
copies the screen with `GLFramebuffer::blitFromRenderTarget()` gets pixels
already in the target's space. Converting that copy again dims it twice. Glass
and the titlebar gutter probe both read such copies.

## Contract

All effect-owned drawing goes through `kwin/common/colormanagement.h`:

1. **Every draw names its source space.**
   - `KOS::Color::sRGB()` for pixels this project authored: panel images, card
     chrome, tint and highlight constants.
   - `KOS::Color::capturedFrom(target)` for verbatim copies of a render target.
   - Call `KOS::Color::bind(shader, source, destination)` or
     `bindTo(shader, source, target)` after binding the shader and before
     drawing.
2. **The destination is always the `RenderTarget` being drawn into.** The
   helper reads its description at draw time, so a dimming or night-light
   change takes effect without reallocating anything.
3. **Every offscreen buffer declares what it contains.** Content rendered
   from sRGB resources uses `RenderTarget(fbo, ColorDescription::sRGB)`
   explicitly; a capture buffer records the description it was copied from.
   Never default-construct `RenderTarget(fbo)`.
4. **Convert at the boundaries, once.**
   - Effect-authored colour stays in sRGB until the final composite, which
     converts sRGB -> target once.
   - A raw screen copy is converted target -> sRGB once when it enters the
     effect's own pipeline (Glass capture, titlebar gutter probe); the final
     composite converts it back, so it round-trips instead of darkening.
   - A capture consumed by the CPU (the asynchronous titlebar pixel readback)
     uses `KOS::Color::toSrgb()` on the accepted sample. This is the CPU
     counterpart of `bind()`: one 3x3 conversion per accepted sample, on the
     readback cadence, with no extra GPU pass. It mirrors KWin's GLSL
     conversion except for tonemapping, which is not invertible; SDR and plain
     dimming round-trip exactly, HDR sources are approximate.
5. **Custom shaders end with the colour pipeline.** A fragment shader that
   does not derive from KWin's `:/opengl/base.frag` must include
   `#include "colormanagement.glsl"` and pass its finished pixel through the
   conversion block documented in the header (`kosColor()` in the Glass and
   Stage shaders). The trait alone only defines macros; it does not inject the
   conversion into arbitrary sources.
   Create such a shader with `generateCustomShader()`/`generateShaderFromFile()`
   (the header's `shader()` and `shaderFromFile()` do this). KWin 6.6's
   `loadShaderFromCode()` does not expand includes at all, so a shader built
   that way compiles on 6.7+ and fails on 6.6 — silently disabling the effect
   path it guards.

## Where it is applied

| Path | Source space | Notes |
| --- | --- | --- |
| `kos-bridge/windowbuttons/buttonrenderer.cpp` | sRGB | Panel, lights, tile menu and adjust bar. Converted into the target at blit. |
| `kos-bridge/windowbuttons/titlebargputint.cpp` | capture -> sRGB | The gutter is blitted raw, then a stock base.frag pass converts it to sRGB before the histogram and panel modulation. |
| `kos-bridge/windowbuttons/titlebarmetrics.cpp` | capture -> sRGB (CPU) | Asynchronous titlebar readback and its fallback tint. The raw bytes drive the row profile; the accepted colour is converted with `toSrgb()` before it becomes panel modulation. |
| `glass/src/glass.cpp` | capture -> sRGB | `rawCaptureTexture` receives the verbatim blit; the `convert` pass normalizes damaged regions into `captureTexture`. The onscreen pass converts sRGB -> target. Blur passes stay inside sRGB. |
| `kwin-effects-stageanim/src/stageanim.cpp` | sRGB | Card content FBO is explicitly sRGB; live/card composite shaders convert to the target. |
| `kwin-effects-stageanim` software cursor | target (identity) | Matches the hardware cursor plane, which KWin does not dim. |

## Failure modes

- **Element ignores dimming / night light / HDR:** that draw never called
  `bind()` or its shader lacks the conversion block. Check with
  `KOS_COLOR_DEBUG=1`: each pass prints `kos-colors <site>: source <nits> ->
  target <nits>`. A pair that does not change while `dimming` does means the
  pass is not reading the target description.
- **Element is darker than its surroundings:** a capture was treated as sRGB
  (or converted twice). Use `capturedFrom(target)` for raw copies and convert
  them exactly once.
- **Blur or highlight banding after a colour change:** the offscreen buffer
  description does not match its contents; fix the `RenderTarget` constructor,
  not the shader.

## Verification

Automated tests are not used for this area. Verify on real hardware:

1. `kscreen-doctor output.<name>.dimming.30` then `.100`; the glass highlights,
   Stage cards and traffic lights must follow the desktop. `kscreen-doctor -o`
   names the output.
   Set `KOS_COLOR_DEBUG=1` in the session environment (for Plasma, a script in
   `~/.config/plasma-workspace/env/`); `systemctl --user set-environment` does
   not reach KWin.
2. Toggle Night Light; the glass backdrop must not double-tint and the
   highlights must be tinted once.
3. Apply an ICC profile; compare a glass surface with its surroundings.
4. With Stage closed and open, the traffic lights must stay consistent.

Known limit: HDR and wide-gamut behaviour is unverified on the SDR development
machines. The test VM cannot show glass correctly (no
`ext-background-effect-v1`), so glass verification is real-hardware only.

## Adding a new effect or offscreen pass

- Draw through `KOS::Color::shader()`, `shaderFromFile()` and `bind()`; do not
  call `ShaderManager::generateShaderFromFile()` directly.
- Construct `RenderTarget` with its description.
- If the pass reads the screen or another target, normalize at ingest and
  record the source description.
- If the CPU consumes a readback, convert the accepted sample with `toSrgb()`;
  do not add a GPU pass for a few hundred bytes.
- Add the shader's colour block and a `KOS_COLOR_DEBUG` trace site.
- Extend this page if a new exception (an element that must stay outside
  colour management, such as the software cursor) is introduced.
