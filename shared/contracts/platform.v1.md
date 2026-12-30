# KOS platform IPC v1

The platform daemon listens on `$XDG_RUNTIME_DIR/kos-platform.sock`. The
socket is a per-user Unix socket with mode `0600`; it is not a network API.
Messages are UTF-8 JSON objects separated by newlines.

Every request contains `version`, `requestId`, `operation`, and an optional
`payload`. Send `version: 1`. The daemon defaults a missing version to 1 and
rejects other integer versions with `unsupported-version`. Responses use
version 1, echo `requestId` and contain `ok` plus
either `result` or an `error` object. Long-lived subscriptions receive event
objects with `version`, `event` and `payload` independently of request responses.

```json
{"version":1,"requestId":"42","operation":"platform.ping","payload":{}}
{"version":1,"requestId":"42","ok":true,"result":{"ready":true}}
```

Errors use stable machine-readable codes:

```json
{"version":1,"requestId":"42","ok":false,"error":{"code":"permission-denied","message":"操作被系统拒绝","retryable":true}}
```

`error.details` may carry operation-specific information. Capability names in
`platform.ping` describe supported features. Some have no matching request.

## Platform operations

- `platform.ping` returns `ready` and `capabilities`. `widget-package.snapshot`
  returns the package index. The `widget-package.watch` capability signals
  automatic `widget-package.changed` events carrying the index in `payload`.
- `session.visibility` returns `locked` or fails with `session-state-unavailable`.
  `session.lock-changed` reports changes. Session commands are `session.lock`,
  `session.switch-user`, `session.logout`, `session.suspend`, `session.hibernate`,
  `session.reboot` and `session.poweroff`.
- `inputmethod.kimpanel` identifies the input method bridge. `inputmethod.subscribe`
  returns `subscribed` and sends the initial `inputmethod.state` event. Subscribers
  receive `inputmethod.state` and `inputmethod.menu`. Query `inputmethod.state`
  directly or use `inputmethod.set-enabled` with boolean `enabled`.
- `inputmethod.select-candidate` takes `index`. `inputmethod.candidate-actions`
  takes `index` and string `revision` and returns `actions` and `supported`.
  `inputmethod.trigger-candidate-action` also takes `actionId`. Check `triggered`
  even on success. `inputmethod.trigger-property` takes `property`. Other commands
  are `inputmethod.page-up`, `inputmethod.page-down`, `inputmethod.configure`
  and `inputmethod.reload-config`.

- `application.launch` (KDE-native desktop-entry launch; accepts a desktop ID,
  optional URLs and an optional new-window flag, never an arbitrary command)
- `application.widget-snapshot`, `application.widget-open` (fixed Calendar/Weather
  identity-bound summaries and navigation; see [widget contract](../../docs/app-store/WidgetIntegration.md).
  No arbitrary paths/commands; stale installation tokens fail without fallback.)
- `clipboard.set`, `clipboard.read`, `clipboard.save-image`,
  `clipboard.history.watch-images`,
  `clipboard.history.list`, `clipboard.history.copy`,
  `clipboard.history.delete`, `clipboard.history.clear`
- `input.clipboard-anchor` (`expectedWindowId`: original KWin window UUID;
  read once before mapping the clipboard panel). Returns `available`, `source`
  (`caret` or `pointer`), `x/y/width/height`, and
  `areaX/areaY/areaWidth/areaHeight` in global logical pixels. The effect uses
  enabled text-input-v3/v2 geometry only while the requested window owns both
  keyboard and text-input focus; otherwise it samples the current pointer.
  No surrounding text is accessed. The area excludes reserved panels on the
  selected output. Missing/older effects return `available: false`, preserving
  centered placement. Queries are asynchronous, uncached, and bounded to 150 ms.
- `input.paste` (`expectedWindowId`: KWin window UUID, required; the effect
  injects Ctrl+V only if that window still owns keyboard focus. Missing targets,
  changed focus and an older effect without the guarded method fail without
  injection. This is a desktop action, never a clipboard data operation.)
- `clipboard.thumb`, `clipboard.pinned.list`, `clipboard.pinned.add`,
  `clipboard.pinned.remove`, `clipboard.pinned.copy` (entry previews and a pin
  store under `$XDG_STATE_HOME/quickshell/<shell id>/clipboard`; every file is
  content-addressed and removed together with the entry that owns it, so
  deleting never leaves state behind)
- `file.open`, `file.copy`, `file.launch`, `file.rename`, `file.create-folder`,
  `file.create-file`, `file.create-desktop-shortcut`, `file.transfer`,
  `file.trash`, `file.trash-state`, `file.empty-trash`, `file.open-trash`,
  `file.open-with`, `file.set-default`, `file.open-kde`, `file.properties`, `file.search`, `file.reveal`,
  `file.search.settings.get`, `file.search.settings.set`
- `kwin.subscribe`, `kwin.command`, `kwin.layout.update`
- `kwin.effects.status` (read-only compositor material probe. When both
  KWin calls return booleans, returns `{available:true, glassLoaded, glassSupported}`.
  An inactive but supported effect does not need a fallback. An inactive and
  unsupported effect can be missing, incompatible or otherwise unsupported;
  this is not proof of an ABI mismatch. A missing or malformed D-Bus reply
  returns `{available:false}`; callers retain their previous state. Both calls
  are asynchronous and bounded.)
- `kwin.animation.update-targets`, `kwin.animation.prepare-launch`
- `appmenu.active`, `appmenu.layout`, `appmenu.open`, `appmenu.close`,
  `appmenu.trigger` (the focused window's `com.canonical.dbusmenu`; payload
  `{service, path, id}`).
  `layout` sends `AboutToShow(id)` before `GetLayout` for non-root ids unless
  `prepare: false`; re-reads that answer a change signal pass it, as
  libdbusmenu-qt does, because an owner that rebuilds on `AboutToShow` would
  signal again. `open` sends `opened` and makes the calling socket the single
  watcher of that menu: the owner's `ItemsPropertiesUpdated` / `LayoutUpdated`
  then reach it as one coalesced `appmenu.changed` event `{service, path}`.
  `close` with `release: true`, another menu's `open`, or a disconnect ends
  the watch. KDE's GTK `gmenu-dbusmenu-proxy` (`org.kde.plasma.gmenu_dbusmenu_proxy`)
  drops `opened`/`closed`, so for its menus `open`/`close` also set the item's
  GTK `submenu-action` state to true/false on the application, as GTK's own
  menus do, without waiting for it. The application is found through the X11
  window the proxy published the menu on (`_KDE_NET_WM_APPMENU_*`, `_GTK_*`,
  `_UNITY_OBJECT_PATH`, `WM_CLASS`). An open submenu the application replaces
  is reported open again (at most three times). A `layout` the proxy leaves
  unanswered for 300 ms is asked once more. Unity Editor's menus (`WM_CLASS`
  `Unity` or `Unity-<version>`) carry no toggles: its check state only tracks
  menu validation. Errors are
  `appmenu-bridge-unavailable`, `appmenu-bridge-failed`,
  `invalid-appmenu-address`, `appmenu-unavailable`, `appmenu-layout-failed`,
  `appmenu-event-failed` and `unknown-appmenu-operation`.
- `wallpaper.plasma.proxy` / `wallpaper.plasma.restore` answer
  `{skipped: true}` and change nothing when no process owns
  `org.kde.plasmashell` (masked by the user, or a session that never runs
  Plasma). A missing mirror is not a failure: nothing on that desktop consumes
  the Plasma wallpaper, and reporting an error would leave the Shell retrying
  a service that does not exist.
- `wallpaper.plasma.proxy` (replace every screen's Plasma wallpaper with a KOS
  backdrop package whose metadata carries the accent sampled from the Shell's
  wallpaper, so Plasma keeps painting a matching colour behind it; each
  screen's pre-takeover plugin and configuration are saved once, when the first
  takeover records them) and `wallpaper.plasma.restore` (put those wallpapers
  back per screen; `imagePath` is the fallback for screens the saved set does
  not cover). Non-image Plasma wallpapers -- Picture of the Day, slideshow,
  solid colour -- are stored as their plugin plus configuration, not as an
  image path.
- `wallpaper.preview.desktop` (KWin show-desktop; payload `{showing}`, result
  `{previous}`)
- `depth.generate` (CPU depth inference for an absolute local `imagePath`;
  set `prepareSpatial: true` to request optional scene assets;
  returns `{depthPath,width,height,cached,model,contract}` and, when scene
  preparation succeeds, `backgroundPath`, `mattePath`, `influencePath`, and
  `spatialContract`. Empty scene paths mean the depth-only renderer should be
  used. The optional worker
  downloads the pinned model to the user's cache on first use, verifies its
  SHA256, and keeps the ONNX session warm for up to one idle minute. Inference
  runs asynchronously and may take up to five minutes on the first request;
  worker failures are request-local and do not affect unrelated platform
  operations. Images remain local. The daemon advertises `spatial.resources`
  independently of worker installation. Use `spatial.inspect` to check local
  resources. `spatial.status`, `spatial.initialize`, `spatial.cancel` and
  `spatial.clear` manage worker activity and resources. See the
  [depth engine](../../docs/DepthEngine.md) for optional worker installation.)
- `settings.open` (allow-listed KDE System Settings modules) and
  `settings.launch` (launch the `kos-settings` app with a fixed argv; the
  optional `shellDir` must canonicalise to an existing absolute directory and
  is exported as `KOS_SHELL_DIR` so a development Settings session reconnects to
  its Shell. Optional `app` is restricted to `calendar` or `weather`: navigate
  an existing session-scoped window first, otherwise attempt one detached spawn,
  then await its local navigation acknowledgement for at most 20 seconds.
  Success returns `started:true,navigated:true`; failure reports
  `settings-navigation-failed`. Acknowledgement means the loaded QML root
  accepted the destination, not that rendering or installation succeeded.
  Without `app`, success retains process-start-only semantics.
  No arbitrary caller-supplied arguments are accepted.)
- `state.read`, `state.write` (bounded read/write of UTF-8 state files under
  `$XDG_STATE_HOME/quickshell`; payload `{dir, file[, data]}` where `dir` is a
  relative sub-path -- or an absolute path that must stay under the state root
  -- and `file` is a bare file name (`dir` <=512 chars, `file` <=255 chars).
  Paths are canonicalized and must remain under the root (`..` and symlink
  escapes are rejected); payloads are capped at 1 MiB. `state.write` commits
  rename. `state.read` returns `{data, exists}` and reports `exists:false`
  with an empty `data` for a missing file. Readers that rewrite a profile can
  request `strictUtf8: true` in `state.read`. An invalid byte sequence then
  returns `invalid-state-file` before decoding. Other readers retain replacement
  decoding. A file I/O error, an inaccessible directory or a dangling file
  symlink returns `state-read-failed`.)
- `system.timezone` (read-only system zone lookup; returns `{timeZone}` as the
  system IANA ID, or an empty string when the platform cannot resolve one)
- `session.user` (read-only current user profile lookup via AccountsService
  with `~/.face.icon`, `~/.face` and `/var/lib/AccountsService/icons/<user>`
  fallbacks; returns `{userName, displayName, avatarPath, avatarUrl}` with
  empty avatar strings when no readable profile image exists)
- Widget inspection (`application.widget-snapshot`, `application.widget-open`)
  has one worker slot per fixed app, shared between reads and launch preflight.
  Same-key reads coalesce under the bounded reply queue. At 15 seconds the daemon
  responds `widget-query-timeout`, requests cooperative libflatpak cancellation,
  drops late results and retains the slot until actual completion. Conflicting
  or still-cancelling work returns `widget-query-busy`; no replacement worker is
  queued. Non-cancellable filesystem/library stalls may outlive the deadline or
  delay shutdown. This deadline excludes the subsequent KIO launch job.
  Widget open rechecks canonical desktop path/content hash around KService loading
  and Flatpak current/active deployment links; changes or unsupported layouts
  fail with `source-changed`. This is not an atomic lock against external managers
  after the last check and does not pin executable bytes or a running instance.
- `lockscreen.weather-publish` (fixed lockscreen weather output; payload contains
  exactly six string fields: `weatherSymbol`, `weatherTemperature`, `weatherCity`,
  `weatherCondition`, `weatherApparent`, `weatherHumidity`, each <=256 UTF-16 units.
  No QML, paths or executable input. The daemon emits escaped data-only QML to
  GenericDataLocation/plasma/shells/org.kos.desktop/contents/lockscreen/LockFeed.qml.
  Requires the existing current-user directory and regular LockScreen.qml; missing
  theme returns `published:false,reason:theme-unavailable` without creating it.
  Directory-relative atomic rename pins the destination inode; no async copy work.
  Writes are ordered by platform dispatch, not multi-shell source timestamps.
  Errors: `invalid-lockscreen-weather`, `lockscreen-weather-publish-failed`.
  A timeout does not undo a committed write; local filesystem calls have no hard
  time limit. No generic-copy fallback or full uninstall transaction is provided.)
- `notify` (freedesktop notification; payload `{summary, body?, icon?,
  appName?, urgency?}` with `urgency` one of `low`/`normal`/`critical` and
  `appName` (<=128 chars) the notification's grouping/app label, defaulting
  to `"KOS Shell"`. The daemon calls `org.freedesktop.Notifications.Notify`
  when the service is registered and otherwise spawns `notify-send` with a
  fixed argv; fields are length-capped and never reach a shell)
- `keepawake.get`, `keepawake.set` (KDE caffeine toggle; `set` requires a
  boolean `enabled`, returns `{available, enabled}`; `get` also returns
  `pending`). Availability requires PowerDevil and ScreenSaver. Both inhibitors
  must succeed before reporting enabled; partial failure rolls back. Each
  client socket owns a separate D-Bus connection and its inhibition cookies.
  Disabling, socket disconnect (including Shell reload/crash), daemon exit,
  or either KDE service changing owner releases the lease. State is transient
  and defaults to off after reconnect. The toggle does not intercept
  manual session actions or write power configuration.
- `nightlight.get`, `nightlight.toggle` (KWin Night Color; `toggle` writes
  `NightColor/Active` to kwinrc and applies through the NightLight D-Bus
  interface. Once the config write has committed, a failure to uninhibit /
  inhibit / reconfigure is partial application, not a failed toggle: the
  response stays `ok:true` with `result.applied:false` and a `warning`
  string, so callers align their UI to the persisted `enabled` state rather
  than rolling back to a value that no longer matches kwinrc)
- `shortcuts.apply`, `shortcuts.uninstall` (kglobalaccel-owned global
  shortcuts; the Shell composes each Exec line, the daemon validates,
  persists, and registers)
- `tray.identify` (friendly names for StatusNotifierItem entries whose `Id` is
  a generated token such as an Electron `chrome_status_icon_*`; the daemon
  reads the SNI watcher's registration list, each item's `Id`/`Title`, and the
  owning connection's PID -- then `/proc/<pid>/comm` and `cmdline` -- on its
  worker pool, so the Shell never spawns a helper process to resolve them.
  Returns `{"names": {"<itemId>": "<friendly name>"}}`; an item whose name
  cannot be derived is omitted rather than mapped to an empty string, and the
  Shell keeps its own fallback for those)
- `network.refresh`, `network.scan`, `network.wifi-power`, `network.connect`,
  `network.connect-enterprise`, `network.disconnect`, `network.forget`,
  `network.details`, `network.applications` and `network.traffic`.
- `audio.get`, `audio.set-volume` and `audio.set-mute` control device audio.
  Use `audio.applications`,
  `audio.application.set-volume` and `audio.application.set-mute` for
  per-application PipeWire/PulseAudio sink-input control.
- `bluetooth.power`, `bluetooth.connect`, `bluetooth.disconnect`, `bluetooth.list`
  (`bluetooth.list` returns `{available, powered, devices}` where each device
  carries `{address, name, paired, connected}` plus optional BlueZ `icon` and
  connected `battery` percentage 0–100 from `org.bluez.Battery1` or kernel HID
  `power_supply`).
- `display.outputs.get`, `screenshot.capture`, `theme.reconfigure`,
  `theme.custom-installed`, `theme.custom-install`, `theme.custom-apply`,
  `theme.custom-preserve-effects` and `theme.custom-remove`.

`network.details {device}` includes `macAddress` from NetworkManager's device
properties alongside `ipv4`, `ssid`, `connectionName` and `signalStrength`.
An unavailable hardware address is an empty string. `network.traffic` counters
are interface lifetime bytes, not per-process totals; a UI may subtract a local
reset baseline without changing the counters or network configuration.

KWin events are sent to subscribers as `window.snapshot`, `desktops`,
`thumbnail`, `animation.started`, and related event names. KWin's internal script-to-daemon channel
continues to use the session D-Bus service `org.kos.Platform` at `/Platform`;
clients must not call that private interface directly.

`kwin.layout.update` is an internal Shell-to-compositor layout update. Its
payload is
`{outputName, outputRect, barReservedHeight, dockPosition, dockRect, workspaceGap, dockReserved?}`.
Rectangles use global logical coordinates; `dockPosition` is one of `bottom`,
`left`, or `right`. The daemon bounds and validates every field before
forwarding an `update-layout` command to the KWin script. A new normal main
window may use the latest layout for its one-time initial placement; existing,
maximized, fullscreen, dialog, transient, and special windows are not moved.
The optional boolean `dockReserved` defaults to `true` for older clients. Shell
publishes `false` for effective auto-hide modes and while boot is unresolved;
initial placement then ignores `dockRect` and `workspaceGap` but still respects
the Bar reservation. The full-reveal rectangle remains valid, not a zero-sized
sentinel. When Dock space is reserved, `workspaceGap` adds the configured inner
breathing room. The Shell, daemon and KWin script must all be updated for this
optional field to take effect; an older script retains the legacy reservation.

On `kwin.subscribe`, the daemon replays both its latest `window.snapshot` and
latest `desktops` event when available. Consumers may explicitly request a
fresh desktop event with `kwin.command {action: "desktops"}` during startup.

Window snapshots optionally include `windows[].parentId`, the nearest tracked
ancestor reached through KWin's transient relationship, and `activeOwnerId`,
the tracked owner of the focused window. IDs use the same normalized internal
handle format as `windows[].id`; missing relationships are empty strings.
Filtered dialogs can participate in the relationship without becoming taskbar
entries. Old producers/consumers may omit or ignore these optional fields.

Automatic `minimize-group` commands may include `expectedActiveId`. The bridge
discards the batch if compositor focus has changed before execution. Explicit
desktop collection and user minimize/restore commands omit this guard.

The optional `desktops.transitionActive` boolean marks desktop navigation while
KWin's `slide`, `cubeslide`, or `fadedesktop` effect is active. The daemon sets
it before publishing a changed `current` desktop and republishes the latest
desktop snapshot with `transitionActive: false` when the effect finishes.
Initial snapshots do not start a transition. The bridge polls asynchronously
only during a change (32ms between replies, 250ms per-call timeout), allows
80ms for effect startup, and releases after at most 5 seconds. Query errors
and compositor disconnection also release the gate. Rapid changes supersede
older replies. Missing fields from older daemons mean `false`; Shell clears
the gate when its platform connection drops. Replayed snapshots carry the
latest gate value.

Platform adapters validate all paths and operation names before executing a
system action. For operations on a directory entry, resolve the parent and
preserve the final link as described below. Passwords and raw command output
containing secrets must never be logged.

Global shortcuts are registered by the platform daemon through the
KGlobalAccel client library (the plasma powerdevil mechanism): every KOS
shortcut is a QAction under the single `org.kos.Platform` component, so the
Shortcuts KCM shows ONE "KOS" entry and no service desktop files exist at
all. `shortcuts.apply` carries `{shortcuts:[{id,description,combo,exec}]}`;
the daemon allow-lists each exec — it must parse (shell quoting rules, no
metacharacters) into `qs|quickshell [-c name] [-p|--path dir] ipc call
<target> <action>...` and is spawned as an argv array, never through a
shell; anything else is rejected and logged. On activation the daemon runs
the validated command the Shell supplied, so it always addresses the live
Shell instance (dev `-p` or installed `-c kos`).
`shortcuts.uninstall` unregisters the actions and removes leftover files
from superseded layouts.

The configured Show Desktop key belongs to one KOS action. Only its matching
KWin Show Desktop binding is released. Rebinding or uninstalling returns the
previous key if the remaining native bindings are unchanged. Ordinary mode
sends the `toggle-show-desktop` action through `kwin.command` to KWin. The
`desktops` event includes `showingDesktop` so Stage can suspend automatic
collection during a native peek. Stage uses its own card animation and stores
the restoration group and focus per virtual desktop.

`kwin.animation.*` accepts a JSON string payload produced by the Dock animation
model and forwards it only to the project-owned KWin effect. `theme.apply-system`,
`theme.sync-glass`, and `theme.sync-dock-animation` accept bounded values and
own the KDE configuration writes; Shell and Settings never invoke `qdbus6` or
`kwriteconfig6`. `theme.apply-system` and `theme.toggle` change only the KDE
color scheme when that tool is available; applying a complete Look-and-Feel
package is a compatibility fallback, because replacing icons and workspace
defaults is outside the light/dark toggle contract.

`theme.sync-dock-animation` accepts `{style:"scale"|"genie"}` as a legacy
appearance preference. It preserves an explicit window-page choice. A legacy
`genie` without a saved choice migrates to KWin Magic Lamp, with
`HideAnimationSelection=genie` and `HideAnimation=none`. The shared
`platform/src/windowanimation/NativeGenie.h` adapter checks support, manages
Magic Lamp/Squash exclusivity, and preserves previous plugin-key values and
presence for restoration when the user chooses None. Missing/unsupported or
load-failed Genie retains the selected `genie` preference and configures
`HideAnimation=scale` with a `NativeGenieFallback` reason. Saved Genie is
rechecked on startup, so support returning recovers the native backend. Explicit
None is not migrated. Failed exclusivity/project-effect changes restore both
configuration and runtime state; rollback failure is reported explicitly.

### Audio output selection

- `audio.outputs` takes `{}` and returns `{available: true, outputs: [{name,
  description, isDefault}]}`. The daemon reads PulseAudio-compatible `pactl`
  JSON (including PipeWire-Pulse); names are stable sink names, not PipeWire
  numeric node IDs. Missing tools/server or malformed replies return an error.
- `audio.output.set-default` takes `{name}` and sets the default sink through
  `pactl set-default-sink`. An unavailable/removed sink returns an error; the
  client re-reads the outputs and default volume after completion. Routing of
  streams explicitly pinned to a device remains owned by the audio server.
- The visible output list refreshes while the control centre is open, including
  device hotplug. Errors remain visible with a click-to-retry action.

`application.launch` takes `{desktopId, urls?, newWindow?, action?}`. `desktopId` names
an installed application entry and `urls` is an optional list the entry opens.
`newWindow: true` asks for an additional window instead of focusing the one the
application already has. Entries that declare
`SingleMainWindow`/`X-GNOME-SingleWindow` are handled first: they keep the
normal launch so the application can focus its only window. For a request
without `urls`, the daemon then prefers an exact `new-window`, `NewWindow` or
`WindowNew` desktop action; private/incognito, blank and profile-window actions
are not treated as generic new windows. If no such action is selected, a
`DBusActivatable` entry whose desktop file may be run is started from the
entry's Exec line through `KIO::DesktopExecParser` and
`KIO::CommandLauncherJob`, because plain D-Bus `Activate` would only raise the
existing window. All other cases keep the normal
`KIO::ApplicationLauncherJob` path. URL requests never select an action; the
Exec fallback still passes the URLs through the parser. `action` is the id of a
desktop action the entry declares, such as `new-private-window`, and runs that
action instead of the application; it cannot be combined with `urls` or
`newWindow: true`. The reply reports
launch acceptance (`started`, `pids`), never window creation. Errors are
`invalid-desktop-id`, `application-not-found`, `invalid-urls`, `too-many-urls`,
`invalid-new-window`, `invalid-action`, `action-not-found`, and
`application-launch-failed`.

`file.launch` and `file.open-kde` always use an ordinary
`KIO::ApplicationLauncherJob`; they never request `newWindow`. A desktop-file
path is resolved and parsed by `KService`; optional file arguments are passed as
URLs. Launch failure is reported through the common response envelope.

`file.search` accepts `{query, limit?}`. The query must be a string of at
most 512 UTF-16 code units without NUL. The integer limit defaults to 40 and
must be in 1–64. The asynchronous, uncached response contains `items`,
`entries` (total indexed children), `limited` (capacity reached) and
`watching` (all directory watches installed). Each item contains the absolute
`path`, base `name`, `directory` flag, `size` in bytes (0 for directories),
`modified` in Unix seconds, a theme `icon` name, and a relevance `score`.
An empty query ranks recent entries. The daemon returns `invalid-payload` for
malformed input and retryable `busy` at 12 outstanding requests. After the
first search on a connection, `file.search-changed` events with an empty
payload signal a batch of filesystem changes. Only visible searches refresh.

Names and paths support case-insensitive words, quoted phrases and `~/`.
Combine terms with `path:"My Folder"`, `ext:pdf`, `type:folder`, `type:file`,
`size:>=1MiB` (binary units), `modified:today`, `modified:2026-01-31` (local
day) or `modified:7d` (rolling days). The daemon indexes metadata in memory
under the configured roots: standard XDG desktop, documents, download, pictures,
music and movies folders by default, plus explicitly selected folders. A root may
resolve through a link or live on another local filesystem. Descendant links,
nested mounts, hidden entries and dependency/build directories are skipped.
No document contents are indexed.

Search responses also include `enabled`, `started`, `roots` (canonical indexed
roots), `skippedRoots` (`{path, reason}` objects), `unreadableDirectories` and
`incomplete`. Reasons are `unavailable`, `unreadable`, `excluded`, or
`unsupported-kernel`. `limited` means capacity was reached; `incomplete` also
covers access/root failures. `watching:false` means updates may require a later
query to trigger the 30-second fallback rebuild. An empty configured scope
returns `enabled:false`, not an error.

`file.search.settings.get` accepts an empty payload and returns
`{useDefaultRoots, folders, defaultFolders, configurationError, status}`.
It does not start indexing. `status` is `{started:false}` before first use or the
latest worker status without `items`; reading it is asynchronous and bounded.
`file.search.settings.set` accepts `{useDefaultRoots:bool, folders:string[]}`;
up to 32 non-hidden absolute folder paths are accepted. NUL, relative paths,
HOME and `/` are rejected. Missing paths may be saved so disconnected disks can
be configured. Duplicate paths are removed. Choices are atomically saved in
`$XDG_CONFIG_HOME/NextKde/search.json` with `version:1`; an active worker receives
new roots in order and emits `file.search-changed`. The reply returns the saved
preferences. Invalid or unwritable settings return `search-settings-failed`.
An unreadable/corrupt preference file disables file indexing and exposes
`configurationError` until the user saves valid choices. Indexes and queries
are never persisted.

`file.reveal` accepts `{path, startupId?}` and sends the selected file or
directory to `org.freedesktop.FileManager1.ShowItems`. Validation, URI escaping
and dispatch acknowledgement follow `file.properties` below.

`file.properties` takes `{paths, startupId?}`. `paths` is an array of 1–256
absolute local paths; every entry must exist or be a symbolic link. Relative
paths, URLs, NULs and invalid array entries are rejected before dispatch. Links
are preserved, including dangling links, and duplicate paths are removed.
`startupId` is an optional activation token of at most 1024 characters.
The daemon asynchronously finds the session's `org.freedesktop.FileManager1`
owner (3-second deadline), activating a provider if needed (5-second deadline),
then sends `ShowItemProperties` with encoded file
URLs. Success is `{queued: true}`: it acknowledges dispatch, not that the dialog
is visible or closed. The daemon does not wait for a modal provider's reply and
does not execute file contents or change default applications. The provider owns
the native dialog and any edits the user makes there. Errors are
`invalid-payload`, `invalid-path`, `properties-unavailable`, and
`properties-failed`. `platform.ping` advertises the operation as a capability.

`file.create-desktop-shortcut` takes `{desktopId}` and creates a symbolic link
named after the installed entry in `QStandardPaths::DesktopLocation`. The
daemon resolves the id through KDE `KService`, falling back to the XDG
applications directories, and accepts application entries only. It never
accepts a caller-supplied source, destination, or file content. The entry must
be an installed `.desktop` file whose name does not start with a dot. An
existing file or link at the destination is left untouched and reported with
`created:false`, making repeated requests idempotent. Errors are
`invalid-desktop-id`, `application-not-found`, `invalid-desktop-entry`,
`desktop-directory-unavailable`, and `shortcut-create-failed`. The shell must
not write desktop files directly; the data service's watcher or an explicit
The [data service](../../docs/DataServiceArchitecture.md) handles `desktop.refresh` to rescan icons.

`file.rename`, `file.transfer`, `file.trash` and `clipboard.set` operate on the
named directory entry itself. Their source paths canonicalise the parent
directory but do not resolve the final component, so renaming, copying, moving
or trashing a shortcut symlink leaves the installed `.desktop` file it points at
untouched. A symlink is not followed to its target by these operations, and
`clipboard.read` returns the entries on the clipboard, not their targets.

Query `file.trash-state` on connection and reconnection for the current home
trash state `{hasItems}`. The daemon coalesces directory changes for 200 ms
and broadcasts `file.trash-changed` with the same payload when the observed
state changes. A query samples immediately and can trigger a broadcast before
its reply. Match replies by `requestId`. Changes that cancel out between
samples produce no event.

### Status panel operations

- `network.applications` (read): returns `{scope: "user-tcp", sockets: [{id, name, pid, rxBytes, txBytes}]}` from `ss -tinpeOH`. Visible-owner TCP counters are sampled per socket before grouping by process name. Local proxy connections may count the same traffic twice. UDP/QUIC, inaccessible owners, and connections closed between samples are excluded. These totals are independent of interface totals.
- `power.profiles` (read): returns `{profiles, activeProfile, degraded}`.
  When `powerprofilesctl` is on `PATH`, the daemon runs `powerprofilesctl list`
  and parses its text. If absent or unable to start (not a nonzero exit), it reads the system D-Bus PowerProfiles
  service, trying `org.freedesktop.UPower.PowerProfiles` at
  `/org/freedesktop/UPower/PowerProfiles` and then `net.hadess.PowerProfiles`
  at `/net/hadess/PowerProfiles`. `Profiles`, `ActiveProfile` and
  `PerformanceDegraded` are read with `org.freedesktop.DBus.Properties.Get`.
  Only `power-saver`, `balanced` and `performance` are returned.
  `PerformanceDegraded` of `no` or an empty string becomes an empty
  `degraded`. If the helper is missing and neither name answers, the
  operation fails with `command-unavailable`.
- `power.battery` (read): takes `{}` and returns `{available, complete, batteries, adapters}`
  from bounded reads of `/sys/class/power_supply/*/uevent` (at most 64 devices,
  16 KiB each). `complete` is false if enumeration is unavailable, exceeds the
  device limit, or any device read fails, is empty/oversized, or lacks a type.
  Incomplete samples must not be used for whole-system battery aggregation or
  pack-specific fields; the Shell falls back to UPower capacity/health instead.
  All online adapter nodes are displayed separately, including nodes without
  telemetry. No helper, system mutation, or caller-supplied path. `batteries`
  contains present system packs with `name`, `model` and optional `energyFullWh`,
  `energyDesignWh`, `chargeFullMah`, `chargeDesignMah`, `powerWatts`, `currentMa`,
  `voltage`, `cycles`, `temperature` (°C). Charge-based energy conversion uses
  design voltage. `adapters` contains online Mains/USB supplies with `name` and
  optional `powerWatts`, `ratedPowerWatts`, `currentMa`, `voltage`. Missing or
  invalid attributes are omitted; zero is a valid measured value. Adapter power
  is never inferred from battery power. The Shell reads on open and every ten
  seconds while open, drops stale replies after close/disconnect, and otherwise
  continues using UPower's event-driven charge/state/time/health data. Multiple
  battery capacities are combined in Wh only; pack-specific voltage, current,
  cycle and temperature fields are unavailable for a combined display.
- `power.profile.set` (write): accepts `{profile: "power-saver" | "balanced" | "performance"}`.
  The same helper-or-D-Bus choice applies. A D-Bus write sets `ActiveProfile`
  with `org.freedesktop.DBus.Properties.Set` on the service that answered the
  read. Reads and writes are asynchronous on both clients, with whole-operation
  deadlines of 2s for reads and 12s for writes (including discovery). No second
  endpoint lookup occurs before Set. System authorization is retained. A helper or D-Bus failure is
  `command-failed`. Success is followed by a readback before the client
  confirms the selected profile.

The optional `ss` helper must be installed for application traffic. Power
profiles use `powerprofilesctl` when it is on `PATH`, and the PowerProfiles
D-Bus API otherwise. Fedora's `tuned-ppd` owns both bus names and does not
ship the helper, so that installation takes the D-Bus path. Missing both the
helper and the service reports an unavailable state. Battery telemetry needs
neither helper; an unavailable or older platform daemon leaves extra metrics
as `—` while UPower charge/state, available capacity, time and health continue
to update. The independent Power settings page uses the same helper-or-D-Bus
choice and observes system D-Bus profile changes on both names; it is
available without a battery or running shell.

### Brightness write outcomes

`display.brightness.set` accepts `payload.percent` (clamped to 0–100) and an
optional `payload.displayId`. The top-level `percent` is accepted for compatibility
only when the payload omits it. Explicit display IDs never fall back to another
backend/device. Without an ID, available KDE displays are written in parallel.
Success includes `result.percent`; KDE multi-display writes additionally return
`result.displays`, an array of `{displayId, ok}` outcomes. If some displays fail,
`ok` is false with code `brightness-partial-failure`; if all fail, the code is
`brightness-display-set-failed`. Those errors include the outcomes in
`error.details.displays` and do not claim that the requested percent was applied
universally. Legacy backend fallback occurs only when no KDE display is available,
not after an advertised display fails. Solid is used before brightnessctl/logind,
except on a secondary seat (`XDG_SEAT` set to anything other than `seat0`): there
no global fallback is used, so `display.brightness.get` reports `available:false`
and `display.brightness.set` fails with `brightness-unavailable` instead of reading
or writing a backlight device that belongs to another seat.
