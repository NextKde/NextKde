# Local AI depth engine

`services/ai/` is a standalone C++ library. It depends on Qt Core,
OpenCV and ONNX Runtime, but has no dependency on Quickshell, Plasma, KDE or
QML. The optional `kos-ai-worker` process owns `DepthGenerator` and its ONNX
session, and runs purely offline against verified local model files.
`kos-platform` probes `kos-ai-worker` dynamically at runtime, starts it on the
first request, sends bounded JSONL messages over stdin/stdout, serializes
inference, and retires it after 15 idle seconds. A worker crash or timeout returns
an error for that request without stopping the platform daemon. On Linux, the
worker runs at lower CPU priority and is made a preferred OOM victim so core
desktop controls retain priority under system memory pressure.

The Settings app exposes an opt-in **空间壁纸视差** toggle. It is off by
default. `SpatialWallpaperService` requests assets only after the user enables
it, and when the selected wallpaper changes. It waits briefly for the path to
settle and retries temporary worker failures with a delay. `DepthManager`
requests generation through `qs.desktop.modules.platform`; the daemon returns
a local depth PNG, dimensions, cache status and model contract. The request can
take up to five minutes during the first model download or a large inference.

After depth generation, the worker optionally prepares a foreground matte, a
reconstructed background, and an inpainted background depth map under
`spatial-v4/`. Foreground matting uses a pinned local `birefnet-lite.onnx` model.
A depth island checks that the model selected the nearby subject; depth-guided
GrabCut fills small gaps near that subject. If model loading or inference fails,
the bounded GrabCut path remains available. Background occlusion behind the
subject is reconstructed by a pinned local `lama-inpaint.onnx` model (512x512).
The preparation contract is `birefnet-lama-raymarch-v22`; the model confidence
matte is kept soft at the contour and the background fill mask covers the
expected parallax travel. Mismatched cached metadata forces regeneration.
Preparation limits the longest dimension to 2560 pixels. The models run only in
`kos-ai-worker`. A rejected spatial result still returns the depth map and
leaves the normal wallpaper usable.

The foreground matting model is `birefnet-lite.onnx` (`1024x1024`, float32 NCHW
`[1,3,1024,1024]` input, `[1,1,1024,1024]` logit output). Its pinned SHA256 is
`5600024376f572a557870a5eb0afb1e5961636bef4e1e22132025467d0f03333`. The
background inpainting model is `lama-inpaint.onnx` (`512x512` RGB image and
binary mask inputs, pinned SHA256
`1faef5301d78db7dda502fe59966957ec4b79dd64e16f03ed96913c7a4eb68d6`). No Python
runtime is used at inference time.

When all layered assets load, `DepthWallpaperLayer` renders a restrained
zero-artifact two-layer shader (`layered_wallpaper.frag.qsb`, 5% crop zoom) with
a crisp hardware-bilinear foreground cutout over an opposing LaMa-inpainted
background plane, falling back to `depth_parallax.frag.qsb` when layered assets
are unavailable. The Qt Quick 3D mesh loader stays disabled
(`meshRenderer.active: false`). The shader paths recreate Plasma's
aspect-preserving center crop in texture coordinates because Qt does not pass an
Image's `fillMode` into a `ShaderEffect` sampler, and decode textures at the
output's physical pixel size.
For desktop widget foreground occlusion, the subject cutout is rendered in a
dedicated click-through Bottom-layer surface (`SpatialForegroundWindow.qml`)
mapped after `DeskCenterWindow`, ensuring the foreground composites above
KWin's LiquidGlass widget borders while staying below normal application
windows. Parallax motion is gated per screen to resume after 5 seconds on an
empty desktop (ignoring shell surfaces). Errors leave the normal wallpaper in
place.

The design draws on the foreground-color decontamination approach used in
[rembg](https://github.com/danielgatis/rembg/blob/main/rembg/bg.py) and
restrains camera parallax to prevent outline ringing or edge smearing against
single-image photographs.

## Pinned model

The pinned model is Depth Anything V2 Small / ViT-S from the
`fabio-sim/Depth-Anything-ONNX` `v2.0.0` release. The original Depth Anything V2
project links this ONNX implementation from its community-support section.
`tools/ai/kos-ai-agent.py` (managed from Settings → Apps & Services → Services)
downloads models from `NextKde/depthrelease` (or the configured `ai-services.json`
manifest) to `~/.cache/liquid-shell/models/`, verifies SHA256 before atomically
installing them, and records active hashes in `~/.local/state/kos/ai/models-manifest.json`.
Operations that write log output keep one file per operation under
`~/.local/state/kos/logs/ai/`, and `status.json` points to the current or most recent log for
the Settings log viewer. `kos-ai-worker` verifies local files offline against that manifest
and rejects a mismatched input signature.

The agent validates remote catalogs before caching them and again before use.
Only the bundled catalog assigns generated-cache directories to services.
Uninstall uses the local installation record, checks every deletion target
before cleanup, and preserves models still used by other services. A later
catalog update cannot change the list of files an uninstall removes.

| Property | Pinned value |
| --- | --- |
| Asset | `depth_anything_v2_vits_dynamic.onnx` |
| URL | `https://github.com/fabio-sim/Depth-Anything-ONNX/releases/download/v2.0.0/depth_anything_v2_vits_dynamic.onnx` |
| SHA256 | `46c4e8eeda3a27f34701831b6a2ec7753d7b38779b215acb5633424703deed8f` |
| Input | float32 NCHW `[1,3,H,W]`, H and W dynamic and divisible by 14 |
| Output | float32 `[1,H,W]` |
| Runtime provider | ONNX Runtime CPU |

The URL can move to a project-owned GitHub Release after the same model bytes
and license notices are published there; keep the checksum and model contract
unchanged for that byte-identical mirror. To change the model or export, add a
new model ID, checksum and contract version. Existing cache entries then stay
separate automatically.

## Image and output contract

1. Hash the original file bytes with SHA256. Decode 8-bit color through OpenCV;
   file extensions do not determine image format.
2. Convert BGR to RGB. Set scale to `max(518/width, 518/height)`, round each
   scaled dimension to a multiple of 14 with a minimum of 518, and resize using
   OpenCV cubic interpolation.
3. Convert to float32 `[0,1]`, normalize RGB with means
   `[0.485,0.456,0.406]` and standard deviations `[0.229,0.224,0.225]`, then
   form NCHW input.
4. Resize raw model output to original dimensions with cubic interpolation.
   Reject non-finite or constant output. Normalize each image to unsigned
   16-bit grayscale `[0,65535]` and write PNG atomically.
5. Cache under `$XDG_CACHE_HOME/liquid-shell/wallpapers/<key>/`, where key is
   SHA256 of source hash, model hash and contract version. Metadata records the
   model, contract, source hash, generation time and output dimensions.

Values are relative depth responses rather than distances; larger values
indicate stronger near-depth response for this model. The 16-bit depth map
remains cached independently of the renderer and is reused if the feature is
turned off and on again. Model segmentation improves the cutout but cannot
reconstruct every hidden part of a background; complex hair, grass, and large
occluded regions may still show artifacts during motion. The current scene
assets do not yet put widgets
behind foreground objects; widget occlusion needs a separate, verified mask
and compositing path.

## Build runtime

Core installation (`tools/kosctl install`) builds with `-DKOS_BUILD_SPATIAL=OFF`
and does not install OpenCV, ONNX Runtime, `kos-ai-worker`, or `Kos.Spatial3D`.
Instead, users install and manage the On-device AI Engine and model services in
**Settings → Apps & Services → Services**, which invokes `tools/ai/kos-ai-agent.py`
to probe system dependencies (`opencv4`, compiler/CMake, optional `Qt6Quick3D`),
fetch the pinned ONNX Runtime Linux x64 1.30.0 C++ SDK into `build-ai/deps`,
build `services/ai/standalone` locally against the host Qt and OpenCV libraries,
and deploy `kos-ai-worker`, `libonnxruntime.so*`, and optional `Kos/Spatial3D`.
Nix builds continue to use OpenCV and ONNX Runtime from `packaging/nix/kos-platform.nix`.

The ONNX Runtime archive is currently Linux x64. The `kos-ai` public API is
standard C++ and the model/runtime design allows platform-specific SDKs, but
Windows and macOS packaging have not been implemented or validated in this
project yet.

For AI contributors, model/cache contracts are defined in `services/ai/include/LiquidAI/` and
`services/ai/src/SpatialAssetGenerator.cpp`; update this reference with those changes. Build/protocol
coverage does not imply real model download or inference acceptance. All verification runs in VM/CI.

## ARM64 compatibility and memory use

On Linux ARM64 the platform checks the kernel's SVE capability before starting
the worker. Without SVE, it defaults OpenBLAS to `ARMV8` so library constructors
can run even when CPU identification selects an incompatible kernel. This
setting affects only the worker. Explicit environment settings take precedence.

On ARM64 Linux guests with at most 4 GiB of reported physical RAM, the worker
defaults to `KOS_AI_LOW_MEMORY=1` and one OpenBLAS thread. Depth inference uses
two ONNX threads without the CPU arena or memory patterns. It releases the
session before preparing layers. Depth masks and background extension replace
the separate segmentation and inpainting models, so edges may be less precise.
Images without an independent foreground can still use depth parallax.
Set `KOS_AI_LOW_MEMORY=0` in the platform service environment to opt out, or
set it to `1` to request this mode manually. Restart the platform service
after changing its environment. Rebuild both the platform and the AI worker
when upgrading from versions that predate these defaults.
