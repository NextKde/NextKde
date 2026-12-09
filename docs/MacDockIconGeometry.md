# macOS Dock icon geometry

[简体中文](MacDockIconGeometry.zh-CN.md)

Apple’s Size control is the Dock **tile size** (`tilesize`, integer 16–128), which the Mac User Guide also calls “Dock size.” It is not documented as the glass bar’s thickness. Apple does not publish how that tile maps onto background height, edge padding, or the running-dot’s diameter. The only quantified layout model in the sources below is Plank’s, and Plank does not cite it as a measurement of macOS.

## What the Size slider controls

The slider sets tile size, not a separately specified bar height.

- Apple’s Dock configuration schema calls `tilesize` “The tile size,” range 16–128. The next key, `size-immutable`, “locks the size slider.” [com.apple.dock.yaml](https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.dock.yaml) (payload `com.apple.dock`, macOS since 10.7). The 2019 Configuration Profile Reference uses the same words: “The tile size. Values must be in range 16 to 128.” [Configuration Profile Reference (PDF)](https://developer.apple.com/business/documentation/Configuration-Profile-Reference.pdf).
- The Mac User Guide’s Desktop & Dock table labels that control “Size” and says “Drag the slider to change the Dock size.” The same page’s Magnification row is the one that says “Magnify icons.” [Change Desktop & Dock settings](https://support.apple.com/guide/mac-help/change-desktop-dock-settings-mchlp1119/mac). Dragging the Dock separator is described the same way: “adjust the Dock’s size.” [Use the Dock](https://support.apple.com/guide/mac-help/open-apps-from-the-dock-mh35859/mac).
- The accessibility guide puts the same Size slider under making icons bigger, and says the Magnification slider makes “icons in the Dock increase in size.” [Increase font size and icons](https://support.apple.com/guide/mac-help/increase-font-size-and-icons-mchld786f2cd/mac).

Apple never says the slider is the frosted bar’s height. The user-facing phrase is “Dock size”; the preference it locks is “tile size.” The schema does not state a unit (points or pixels) and does not give a default.

`magnification` (“If `true`, enables magnification”) and `largesize` (“The size of the largest magnification,” also 16–128) are separate keys. `magsize-immutable` locks the magnification slider, not the size slider. `orientation` is `bottom`, `left`, or `right`. `mineffect` is “The minimize effect,” `genie` or `scale` — the window-minimize animation, not the running-app mark. Same YAML file.

## Surface height versus the tile

Not specified by Apple.

The current Human Interface Guidelines page for app icons gives the macOS icon as a 1024×1024 px square that the system masks to a rounded rectangle and scales down. It does not say how the Dock insets that scaled tile, or how tall the Dock background is relative to it. [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons). [Dock menus](https://developer.apple.com/design/human-interface-guidelines/dock-menus) covers menu contents only.

Plank (commit `396b871`) computes its own surface from an icon size plus theme padding. This is Plank’s renderer, not a cited macOS measurement. In `lib/PositionManager.vala`, `update_caches` scales theme metrics by `IconSize / 10`:

```vala
var scaled_icon_size = IconSize / 10.0;
IconShadowSize = (int) Math.ceil (theme.IconShadowSize * scaled_icon_size);
IndicatorSize  = (int) (theme.IndicatorSize * scaled_icon_size);
HorizPadding   = (int) (theme.HorizPadding  * scaled_icon_size);
TopPadding     = (int) (theme.TopPadding    * scaled_icon_size);
BottomPadding  = (int) (theme.BottomPadding * scaled_icon_size);
ItemPadding    = (int) (theme.ItemPadding   * scaled_icon_size);
```

`update_dimensions` then sets the background thickness to `IconSize + top_offset + bottom_offset`, where `top_offset = theme.get_top_offset() + TopPadding` and `bottom_offset = theme.get_bottom_offset() + BottomPadding`. `ZoomIconSize` is not in that sum. `lib/Drawing/Theme.vala`: `get_top_offset()` is `2 * LineWidth`; `get_bottom_offset()` is `2 * LineWidth` only when `BottomRoundness > 0`, otherwise 0. `LineWidth` defaults to 1.

The theme blurb says those paddings are “in tenths of a percent of IconSize” (`lib/Drawing/DockTheme.vala`). The code multiplies by `IconSize / 10`, which is tenths of the icon, not tenths of a percent. Defaults in `DockTheme.reset_properties`, also written in `data/themes/Default/dock.theme`:

| Key | Default | Pixels at icon size S, per the `/10` code |
| --- | ---: | --- |
| `HorizPadding` | 0 | 0 |
| `TopPadding` | −11 | about −1.1 S |
| `BottomPadding` | 2.5 | about 0.25 S |
| `ItemPadding` | 2.5 | about 0.25 S |
| `IndicatorSize` | 5 | about 0.5 S (glow surface, see below) |
| `IconShadowSize` | 1 | about 0.1 S, rounded up |

Negative `TopPadding` makes the Default background a short shelf and lets the icon stick out above it. `update_dimensions` grows the window to cover that overflow (`if (top_offset < 0) height -= top_offset`) but leaves `DockBackgroundHeight` at `max(0, IconSize + top_offset + bottom_offset)`. The bundled Matte theme flips the vertical padding positive (`TopPadding=1.5`, `BottomPadding=2`, `HorizPadding=1`, `IconShadowSize=0` in `data/themes/Matte/dock.theme`) so the icon sits inside the bar. Still a Plank theme, not a macOS measurement.

`HideManager` (`lib/HideManager.vala`) only decides when to hide. Its class comment is “Handles checking if a dock should hide or not.” It has no tile or padding formula. The pressure threshold is a constant `60.0` with the comment “FIXME Use an IconSize-based value?”

## Running indicator

Apple, current user guide: “Show a small dot below an app’s icon in the Dock when the app is open.” Same settings page as the Size slider. The MacBook Air guide says “Open apps have a black dot beneath them in the Dock.” [Are you new to Mac?](https://support.apple.com/guide/macbook-air/are-you-new-to-mac-apd1f14ec646/mac). The schema key is `show-process-indicators`: “If true, shows the process indicator.” No diameter, gap, or statement that the dot reduces the tile.

An older underline or dash is not described in these Apple pages. `mineffect` is the minimize animation, not that mark.

Plank draws a separate indicator, not a shrink of `IconSize`. `DockTheme.create_indicator` builds a square surface of side `IndicatorSize` (the scaled value) and fills a radial gradient: opaque at the center, alpha 0 at the radius. The visible core is smaller than the surface; Plank does not say which stop corresponds to anything on macOS. `DockRenderer.draw_indicator_state` places it on the screen-edge side of the item buffer — bottom of a bottom dock, left edge of a left dock, right edge of a right dock — inset by `2 * get_bottom_offset()` plus 1/24 of the indicator surface. A second mark, when present, is shifted by `IconSize / 16` along the dock. cDock’s changelog says it can “Resize default indicator” and that custom indicators were drawing behind icons ([cDock releases](https://github.com/w0lfschild/cDock/releases)). That is evidence the live Dock’s indicator is its own layer. cDock does not publish the default size.

## Is the padding a constant or a fraction?

Apple does not say.

In Plank every content padding above is a fraction of `IconSize`, plus a stroke term of `2 * LineWidth` pixels (default 2) on the top, and on the bottom only when the bottom corners are rounded. End padding (`HorizPadding`) and the gap between items (`ItemPadding`) use the same fraction. Default end padding is 0. Top and bottom are not equal: Default is a large negative top and a positive bottom; Matte is 1.5 on top and 2 on the bottom, in the same theme units.

## Magnification

Apple treats it as a second size, not a change to `tilesize`. `largesize` is “The size of the largest magnification.” The user guide: “Magnify icons when you move the pointer over them. Drag the slider to choose the magnification size.” Apple does not say whether hover changes the resting tile, grows the bar, or only transforms the icon.

Plank keeps the resting icon and the background-height formula on `IconSize`. With zoom enabled, `ZoomIconSize = round(IconSize * ZoomPercent)` where `ZoomPercent` is the preference divided by 100 (`PositionManager.update_caches`). While the pointer is over the dock, `update_draw_values` scales each icon by a `1 - offset²` falloff and shifts neighboring centers so they spread. The background **width** is rebuilt from the first and last zoomed centers; the background **height** stays `DockBackgroundHeight`. So in Plank, magnification is not a fixed slot: rest size is unchanged, but neighbors move, and the bar does not grow thicker.

## Side Dock versus bottom

Apple: the Dock can sit on the left, bottom, or right edge (`orientation`; user guide “Dock position on screen”). The indicator sentence always says “below” the icon. It does not say where the dot goes when the Dock is on the side.

Plank uses one thickness formula and rotates it. `DockTheme.create_background` draws the bottom shape, then rotates by π/2 for a left dock and −π/2 for a right dock. `PositionManager.update_dimensions` swaps thickness and length for a vertical dock. The indicator stays on the screen-edge side of that local “bottom,” as in the coordinates in `draw_indicator_state`. Same fractions; no extra side-only padding.

## What is not established

- Any Apple formula or ratio from `tilesize` to glass height, to the gap above the icon, or to the gap on the indicator side.
- The running dot’s diameter or gap, in points or pixels, and whether it occupies space inside the tile or only in padding outside the artwork.
- Whether that padding is a constant number of points or a fraction of the tile. No measured macOS screenshot with a stated OS version and a stated pixel method was found.
- Whether magnification on macOS keeps a fixed slot, pushes neighbors, or grows the bar. Only Plank’s behavior is specified, and it is not attributed to a measurement.
- Where the dot sits on a left or right Dock.
- The unit of `tilesize` (points vs pixels) and its default. The schema gives neither.
- Geometry of the pre-dot running mark (triangle, dash, or underline). Not in the current user guide or the Dock payload.
- Dash to Dock (`micheleg/dash-to-dock`) and Latte Dock (`KDE/latte-dock`): no file turned up that documents measured macOS tile, padding, or indicator constants. Latte’s README describes its own parabolic zoom. Dash to Dock issue [#357](https://github.com/micheleg/dash-to-dock/issues/357) asks for macOS-like hover scaling as a new behavior. cDock themes the real Dock but does not publish those measurements either.

## NextKde contrast

This section describes NextKde, not macOS.

The Settings slider is the Dock surface thickness, 40–100 logical pixels (`DockSettingsPage.qml` maps the slider with `40 + position * 60` and sends that value as `baseHeight`). `AdaptiveMath.mjs` treats it as thickness `H`, then reserves a fixed `CONTENT_INSET` of 6 on each long edge, so the content thickness is `H − 12`. The artwork fills that content thickness (`iconSizeForThickness`); the running marker is painted in the screen-edge inset band and does not take room from the artwork. With the macOS preset, `computeLayout` gives artwork 48 at height 60 and 28 at height 40. Before the inset change, the macOS preset at preferred thickness 60 used thickness 59 with about 8.5 px of straight-edge clearance around the artwork, so the artwork was about 42 (`docs/DockContentInsets.md`).

Where this disagrees with what Apple actually specifies: Apple’s slider is tile size, and the bar height is unpublished. NextKde’s slider is the bar, so the same number means a different thing: at 60 the artwork is 48, while Apple’s `tilesize` 60 would be the artwork itself.
