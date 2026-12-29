# Appearance architecture

[简体中文](AppearanceArchitecture.zh-CN.md)

For AI contributors. Read [project boundaries](ProjectArchitecture.md) and
[window rendering](WindowAppearance.md) before changing presentation or compositor code.
This is the current design, not a runtime acceptance report.

## Ownership and source entry points

| Owner | Contract |
| --- | --- |
| `shell/desktop/modules/common/AppearanceConfigService.qml` | Validated Shell appearance settings, migrations and snapshots |
| `AppearanceTokens.qml` in the same directory | Derived visual tokens, version 10; consumers use tokens rather than duplicate style branches |
| `IconAppearanceService.qml`, `BundledIcons.qml`, `BundledIcon.qml`, `SystemIconResolver.qml` | Icon mode/persistence, named bundled assets and the single provider-equivalent system-theme resolution boundary |
| `shell/desktop/modules/common/KWinEffectsService.qml`, `KWinEffectsProbe.mjs` | Shell-side material probing, fallback state and warning/notification policy; the pure-JS state machine is covered by `tests/kwin-effects/run.mjs` |
| `shell/desktop/DesktopEnvironment.qml` | `appearance-settings` IPC endpoint |
| `apps/settings/` | Separate process; edits through IPC, never imports Shell internals |
| `shared/qml/colorize/` | Pure-JS palette/HCT algorithms plus Shell-only Quickshell samplers |
| `shared/qml/controls/` and Shell common components | Reusable surfaces/controls that consume explicit theme inputs |

`AppearanceConfigService` owns Shell configuration; `AppearanceTokens` derives colors, geometry,
opacity and motion. Shell style (`windows12` / `macos` / `material`), widget style, glass preset
(`liquid` / `soft` / `frosted`), bar integration/layout/visibility and Dock configuration are
separate choices. Do not reset Dock pins, sizes or independent state when changing style.
Standalone app preferences remain separate; see [project context](../PROJECT_CONTEXT.md).

## Persistence and IPC

`Quickshell.stateDir/appearance/config.json` is currently written with schema **37**. Source
`_save()` and load migrations are authoritative for the full field set. Do not copy a partial
JSON example over a user's whole file. Keep old-version migration, per-preset optical values,
validation and range clamping. Unsupported style values must not become unvalidated runtime state.
Icon settings use separate `appearance/icon-appearance.json` (schema 1), including the one-time
legacy Dock migration. Saving is debounced through `JsonConfigStore` → platform `state.write`
→ `QSaveFile`, rather than a QML shell command.

Schema 37 adds `textScale` as a JSON number. Settings → Theme → Fonts offers 90%,
100% (reset), 110%, 125% and 150%. Only 0.9, 1, 1.1, 1.25 and 1.5 are valid.
Missing or malformed values load as 1. Invalid and redundant updates are ignored.
The Shell is the sole writer. Only a confirmed missing file starts a new profile.
An empty file, malformed JSON, a non-object or an unsupported schema blocks
migration, edits, saves and effect synchronization until a successful reload.
The Shell reports `profileLoaded` and returns unchanged values for rejected edits. Repair
the profile before restarting the Shell. The matching platform daemon also
rejects invalid UTF-8 for this read. A transport failure triggers bounded
retries. Reconnecting retries the read or schedules an unsaved snapshot.

Settings seeds its first frame from the same file, then requests
`appearance-settings.snapshot`. The response includes `textScaleReady`.
The selector is independent of the KDE font KCM. It stays disabled until a
capable Shell confirms readiness. An older Shell selects 100%. During a failed
request the last confirmed value stays visible. The bridge serializes scale
requests and retains just the newest pending choice. After a lost reply it
reads before replaying a change, with up to three retries at 0.5, 1 and 2 s.
Settings coalesces directory changes and reads the saved scale in the background.
Window activation refreshes scale and font names without resetting unrelated
previews, even after retries run out. The Shell submits the first
change immediately and coalesces subsequent choices for 350 ms. A reply from
`updateTextScale` confirms the in-memory value. Exiting abruptly can still
lose a pending write. Settings does not maintain a second preference file.

`TextScalePolicy.mjs` rounds logical design pixels once and bounds the result
to 1–512. Pass unscaled sizes to `AppTheme.px(base)` in Settings and shared
controls, or `AppearanceTokens.typography.px(base)` in the Shell. Match the
font used for measurement to the one used for drawing. Allow extra line space
with `extra(base)` or use content height. Keep KDE point sizes, application
density, output DPR, icon glyphs, type specimens and clock faces independent.
Widget packages receive `appearance.textScale` in live and preview contexts.
Use 1 with older hosts. Fixed cells can cap individual labels to fit their grid.
The gallery includes the normalized text scale in its preview key. A scale change
replaces the PNG in the same widget and size slot after rendering.
Keep synchronized Demo internals unchanged and use public font properties.

Schema 36 adds the optional startup-splash background: `splashBackgroundMode` (`solid`/`image`)
and `splashBackgroundImage` (an absolute local path). The login splash runs as its own Quickshell
instance before the desktop tree, so it reads these two fields directly from the same file and
renders the picture behind a 60% black scrim; a deleted or invalid file falls back to the solid
light/dark surface. The writer, the splash and Settings share
`shared/qml/foundation/SplashBackgroundPolicy.mjs`; remote URLs and resource paths are never
accepted. Quickshell rejects imports that traverse outside a shell root, so
`shell/splash/SplashBackgroundPolicy.mjs` is a symlink to that canonical file and deployment
materializes it beside the splash entry point.

Settings calls `appearance-settings` snapshot/update operations and receives a complete snapshot.
Check the endpoint when adding a setting; expose bounded values, preserve compatibility aliases
and handle unavailable Shell/platform services. Glass style changes apply the complete preset;
Material has its own blur policy. A glass-strength reset does not reset every user preference.

## Color and contrast invariants

Use `AppearanceTokens.isDarkTheme` and semantic content tokens, especially `content.glassInk`.
Do not pick foreground ink directly from the system dark-mode flag. When
`glassFollowsAppearanceMode` is false, dark glass can remain on a light desktop and still needs
light ink. Separate material fill opacity, scrim and background blur; zero tint/fill opacity does not
imply zero blur. Protocol material opacity fades the complete finish, including blur. See protocol ownership in [window appearance](WindowAppearance.md).

Material palettes are generated locally in `shared/qml/colorize/`: `monet` uses CAM16/HCT,
while `chinese` and `japanese` select traditional-color data with the shared contrast policy.
Keep sRGB byte rounding, HCT gamut handling and contrast regression tests together; do not replace
the algorithm with external `matugen` processes or approximate Lab conversion. Extract wallpaper
colors from the original image, not Plasma's black/white placeholder. Resolve Plasma's wallpaper
configuration through the current `plasmashellrc` ShellPackage, not a hardcoded old appletsrc.

The source colorize directory is not a compiled `Kos.Ui` module. Keep source aliases, `qmldir`,
resource deployment and relative imports working in both Shell and Settings. Portable app/shared
code must not import Quickshell-specific adapters. Material card surfaces/flower blur geometry
use shared components; do not scatter individual style checks throughout every control.

## Icons, geometry and motion

Register Shell-owned imagery by stable name in `BundledIcons`; render through `BundledIcon` or
its registry source. Do not depend on workstation absolute paths or font glyphs. Application
icons, media art and file thumbnails follow their own contracts. System-theme exceptions such as
the Dock trash icon resolve through `SystemIconResolver`, with centralized candidates and bundled fallback.

`SystemIconResolver.qml` is the only production QML boundary that calls Quickshell's icon-provider
lookups. It probes with `Quickshell.iconPath(name, true)` and returns that provider URL. This uses
the same `QIcon::fromTheme()` resolution as `image://icon`, including the current theme, its
`Inherits` chain and Qt's system fallback paths. Do not use `Quickshell.hasThemeIcon()` to decide
whether an icon can render. Its exact-name check can reject a name that the provider resolves.
`tests/icons/resolver-boundary.test.mjs` rejects `hasThemeIcon` anywhere in production QML and
rejects direct `iconPath` calls outside `SystemIconResolver.qml`.

Application icon selection is layered. A user override wins first. Declared bundled application
artwork and layered-theme mappings come next. Otherwise `AppPresentationService` asks
`SystemIconResolver` for the theme candidate, then uses the generic application icon and finally
the caller's placeholder. An unresolved bare theme name returns an empty source. Do not hand it to
`image://icon`, because that provider draws its missing-icon checkerboard instead of reporting
`Image.Error`.

Activity rows use the same resolution contract. `ActivityAppRows.usableIconSource()` accepts an
ordinary theme name only when the shared resolver can render it. A provider-wrapped absolute path
is kept only when its probe succeeds. Explicit URLs and Qt resource or data sources remain direct
sources. The only query parameter accepted on an `image://icon` URL is one non-empty `fallback`
whose primary or fallback name resolves. `path`, `size`, unknown or repeated parameters, empty
queries, malformed percent encoding and encoded scheme or path delimiters are rejected. A failed
bare absolute path becomes a `file://` source so `Image` can report a decode error. A failed
`image://icon` absolute-path wrapper becomes an empty source. This keeps both cases away from the
provider's missing-icon checkerboard.

`IconThemeReloadService` publishes a revision after the KDE icon theme changes.
`AppPresentationService` invalidates its resolved-source cache and `AppIcon` disables Qt Quick's
decoded-pixmap cache for the rest of the Shell session. Stable `image://icon` URL strings must not
reuse pixels from the old theme. A fresh Shell starts with that cache enabled.

The offscreen runtime fixture in `tests/icons/runtime-render/` covers current-theme lookup,
inherited themes, the `hicolor` fallback, absolute and explicit sources, missing and invalid
sources, and a production theme reload with exact PNG pixel checks. It proves provider behavior
and rendered output in an isolated Qt Quick process. It does not replace a real Plasma Wayland
session for installed Shell loading, live KDE theme notifications, GPU rendering or multi-display
behavior.

The login splash is the documented exception to the registry and token rules above: it runs before
the desktop tree and does not load `BundledIcons` or `AppearanceTokens`. It loads
`shell/splash/nextkde-logo.svg` and `shell/splash/nextkde-logo-dark.svg` directly and uses the
fixed light/dark inks in `shell/splash/shell.qml`. Keep the two SVGs in sync with the copies in
`apps/settings/icons` and `docs/images`.

Tray identity resolution lives in `modules/bar/TrayIdentity.mjs`: explicit tooltip/title
labels and app-specific IDs win over daemon fallback names keyed by a shared generated ID.
Two anonymous entries sharing an ID remain unresolved; topology changes invalidate cached
names and stale in-flight replies. Monochrome templates use exact app aliases, preserve live
attention/status artwork, and fall back to original artwork when a replacement cannot load.

On the standalone top bar, hold **Alt** and drag the date or time horizontally. Drop it
near the system menu to restore the original position, in the open space to place it
freely, or past the status icons to pin it at the far right. Release above or below
the bar to cancel. The clock snaps near the center. On narrow bars the date shortens
to leave room for the application menu's overflow button. Hover to see the full date.

`BarLayout.mjs` measures the space inside the bar margins. `SysTrayOrderService` saves
`clockPosition` in `bar/tray-order.json` (version 2) on drop. Zero places the clock
before the application menu, one places it after the status area, and intermediate
values locate its center as a fraction of the content width. Missing or invalid values
default to zero. The clock stays outside the tray order and collection. Integrating
the bar into the Dock preserves this preference and uses the Dock's own clock.

Use token geometry and motion values consistently across Dock, bar and widgets. Dock window-animation
targets use stable layout slot centers and static icon size in compositor-global coordinates;
hover magnification must not move a minimize target. Keep desktop file spacing in
[DesktopIcons](DesktopIcons.md). Material surfaces and continuous compositor corners have different
rendering owners; a visual style change must not duplicate clipping or shadows.

## Compositor glass fallback

`KWinEffectsService.qml` probes `kwin.effects.status` through `PlatformClient`. Only a
confirmed `glassLoaded=false` and `glassSupported=false` makes glass-form surfaces paint
a readable QML plate in `surface.panelFill` (an opacity floor of 72%, before the panel fade).
These flags cannot tell a missing plugin from an incompatible or otherwise unsupported one.
A supported but inactive effect keeps the configured appearance without a notification.

The probe confirms an unsupported reply, retries missing or malformed replies a bounded
number of times, and re-probes every 30 seconds while degraded. A later loaded or supported
status clears the fallback. The pure-JS state machine lives in `KWinEffectsProbe.mjs`;
`KWinEffectsService.qml` supplies the QML adapters. Each Shell session emits at most one
warning and submits at most one notification accepted by the daemon, pointing to
**Settings → Integration Status**.
Rebuild only for a verified ABI mismatch; the [recovery guide](GettingStarted.md#rebuilding-kwin-plugins-after-a-system-kwin-upgrade)
describes that case. The SDDM greeter runs before the Shell and does not get this fallback.

## Launcher motion and folder focus

`AppLauncherConfigService.qml` owns launcher-only animation settings in its version-6
configuration: `motion.style` (`"slide"` or `"spread"`, default `"slide"`). The
`"slide"` travel is a fixed 96 logical pixels; there is no distance or speed
option. Version-5 files with `motion.enabled`/`motion.speed`/`motion.distance`
migrate: enabled maps to `"slide"`, disabled to `"spread"`, and speed/travel are
dropped. Missing settings preserve these defaults for older files; invalid
persisted values emit a warning and retain the defaults. Invalid IPC updates
return an error without changing state. Settings reads and updates this object
through `applauncher-settings.snapshot` and `updateMotion(style)`, via
`SettingsBridge`.

`LauncherMotion.qml` supports two entrance styles. `"slide"` drives the whole card
upward from a positive Y offset when opening and downward when closing; the grid
layout and panel scale stay fixed and the native glass follows the translated
layout. `"spread"` keeps the panel stationary and uses the original tile spread
and glass fade. Close/reopen preserves the current spring position and velocity.
The window stays mapped through exit, and input waits for the entrance geometry,
fade and icon jobs; global Reduce motion snaps every channel to its target. Both
styles are exposed as a dropdown on the Launcher settings page. Geometry/reversal
and config validation are covered by the popup-motion fixture, channel lifetime by
interaction-controls, and Settings commit/refresh by the settings page contract
fixture.

`modules/applauncher/AppLauncherWindow.qml` blurs the root application page while a
folder is open, rather than painting a black dimming overlay. The folder page is
outside the filtered root-page subtree, keeping its icons, labels and input sharp.
A 220 ms transition drives the root-page `MultiEffect` (maximum blur radius 32)
and raises the glass backdrop sigma to at least 20. Stronger configured blur is
preserved; closing restores the ordinary blur binding without changing settings.
Material retains its existing compositor blur policy. The root-page layer is
released after the folder teardown and blur transition finish. The input-only
outside-click dismiss area and existing folder interactions remain in place.

## Shell text rendering

`common/ShellText.qml` uses platform-native rendering for stationary small text,
matching the bar's native labels. `GlassText`, context-menu rows, launcher labels
and Dock name tooltips share this policy. Notification/history, Control Center,
Quick Search, desktop widgets and Dock information popups inherit it through
`GlassText`. Font families, sizes, weights and system hinting preferences remain
owned by their existing callers/platform settings.

`ShellText` tracks its own and ancestor Item scale/rotation and requests
`QtRendering` while transformed. A host using a Scale/Rotation transform list
sets `scalableRendering` during motion. Launcher search and rename inputs follow
their motion wrappers. All three return to native rendering at rest.

The installed Shell service (systemd and NixOS) sets
`QML_DISABLE_DISTANCEFIELD=1` before Qt starts. Qt then uses native glyphs
even for `QtRendering` requests. This avoids filling per-window distance-field
atlases with new CJK glyphs during animation. Native bitmaps can soften briefly
during transforms. Small labels use a one-sided shadow where a full outline
would thicken strokes. This setting is scoped to the Shell service. A direct
development launch needs the same environment to reproduce that path.

`kos-shell.cjk-glyph-cache` renders changing text and input under Mesa OpenGL.
It requires distance-field activity in a control process and none under the
service configuration. It measures glyph generation, not physical GPU memory.

Context menus mask the full content during capsule reveal and for overflowing
lists, whose partially scrolled rows can cross the corners. Settled menus that
fit draw their inset rows directly into the window. `LiquidGlassPanel.maskContent: false`
keeps the QML body independently masked, so Material/fallback corners remain
shaped without rasterizing text into the same offscreen texture.

## Settings text rendering

Settings initializes the optional Plasma QML theme before setting the Qt Quick
process default to native rasterization. This keeps the theme's first-use
renderer selection from overriding Settings. `AppTheme.textRenderType(item)`
reads the host's default renderer. For a native default, it selects
distance-field rendering while the item or a visual ancestor has a non-identity
`scale` or `rotation`, or a transform list containing anything other than a
`Translate` or an identity `Scale`/`Rotation`.

At fractional device pixel ratios Qt builds native glyph caches with a scaled
transform, so FreeType disables hinting for those glyphs. Plasma therefore
selects distance-field rendering at fractional ratios to avoid distorted native
text (QTBUG-126577). Settings deliberately keeps native rendering and shifts
stationary text by less than one logical pixel onto the device grid: a
fractional translation after rasterization samples the glyph bitmap with a
linear filter and splits thin strokes. The tradeoff is that hinted native
glyphs are unavailable at fractional ratios. Scaled or rotated text is not
shifted: the local correction would no longer be a device-pixel move.

## Verification and review

Check all five text settings at 100%, 125% and 150% output scale, especially
2560×1600 on Wayland at 125%. Compare the default to the same baseline. Exercise
restart, disconnection, font-family changes, long labels and narrow forms in both
languages and themes. Include the system-font, widget and Settings test groups.

Run tests only in VM/CI per [Development](Development.md). Cover migrations, snapshot/IPC values,
light/dark/system themes, dark glass on a light desktop, all glass/material/color schemes,
bar/Dock integration, source/installed module paths, icon fallback and reduced motion.
Review fullscreen/maximized/mixed-scale window behavior separately in [WindowAppearance](WindowAppearance.md).
A passed offscreen token test is not proof of live blur, GPU cost or multi-display behavior.
For text changes, compare Chinese/Latin labels and inputs at 100%, 125%, 150%
and 200% output scales, including moving between outputs. Exercise menu reveal,
submenus/scrolling, launcher search/folders/edit/drag and open/close reversal;
check both settled text and moving text in glass and Material themes.

For the compositor glass fallback, run `node tests/kwin-effects/run.mjs` (registered as
`kos-shell.kwin-effects-probe`). In the VM, make the installed `glass.so` ABI unsupported, then
log in and confirm the readable plate, one warning and one notification. Rebuild/restore the
plugin, log back in and confirm glass returns. Also check that `glassEnabled=false` with a
supported plugin paints no fallback and raises no notification. The greeter is outside this check.

## System fonts

Settings → Theme → Fonts is a secondary page (route 14); the Theme row has only
its name and the shared right-chevron vector icon and follows the other Theme settings.
The existing toolbar is the only back/forward control, including for a direct
Fonts entry. Each font role is a clickable name/value row that opens its picker,
without a second per-row action button. Navigation history and the Theme sidebar selection
remain active on the secondary page. `FontSettingsPage.qml` receives an explicit
`FontSettings` backend and the existing appearance bridge.

`FontSettings` loads Plasma's `kcm_fonts` backend through `KF6::KCMUtilsQuick` in
the Settings QML engine, without launching System Settings. KCMUtils' host item is
initialized once, detached and hidden, to establish the preview-provider context.
The native NextKde form exposes general, fixed-width, small, toolbar, menu and
window-title fonts, family/style/size selection and previews, selective adjustment
of all fonts, anti-aliasing and its excluded size range, sub-pixel rendering,
hinting and forced font DPI where KDE exposes it (Plasma 6.6/6.7, X11 only).
Plasma 6.8 removed the public DPI property, so that row is hidden. KDE owns defaults, immutable settings,
fontconfig persistence, GTK/Xft exports and application refresh notifications.
KDE's Xft preview requires XWayland/X11; without DISPLAY, the form explains that
the rendering preview is unavailable while retaining all applicable settings.
This is an in-process KCM adapter, not a new command-execution or IPC path.
The runtime requires the Plasma workspace font KCM; missing/incompatible modules
show an unavailable state. Changes save automatically through KDE after a 350 ms
debounce; the page has no apply/reset/defaults footer. The timer belongs to the
long-lived adapter, pending edits survive page navigation, and shutdown flushes
the last edit. Only accepted font-picker selections and valid numeric edits are
written; opening or cancelling a picker does not change settings. Save errors
remain visible in the page instead of reporting success.

### Font backend compatibility

The supported baseline is **Plasma 6.6.x, 6.7.x and 6.8.x**, with the matching
distribution-provided Qt, KDE Frameworks and `plasma-workspace` packages. Plasma 5,
6.0–6.5, future minor series and mixed-version package installations are outside
this support claim. This is a support range, not a claim that every patch release
or distribution has been tested. The `KDE fonts Plasma <series>` CI jobs qualify
these complete Arch Linux Archive runtime snapshots and publish their exact
package versions, logs and form screenshots:

| Plasma series | Archive snapshot | Runtime checks | Font DPI capability |
| --- | --- | --- | --- |
| 6.6 | 2026-05-15 | Real KCM, offscreen Qt + Xft, X11 | Editable on X11 |
| 6.7 | 2026-10-01 | Real KCM, offscreen Qt + Xft, X11 | Editable on X11 |
| 6.8 | 2026-10-18 | Real KCM, offscreen Qt + Xft, X11 | Absent; row hidden |

The current rolling Arch job additionally detects changes beyond the pinned
snapshots. A series enters the supported range only after its font runtime job
passes; KWin plugin builds alone do not qualify font support. All three font jobs
must pass on a font-affecting PR before merge. Refresh the snapshots periodically
and record the actual tested patch versions in the PR; do not infer them from the
snapshot date.

NextKde owns the form and a bounded mapping to existing KCM properties. KDE owns
the defaults, configuration format, save side effects and application notification.
`FontSettings` checks the required property names, types, writability and option
models before exposing the backend. A missing/incompatible module disables the
form with an error; there is no guessed-config-file fallback. A newer unqualified
version can pass these checks, but that is not a cross-version support guarantee.
Unknown configuration entries are left to KDE and preserved by the tested save
path. New KDE options do not automatically appear in our form: add their mapping
and controls only after checking availability on every supported series, hiding
options absent on older versions rather than inventing equivalent behavior.
The optional `dpiAvailable` capability also handles removal of an option: tests
assert DPI exists on 6.6/6.7 and is absent on 6.8, that unavailable writes are ignored,
and that the native form hides the row. The 6.8 X11 test is a Qt/Xft backend test,
not a claim that Plasma 6.8 ships an X11 desktop session.

The runtime test covers all six font roles, anti-aliasing and its excluded range,
sub-pixel/hinting, X11 DPI enable/reset, backend reset/defaults, coalesced automatic
saves and shutdown persistence,
unrelated-key preservation, KDE's actual D-Bus `refreshFonts` signal, and native
form/preview rendering. Offscreen Qt exercises the non-X11 policy; it is **not** a
Wayland compositor test. Actual application uptake, font-picker interactions and
Wayland session behavior still require a VM graphical acceptance run. Applications
that cache fonts may require restarting or logging out, following KDE behavior.

“Desktop font” configures the Shell's family separately from KDE's six font roles.
Its default is “Follow system”, represented by an empty `desktopFontFamily` in
appearance schema 36. A selected family overrides only the Shell; clearing it
resumes following the current General font. Older profiles and the removed
`useSystemFont` flag migrate to follow-system. Uninstalled overrides fall back to
General font without discarding the stored choice. The picker exposes only
families and a preview in this mode, never size or style. Desktop pixel sizes and
weights stay per-surface and emoji stay `Noto Color Emoji`. Shell changes use the
appearance IPC and persist independently, never writing `kdeglobals`.
`SystemFontService` watches General font; successful reads without `font=` clear
the previous family, while failed reads retain it.

The font picker uses a NextKde `LiquidDialog` inside the Settings window, shared
inputs/buttons, a searchable family list and a live preview. Qt's font database
provides installed families/styles and filters the fixed-width role; Qt's stock
FontDialog is not used. Picker edits stay local until confirmation; Cancel and
Escape discard them. Apply-to-all scope is selected in the same dialog.

Regression coverage: `kos-settings.fonts` loads the real KDE backend with isolated
user roots, a private D-Bus session and Xvfb for KDE's Xft previews (running this
test requires `xvfb-run` and `xauth`; configuration skips it with a status message
when `xvfb-run` is unavailable, keeping other tests enabled), `kos-settings.page-contracts` covers the
secondary route, and `kos-ui.system-font-policy`
plus `kos-shell.system-font` cover parsing and resolved Shell families. All are
registered in the CI inventory. Runtime and visual acceptance must run in a VM
or hosted CI, never on the maintainer workstation.
