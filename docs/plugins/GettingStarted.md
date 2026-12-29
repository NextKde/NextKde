# Build your first NextKDE widget

[简体中文](GettingStarted.zh-CN.md) · [Desktop SDK (Chinese)](WidgetSDK.zh-CN.md) · [Dock SDK (Chinese)](DockWidgetSDK.zh-CN.md)

A widget is a QML package. Start with the [clock](../../examples/widgets/org.nextkde.example.clock/). One package supplies an analog clock and a digital clock for the desktop and Dock. You can change the widget without rebuilding the shell.

> **Trust matters.** Even gallery previews run QML inside the shell, with access to user files and the network. Review third-party code before importing it.

## Make the clock your own

1. Copy the **whole clock folder** into your workspace. Rename it with a reverse-domain ID you control, for example `org.example.myclock`.
2. In [metadata.json](../../examples/widgets/org.nextkde.example.clock/metadata.json), replace every `org.nextkde.example.clock` prefix with your ID, including the `.analog` entry. Update the names in both `widgets` and `i18n` so you can find your copy. Keep `sdkVersion` at `1`.
3. The example uses `macos` (Liquid Glass), a `1×1` desktop tile and three Dock units. For a Material desktop, set `style` to `material`. To support both styles, give each variant a distinct ID as in the [Dock clock](../../widgets/org.nextkde.dock.clock/metadata.json).
4. Change `time24h` and `time12h` together in [Snapshot.qml](../../examples/widgets/org.nextkde.example.clock/Snapshot.qml) to customize the gallery sample. [Widget.qml](../../examples/widgets/org.nextkde.example.clock/Widget.qml) reads `host.clock` on the desktop. [Settings.qml](../../examples/widgets/org.nextkde.example.clock/Settings.qml) controls the digital clock's 24-hour setting.

## Package and import

From the parent of your renamed folder, substitute your package ID in this command.

```bash
tar -czf org.example.myclock.tgz org.example.myclock/
```

Open **Settings → Applications and services → Plugins → Import plugin…** and select the `.tgz` or `.tar.gz` archive. Put `metadata.json` at the archive root or one directory below it. Include relative QML dependencies and assets, with no symlinks. Keep the standalone preview tools outside the archive.

Open the widget gallery and look for the names you chose. The preview uses the sample time. A clock placed on the desktop should show local time. If a widget is missing, check the active style, the ID prefix and the entry paths in the import message. For a Dock hover panel, see [Popup.qml](../../widgets/org.nextkde.dock.clock/Popup.qml). For media controls, see the [music example](../../examples/widgets/org.nextkde.example.music/).

## Share a widget

Publish the archive and [release manifest](WidgetSDK.zh-CN.md#81-作者仓库-release-附件格式) on GitHub. For each version, open a pull request in [NextKde/appCatalog](https://github.com/NextKde/appCatalog) with `widgets/<appId>.json` (`format` set to `qml-widget`) and the exact manifest bytes under `releases/`. Include the license, screenshot, supported styles and release link. Users can import the archive directly while the signed catalog is pending.

For standalone Flatpak apps, follow the [application submission guide](https://github.com/NextKde/appCatalog#submit-an-application). For changes to NextKDE itself, see [Development](../Development.md) and [Contributing](../../CONTRIBUTING.md).
