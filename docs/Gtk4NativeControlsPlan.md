# Automatic GTK 4 window controls

[简体中文](Gtk4NativeControlsPlan.zh-CN.md) · [User guide](GtkWindowButtons.md)

GTK 4 and libadwaita draw title buttons through `GtkWindowControls`. The observer
in `shared/gtk4/observer/observer.c` declares those controls to KOS Bridge so the
legacy overlay does not paint a second set. The GTK 3 module uses the same
declaration paths and keeps its existing detection.

## Detection and fallback

Each mapped `GtkWindow` with a live `GdkSurface` qualifies if its widget tree
contains a mapped, visible button with the CSS class `close` inside a
`windowcontrols` widget. Both `GtkHeaderBar` and `AdwHeaderBar` embed that widget.
This also covers dialogs and allows two windows from the same app to qualify
independently. Widget map and unmap signals schedule a scan, which revokes the
declaration when the button disappears, the window unmaps or its surface changes.
A minimizing or closing window keeps its own last frame for the animation; the
fallback overlay stays off that frame even after the declaration goes away with
the client's surface. Bridge records declarations and committed handoffs even
while the window is covered. An active cooperative layout keeps drawing its
negotiated controls. A live fallback paint after revocation clears the remembered
ownership.

The observer uses public GTK 4.0 APIs and stable CSS names. It does not inspect
titles, application IDs, localized accessibility labels, pixels or compositor
proxies such as Mutter's private `gtk_shell1`. The Linux backend does not use
`GtkWindowControls:use-native-controls` to request compositor drawing.
Custom frames and windows without a qualifying button keep the overlay.
Server decorations and existing cooperative controls retain their priority.

## Loading

GTK 4 has no general-purpose `GTK_MODULES` loader. When window integration is
enabled, the managed Plasma startup fragment appends
`lib/libkos-gtk4-window-controls.so` to `LD_PRELOAD`. Disabling restores the
managed configuration. A new login rebuilds the session environment and
already-running processes retain theirs.

The observer has no initialization constructor and links only against libc
and, where separate, libdl. Its exported entry points, `g_application_run`,
`gtk_window_present` and `g_module_symbol`, share the GTK 3 and GTK 4 ABI
(with `g_module_symbol` catching GObject Introspection lookups from bindings
such as PyGObject and GJS). It probes for an
already-loaded `libgtk-4.so.1` before resolving observer symbols. Wayland and
Xlib are also opened with `RTLD_NOLOAD`. The observer attaches after a
`GtkApplication` startup idle or when a plain GTK 4 app calls `gtk_window_present`.
It does not interpose `gtk_init` or `gtk_init_check`, whose signatures differ
between GTK 3 and GTK 4.

Apps that use neither entry point and sandboxes that strip the host preload,
including Flatpak, retain the overlay. `kosctl gtk-buttons adapt` remains
available for manually verified legacy windows.

## Ownership

- On Wayland, obtain one `kos_window_controls_v1` declaration per surface and
  send an empty `set_buttons` with `enabled=0`. Bridge stops painting,
  intercepting input and sampling the background. GTK continues to draw and
  handle its own buttons, including clicks and accessibility.
- Each Wayland display owns its registry, manager and declarations. On manager
  removal, destroy the local controls and manager proxies without a protocol
  request. Keep the registry to discover a replacement and redeclare existing
  qualifying windows. Drop the registry as well when the display closes.
- On XWayland, set `_KOS_GTK_NATIVE_CONTROLS_V1` to CARDINAL 1 and delete the
  property when ownership is revoked.

The [Wayland protocol](../shell/native/surface-shape/kos-window-controls-v1.xml)
and [GTK 3 implementation](../shared/gtk/module/module.c) define the existing
wire contract. See [GTK runtime variables](https://docs.gtk.org/gtk4/running.html)
and [GtkWindowControls](https://docs.gtk.org/gtk4/class.WindowControls.html) for GTK behavior.

## VM acceptance

Run [automatic ownership acceptance](GtkWindowButtons.md#automatic-ownership-acceptance)
in a dedicated VM. The runner checks:

1. GTK 4 claims ownership on Wayland and XWayland with no application rule.
   Hiding and restoring the close button restores and suppresses the overlay.
2. The same fixture without preload keeps the overlay.
3. Host GNOME 2048 uses its libadwaita buttons without the overlay or an app rule.
   A missing package is reported as skipped and leaves this item unverified.
4. After disabling integration, a fresh GTK 4 process starts with the observer
   absent from its mappings and the original GTK 4 style files restored.
5. `readelf` reports no toolkit dependency. A non-GTK process and a process
   with loaded, uninitialized GTK start successfully with the observer, and the
   loader trace shows no toolkit bindings by the observer.

The offline `kos-window.gtk4-wayland-lifecycle` CTest checks local-only
destruction, rebind and display isolation. During graphical acceptance, a
compositor restart disconnects the old Wayland clients. Start new GTK clients
against the new session and verify that automatic ownership returns.
The Bridge `rules_test` covers ownership transitions without an intervening paint.
In the VM, verify the close animation after restoring client buttons while the
window is covered, and minimize a cooperative window just after takeover. Check
that one set of controls is visible during each animation and that hiding
buttons on a live GTK window restores the overlay.
