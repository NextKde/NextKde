# Settings page contracts

`main.qml` is the composition root. It owns navigation, lazy Loader lifetimes,
window chrome and the application palette. `pages/` owns feature views and
feature-local state; `components/` owns reusable presentation controls. Existing
wallpaper, services and notifications pages live here with their established
interfaces. Wallpaper-only tiles, pickers and row helpers are colocated with
their page; cross-page controls, including `SettingsTextButton`, belong in
`components/`.
No registry, dependency container or second IPC protocol is introduced.

## Inputs and outputs

- `colors` is a required palette object: the semantic color roles and
  `role(name, fallback)` supplied by the root. Pages must not access the root's
  `theme` id. `materialForm` is a presentation input where applicable.
- About takes `colors`, an optional application-owned `cache` and an optional `updateBackend`
  (`state`/`busy`/`available`/`useTerminal`/… plus `check()`, `update()`, `restart()`, `openLog()`; `null` keeps the
  page loadable alone), with no Shell bridge. Isolated consumers can set
  `loadContributors: false` before creation to suppress automatic GitHub requests.
- `bridge` is the existing SettingsBridge interface, explicitly injected by the
  root; `null` means unavailable. Pages retain their existing method and snapshot
  signal contracts. The window appearance page instead receives `backend`, the
  existing WindowSettings object. Neither dependency is discovered from context
  properties inside extracted pages. The window appearance page also receives
  `bridge` for on-demand running-app discovery through `fgSchedRunningApps()`;
  its per-app button exclusions use the actual KWin resource classes, carried
  separately from desktop entry IDs through `windowClasses`. Running apps remain
  grouped by app ID and adding an app excludes each reported class. Desktop IDs
  still supply names and icons; they must never substitute for missing classes.
  Older Shell replies without classes leave the manual exact-class entry available.
  A separate refresh action
  remains available when the list is populated and preserves the selected app
  by ID. The selected app and exclusion rows show desktop-entry/theme icons,
  with a generic fallback; action icons retain accessible names and Demo tooltips.
  It does not poll.
- `CustomThemeSection` is the installed-KDE-theme catalog. It is hosted by
  `CustomThemeSettingsPage`, a route-16 sub-page opened from Theme → Themes &
  icon packs (the same secondary-page pattern as Fonts), so the grid and import
  rows stay off the Theme page itself. It takes only
  `colors`, optional `materialForm`, `bridge` and `suppressInitialRequest`. On
  completion (unless suppressed) it calls `bridge.customThemeSnapshot()`; the
  resulting `customThemeSnapshotChanged(themes)` list of
  `{kind, id, name, preview, current, removable, icons}` objects drives three
  non-scrolling grids, one per theme kind: global (LookAndFeel) themes under
  "Global themes", icon themes under "Icon themes" and XCursor themes under
  "Cursor themes". They are separate KDE settings, so the catalog never mixes
  them in one grid. Each tile is a neutral preview plate that follows the
  color scheme (dark/light), with the name *below* it (macOS picker style,
  never overlaid): a global theme's `preview` image sits inset in the plate
  with rounded corners and breathing room; an icon theme has no `preview`, so
  the plate draws a 2x2 grid of its `icons` file URLs (then `placeholder-dot`
  if it has none); a cursor theme has no preview either, so the daemon decodes
  a few of its Xcursor pointers to cached PNGs and ships them in the same
  `icons` slot, each with a light inner and dark outer outline baked around the
  pointer so dark and light glyphs read on either plate. Selection is an accent
  ring plus a check badge on the plate; `current`
  highlights the applied theme of each kind; `removable` is true only for a
  user-installed theme that is not currently applied. Activating
  a tile calls `bridge.applyCustomTheme(kind, id)`; its `×` opens a confirmation
  dialog and then calls `bridge.removeCustomTheme(kind, id)`; the two import
  rows call `bridge.installCustomThemeUrl(url)` and
  `bridge.installCustomThemeFile(path)`. `customThemeInstallFinished`,
  `customThemeApplied` and `customThemeRemoved` clear the busy state and
  re-list; errors arrive through `customThemeErrorChanged`/`customThemeError`
  (kept separate from the Shell-wide `lastError`).
- `ThemeSettingsPage.fontsRequested()` opens route 14 under Theme, and
  `ThemeSettingsPage.customThemesRequested()` opens route 16; both are
  secondary pages whose sidebar selection stays on Theme. The font page
  receives the `FontSettings` native KCM adapter as `backend` and the Shell
  appearance `bridge` separately. The composition root's existing history toolbar
  returns to Theme, including when Fonts is opened directly; pages add no second
  back button. The font entry follows the other configuration groups on Theme,
  with the shared chevron vector icon.
  KDE edits automatically save after 350 ms without further input. The timer
  belongs to the long-lived adapter, so page navigation does not discard edits;
  application shutdown flushes a pending change. There is no apply/reset footer.
  Text Scale uses the confirmed appearance bridge value even without a KCM.
  Select 100% to reset. Keep the application font and KDE font settings intact.
  Desktop font defaults to General font, with an optional Shell-only family
  override via appearance IPC; its picker hides size and style. Empty resets
  to follow-system, and confirmed Shell snapshots update the displayed value.
  FontPickerDialog uses shared NextKde controls and Qt font database choices.
- `glassStyles` provides `options`, `indexOf(id)` and `labelOf(id)` to appearance
  views. This catalog stays owned by the composition root.
- `shellStyleObserved(style)` and `materialSeedObserved(seed)` report confirmed
  appearance state to the root. They do not issue backend writes. Nested display
  sections forward observations through the theme page; pages never mutate the
  application window directly.
- FgSchedSettingsPage owns the whole stage-manager surface: the master switch
  and the three style presets. A preset is a complete feel bundle written key by
  key through `stageSet(key, value)`; the snapshot stays authoritative until a
  reply, and no preset highlights while the live values match none of them.
- ResourceSchedulingSettings takes `snapshot`, `memStatus`, `runningApps` and
  `bridge`, and emits `refreshRequested()`. Polling and snapshot subscriptions
  remain in FgSchedSettingsPage, so destroying the Loader also stops polling.

Keep feature state next to its view. Extract another component when it owns a
coherent responsibility, not to satisfy an arbitrary line count. New controls
must receive their palette explicitly; do not pass the whole application window
or introduce dependencies on sibling page ids.

## Form composition

Use the local SettingsGroup, SettingsItem and SettingsTextField adapters. They
bind the public font properties on the corresponding Kos.Demo controls. The shared
components own the title/name/description hierarchy, borderless ordinary surface,
compact spacing, separators and the right-aligned trailing slot. Never reconstruct
those visuals in a feature page. `SettingsNavBar`, `SettingsSwitch` and
`SettingsSlider` only adapt the canonical 24 px settings-control geometry and the
existing application state/signals. Narrow rows stack their controls with the same
16 px right inset. Catalogue artwork and wallpaper previews remain content.

## Regression coverage

`kos-settings.text-scale` exercises the bridge against an isolated CLI fixture.
`kos-settings.page-contracts` creates every extracted page without main.qml or
backend context properties, checks appearance observations and stage request
semantics. Existing settings tests cover widget confirmation, built-in controls,
segmented layout, window interactions, wallpaper, notifications and entry paths.
Run the settings CTest group in a configured VM build:

```sh
ctest --test-dir <vm-build-directory> -R '^kos-settings\.' --output-on-failure
```

Installation must include both `pages/` and `components/`. The existing recursive
QML watcher discovers these directories for development reloads. Run verification only in a VM or hosted CI, as required by
[Development](../../../docs/Development.md). Store run-specific logs and screenshots
outside the source tree; this contract is not an acceptance report.
