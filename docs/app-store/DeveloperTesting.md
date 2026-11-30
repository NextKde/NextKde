# Local development mode

[简体中文](DeveloperTesting.zh-CN.md) · [Official submission guide](https://github.com/NextKde/appCatalog/blob/main/README.md)

1. Open **Applications and services → Update settings** and turn on **Local development mode**.
2. Return to **Apps** and select **Add** in **Developer mode apps**.
3. Enter the name, application ID, version, Release download URL and SHA-256, then choose a local PNG icon. Use the GitHub Release URL of the `.flatpak` asset, such as `https://github.com/example/notes/releases/download/v1.2.0-rc.1/notes-x86_64.flatpak`. Obtain the digest with `sha256sum notes-x86_64.flatpak`.
4. Select **Try install** or **Try upgrade**. Settings downloads the bundle, verifies its SHA-256, reads the Flatpak app ID, architecture and dependencies, then presents the installation plan for approval.

Use a standalone bundle with the host architecture and the `stable` branch. If the bundle includes an AppStream version, it must match the form. To test an upgrade, choose **Edit** and enter a higher version, URL and digest from the same repository. An upgrade uses the existing installation's app ID, data and signature requirements.

Turning off the mode hides the developer section and keeps its entries and installations. The official catalog and update settings remain available while local development mode is on.
