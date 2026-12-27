# Window appearance: implementation and VM review

[简体中文](WindowAppearance.zh-CN.md)

For AI contributors. Current code lives in `kwin/kos-bridge/windowappearance/`,
`kwin/kos-decoration/`, `kwin/glass/` and `shell/native/surface-shape/`.
Use [Development](Development.md) for VM-only builds and installation; native plugin changes
require logout/login or reboot. This page replaces historical implementation proposals and audits.

## Window ownership and fallback

Bridge continuous corners use KWin `OffscreenEffect` to cache the **window's own content** and
clip the complete SSD/CSD frame. The continuous superellipse exponent is `2 + 2 * smoothness`;
this is not a claim to reproduce Apple's private curve. Continuous clipping, inward outline,
optional frame and contact/diffuse shadow share the contour. Do not additionally draw the native
arc outline/shadow over it. `arc` / zero smoothness use native outlines and decoration/image shadows.
Already painted client corners/shadows cannot be reconstructed; handle application exceptions.

Glass runs before Dock/Stage animation and Bridge in the effect chain (20 → 50 → 100).
Animation captures the clipped source; Bridge must not cache its own later animation output or
background blur. Continuous windows need translucent occlusion semantics so background behind
clipped corners is painted. Removing that flag to improve performance can produce black corners.
Glass must use the actual visual contour rather than reapply an old circular input radius.
Because that flag also disables KWin's own occlusion culling, Bridge skips capture, tint,
buttons and draw for a continuous window only when opaque continuous windows above it cover
everything it could paint (expandedGeometry clipped to the output). Coverage uses the upper
clients' opaque regions minus whole corner squares, so it is conservative; two windows with
the same frame and the same contour (stacked maximized/fullscreen) count as exact coverage
because no shadow reaches the screen. Transformed windows, dock morphs and active fullscreen
effects keep the normal path.
Stationary captures contain client content and decoration only; the panel and its tint are
drawn as an overlay after the clipped window, so hover, menu and tint changes repaint the
panel instead of invalidating the whole-window source. Animated (morph) captures include the
panel because the deformation moves it with the window.

Mime's Windows clients retain their own appearance. `kwin/common/windoweffectpolicy.h` identifies
`mime` and `mime.<nonempty app ID>` case-insensitively, including whitespace-separated X11 window-class
fields. Bridge adds no corners, outline, frame or shadow to these windows. A late app-ID update restores
any previously applied KOS appearance and releases continuous clipping. Glass creates no blur cache and
applies no blur, liquid material or surface reveal transform. This hard exclusion precedes explicit blur
requests, forced blur and class-list settings; other applications retain the KDE blur contract.
AutoCAD, Quark and other guest applications therefore need no individual rules, and unrelated identifiers
such as `mimetype-editor` do not match. This does not remove client-owned transparent margins, shadows or
corners, or disable Dock/Stage window animations. `kos-window.effect-policy` checks identity boundaries;
Bridge's `appearance_lifecycle_test` checks per-window restoration and re-entry. Final application appearance
still requires a VM comparison with the new plugins after logout/login, not just offline policy tests.

The continuous cache has a 256 MiB budget and GPU texture-size checks. Shader/resource/geometry/
budget failure falls back to native arcs with a diagnostic. Reconsider rejection after relevant
geometry/scale/config/budget changes; do not oscillate allocation every frame. Release references on
window removal/disable. Native shadow atlas caching uses a 32 MiB LRU; active references and other
GPU resources are outside that limit. Neither limit is total compositor VRAM usage.

Slide clips continuous windows to outputs touched by their frame. Shader fallback bypasses this guard;
check shader errors before changing the clipping geometry. GLSL 1.40 / GLES 3.00 provide `fwidth` natively;
let KWin generate shader headers without adding a derivatives extension.

Overview and Present Windows thumbnails render scene items directly, bypassing Bridge's draw hook.
While either effect is active, Bridge releases continuous captures and restores native arcs before
thumbnail capture, including previously hidden continuous windows. Normal painting resumes continuous
corners after the effect exits; Slide keeps its output clipping.

Glass owns `overviewpreview.cpp`: from the same `WorkspaceScene::preFrameRender`
hook used by native window thumbnails, it composes Desktop surfaces and Quickshell
Docks in stacking order into one GPU framebuffer per output. It renders bounded
Glass against the captured wallpaper before the client content. Applications are
excluded and keep KWin's own layout and z order. A Qt Quick texture provider feeds
native desktop background consumers, including grid/bar previews, so wallpaper, widgets and
Dock scale together. Redirect native ShadowedTexture/FastBlur `source` properties
to the composed texture provider: those effects sample a provider directly, so a
child overlay beneath the original background does not replace their input.
Publish texture revisions before Qt Quick synchronization even when the source
item is invisible. Restore original consumer sources before releasing providers.
Project redundant panel thumbnails only on outputs with connected consumers;
log missing consumer connections and retain native rendering on failure.
Redundant panel thumbnail items temporarily use a transparent
visual parent, preserving their native QML opacity bindings. Client visibility,
focus and desktop membership are untouched.

Share textures using Qt's native OpenGL import and GPU fences, without CPU readback.
Desktop/panel damage, geometry, opacity and shape changes invalidate capture;
unchanged frames reuse the last texture. Preview RGBA8 buffers have a 128 MiB total
admission limit across outputs (Glass scratch buffers and native thumbnails are
additional). Allocation/render failure retains native previews for that activation;
software Qt Quick also falls back. Restore thumbnail visual parents and remove preview
items on exit, lock and effect teardown. Release the isolated Glass capture cache
on exit. VM acceptance must cover enter/exit and gesture cancellation, repeated
activation, multi-output changes, moving widget content and actual material continuity.
`kos-glass.overview-panel-projection` checks native opacity binding continuity,
typed/variant texture source redirection, preservation of newer native sources,
repeated projection, restoration and item/effect teardown with real Qt Quick items.

## Configuration

`~/.config/kos/window-appearance.json` uses schema 2; the parser accepts schema 1 migration.
Use `window-appearance.example.json` in the source directory as a field reference. Preserve user
rules and merge fields, not a complete example over an existing file. Invalid config retains the
last valid state. App matching uses window class then desktop/resource identifiers, never title guessing.

Preserve physical versus logical outline-width semantics and schema-1 conversion. Gaussian shadow
values are sigma in logical pixels, not total extent; `offsetY` shifts the cast shadow downward by
that many logical pixels while the frame contour stays put. Focus transitions reserve enough cache margin
for both states; bounded repaint timers stop when idle. Fullscreen always disables KOS corners/outlines/shadows/controls to cover the output;
maximized behavior follows configuration. Restore normal appearance on leaving fullscreen.
Settings → Window appearance exposes **Square corners when maximized** below Corner radius.
It writes `defaults.states.maximized` as `square` when enabled and `inherit` when disabled,
preserving the normal-window radius and other appearance settings. Existing configurations
keep their current behavior; fullscreen remains square regardless of this switch.
**Window shadow** offers four levels in `defaults.shadow`. Off writes `enabled: false`. Subtle and Strong
write `strength`, `activeBlur` and `inactiveBlur` (0.30/14/10 and 0.75/30/22); Medium removes these keys
and so uses the built-in values (0.50/22/16). Other shadow fields are kept. Hand-written values show
as **Custom** next to the level closest in strength.
Clipping does not implement content-protection padding. Settings exposes selected appearance
controls; the parser/example remains the reference for detailed rules. Palette-derived appearance and explicit per-app overrides do not
sample wallpaper or recover content already removed by the client.

## Independent window-button cover

Settings → Window appearance → **Resize button background separately** writes the global
`independentButtonBackground` boolean in `~/.config/kos/window-buttons.json`
(default false). Fallback CSD overlays then use 14 logical-pixel circles and
14 logical-pixel gaps, matching Settings, Calendar, Weather and native KOS
controls. Application overrides and saved adjustments cannot change this size.
The shared application control defaults use the same diameter and pitch.
Native/cooperative controls retain their input/layout ownership and receive no
additional cover.

Right-click a fallback overlay to adjust it. Drag each edge to grow/shrink its
background independently; buttons stay at their existing positions. Plain and
Shift+wheel cannot resize buttons or spacing while enabled; Ctrl+wheel changes
all four cover margins. Moving/nudging moves the cover and buttons together.
The existing title-bar tint policy supplies the opaque background. Pointer
interception expands with the cover and remains clipped to its window, as does
painting. The independent cover uses a 4 px corner radius to cover the original
controls near its corners.

The per-application adjustment file stores four bounded `geometry.coverage`
margins (`left`, `top`, `right`, `bottom`, 0–200 logical px). Its original button
size/spacing and padding are preserved; disabling the switch ignores the margins
and restores that layout. Re-enabling restores the saved cover. Configuration
reload cancels an unfinished adjustment so a draft cannot retain the old mode.

CI checks geometry anchoring, disabled size/spacing gestures, global precedence,
coverage round-trips, restoration, atomic settings updates and the real Settings
switch. VM graphical acceptance must additionally check native hover/tooltips,
background color matching, overlap/resize and mixed output scales.

Fallback button-cover tint refreshes use two consistent valid samples at least
32 ms apart, a four-attempt 32 ms warm-up, and a 125 ms steady active cadence.
Focus changes refresh both active/inactive titlebars; client damage requests
bounded inactive refreshes without discarding newer damage during a GPU transfer.
Expanded covers are excluded in full while sampling rows remain on the controls.
The preferred strip stays within 32 device pixels of the cover seam to reduce
contamination from adjacent filled toolbar widgets; unavailable local
pixels fall back to a strip of up to 160 pixels at the opposite titlebar end.
Keep validated RGB on failed reads, reject incomplete targets, and initialize
transfer storage transparently so failed/uninitialized reads cannot create black
blocks. Real black remains a valid color after confirmation. The configured
intervals are not measured presentation latency; VM acceptance must exercise
focus, theme changes, resizing, covered windows and real GL drivers.

## Surface-shape protocol

`kos-surface-shape-v1.xml` defines versioned capability negotiation. Preserve interface/opcode order.
Versions 1–7 apply their established immediate behavior; v8 latches pending shape state via manager
commit at the next `wl_surface.commit`. v9 appends a per-shape pointer-effect mask
(`set_pointer_effects`: hover light, lens parallax, click ripple) that latches the same way; clients
that never send it keep every effect enabled, and clients below v9 must not send it. Renderers read
committed state only. Test atomic batches and old clients. Explicit v8 geometry owns the surface even
when empty/hidden; do not fall back to whole-window blur for an intentionally empty declaration.
Ordinary undeclared windows keep legacy blur.

Rounded-rectangle shapes carry geometry, visual rounding, scrim, continuous blur sigma, material
opacity and reveal/capture parameters. Tint opacity is independent of background blur; material opacity fades the complete finish.
Use explicit shape metadata, not layer-shell namespace heuristics. This contract does not promise
arbitrary rotated paths or per-shape versions of every global Glass optical setting. v8 already
supports explicit liquid/frosted profiles and independent tint; do not label those as future work. Extend existing
negotiated protocol capabilities rather than inventing a second Shell/compositor transport.

## Costs and verification

A small window damage can dirty a full offscreen window texture. Scrolling/video/resizing therefore
cost more than a static cached frame. Bridge, Dock and Stage can hold independent textures.
Shadow occlusion work may be quadratic in window count. Invalidate caches for geometry, output scale,
decoration and rules; do not free an animation source while a visible animation still references it.
Do not claim percentage improvements, leak freedom, HDR compatibility or GPU budgets without measurement.

In the VM, retain evidence for SSD and CSD, arc/continuous, light/dark and app overrides, focus/stacking,
maximized/fullscreen, move/resize, minimize/restore/close, reversal during animation and multi-output
workspace transitions. Inspect clipped corners for black fill, double outlines, stale frames, input
geometry drift and detached shadows. Test mixed scaling and state/config reloads where available.
Run bridge offline tests, actual Wayland readback and GPU readback separately, declaring skipped contexts.
Use static, scroll and video workloads at several window counts for performance review. Keep live
compositor coverage distinct from the three SDK build jobs; see [Releasing](Releasing.md).
