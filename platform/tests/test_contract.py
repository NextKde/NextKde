#!/usr/bin/env python3
"""Small, dependency-free checks for the versioned platform contracts."""

import json
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]

# The authoritative default shortcut table lives in the Shell's
# ShortcutsService; it must keep referring to every documented target.
SHORTCUTS_SERVICE = ROOT / "shell/desktop/modules/shortcuts/ShortcutsService.qml"
DAEMON = ROOT / "platform/src/daemon"


def platform_sources() -> str:
    return "\n".join(path.read_text() for path in sorted(DAEMON.glob("Platform*.cpp")))


def test_shortcuts_service_defaults() -> None:
    text = SHORTCUTS_SERVICE.read_text()
    ids = re.findall(r'id: "(net\.local\.kos-[^"]+)"', text)
    assert len(ids) == 7, f"expected 7 KOS shortcuts, found {ids}"
    assert len(ids) == len(set(ids))
    for required in (
        "net.local.kos-launcher",
        "net.local.kos-window-switcher",
        "net.local.kos-stage",
    ):
        assert required in ids


def test_platform_contract_mentions_socket_and_errors() -> None:
    text = (ROOT / "shared/contracts/platform.v1.md").read_text()
    assert "kos-platform.sock" in text
    assert "requestId" in text
    assert "retryable" in text
    assert "kwin.layout.update" in text
    for field in ("outputName", "outputRect", "barReservedHeight", "dockRect"):
        assert field in text


def test_literal_shell_operations_have_daemon_handlers() -> None:
    """Every literal platform request in QML must exist in the daemon.

    Keeping this check generic prevents a client-only operation from degrading
    into a startup notification saying "unknown platform operation".
    Dynamic operation names remain covered by their owning feature tests.
    """
    request_patterns = (
        re.compile(r'PlatformClient\.request\(\s*"([^"]+)"'),
        re.compile(r'_platform\(\s*"([^"]+)"'),
    )
    operations: set[str] = set()
    for qml in (ROOT / "shell").rglob("*.qml"):
        text = qml.read_text()
        for pattern in request_patterns:
            operations.update(pattern.findall(text))

    source = platform_sources()
    missing = sorted(
        operation
        for operation in operations
        if f'QStringLiteral("{operation}")' not in source
    )
    assert not missing, f"QML requests unsupported platform operations: {missing}"


def test_application_launch_uses_kde_launcher_without_arbitrary_commands() -> None:
    source = (DAEMON / "PlatformServerApplications.cpp").read_text()
    handler = source[source.index("bool PlatformServer::handleApplication"):]
    assert 'QStringLiteral("application.launch")' in handler
    assert "KService::serviceByStorageId" in handler
    assert "KIO::ApplicationLauncherJob" in handler
    assert 'value(QStringLiteral("desktopId"))' in handler
    assert 'value(QStringLiteral("urls"))' in handler
    launch = handler[handler.index('if (op != QStringLiteral("application.launch"))'):]
    assert 'value(QStringLiteral("command"))' not in launch
    assert 'payload.value(QStringLiteral("command"))' not in handler
    # Widget launch compares daemon-owned inventory with the desktop file; it
    # must not turn that internal command field into a caller-supplied command.
    assert 'service->exec() != result.value(QStringLiteral("command")).toString()' in handler

    # A new-window request may only choose between KIO launchers; it must never
    # let the caller supply argv. The action path stays inside
    # ApplicationLauncherJob, and the D-Bus workaround keeps the entry's own
    # Exec line from the desktop file.
    assert 'value(QStringLiteral("newWindow"))' in launch
    assert 'QStringLiteral("invalid-new-window")' in launch
    assert "NewWindowLaunch::plan(" in launch
    assert "NewWindowLaunch::desktopFileLaunchAllowed(" in launch
    assert "NewWindowLaunch::createJob(" in launch

    # The security and fallback logic lives in its own executable-tested
    # module, but the checks must remain in the daemon build.
    new_window = (DAEMON / "NewWindowLaunch.cpp").read_text()
    assert 'QStringLiteral("run_desktop_files")' in new_window
    assert "KDesktopFile::isAuthorizedDesktopFile" in new_window
    assert "KIO::ApplicationLauncherJob" in new_window
    assert "KIO::DesktopExecParser" in new_window
    assert "KIO::CommandLauncherJob" in new_window
    assert 'QLatin1String("new-window")' in new_window
    assert 'QLatin1String("NewWindow")' in new_window
    assert 'QLatin1String("WindowNew")' in new_window
    assert "SingleMainWindow" in new_window
    assert "X-GNOME-SingleWindow" in new_window

    qml = (ROOT / "shell/desktop/modules/common/AppActionService.qml").read_text()
    assert 'PlatformClient.request("application.launch"' in qml
    assert "function launchNewWindow(application, onFinished)" in qml
    assert "payload.newWindow = true" in qml
    assert "systemd-run" not in qml

    dock = (ROOT / "shell/desktop/modules/dock/DockModelService.qml").read_text()
    assert "AppActionService.launchNewWindow(identity)" in dock

    main = (ROOT / "platform/src/daemon/main.cpp").read_text()
    assert "app.setQuitOnLastWindowClosed(false)" in main
    assert "QCoreApplication::setQuitLockEnabled(false)" in main
    assert "PlatformServer::~PlatformServer()" in (DAEMON / "PlatformServer.cpp").read_text()


def test_kwin_effects_status_distinguishes_unsupported_from_inactive() -> None:
    """The Shell fallback needs both the loaded and supported flags.

    An unsupported effect can be missing or incompatible. An effect the user
    disabled stays supported but not loaded. The fallback must not turn
    unsupported into a conclusive ABI diagnosis.
    """
    source = (DAEMON / "PlatformServerWindows.cpp").read_text()
    handler = source[source.index('if (op == QStringLiteral("kwin.effects.status"))'):]
    handler = handler[:handler.index('if (op == QStringLiteral("kwin.animation.update-targets")')]
    assert 'QStringLiteral("isEffectLoaded")' in handler
    assert 'QStringLiteral("isEffectSupported")' in handler
    assert 'QStringLiteral("glassLoaded")' in handler
    assert 'QStringLiteral("glassSupported")' in handler
    assert 'QStringLiteral("available")' in handler
    contract = (ROOT / "shared/contracts/platform.v1.md").read_text()
    assert "kwin.effects.status" in contract
    assert "glassSupported" in contract

    service = (ROOT / "shell/desktop/modules/common/KWinEffectsService.qml").read_text()
    assert 'PlatformClient.request("kwin.effects.status"' in service
    assert 'summary: I18n.tr("KWin glass effect unavailable")' in service
    assert "Rebuild only if a KWin version mismatch is reported." in service
    assert "plugins do not match this KWin version" not in service
    panel = (ROOT / "shell/desktop/modules/common/LiquidGlassPanel.qml").read_text()
    assert "KWinEffectsService.glassFallbackActive" in panel
    assert "fallbackPlateOpacity" in panel
    assert "backdropItem: root.kwinGlassFallback ? null : root.backdropItem" in panel


def test_theme_toggle_uses_the_safe_palette_path() -> None:
    source = (DAEMON / "PlatformServerTheme.cpp").read_text()
    toggle = source[source.index('if (op == QStringLiteral("theme.toggle"))'):]
    assert "QSettings settings" in toggle
    assert 'QStringLiteral("ColorScheme")' in toggle
    assert 'QStringLiteral("Colors:Window/BackgroundNormal")' in toggle
    assert "auto *reader" not in toggle
    helper = source[source.index("void PlatformServer::applySystemTheme"):]
    assert helper.index("plasma-apply-colorscheme") < helper.index(
        "plasma-apply-lookandfeel"
    )


def test_nightlight_toggle_only_changes_persistent_master_switch() -> None:
    source = (DAEMON / "PlatformServerDisplay.cpp").read_text()
    toggle = source[source.index('if (op == QStringLiteral("nightlight.toggle"))'):]
    toggle = toggle[:toggle.index('if (op == QStringLiteral("display.outputs.get"))')]
    assert 'QStringLiteral("NightColor/Active")' in toggle
    assert 'QStringLiteral("NightColor")' in toggle
    assert 'QStringLiteral("inhibit")' in toggle
    assert 'QStringLiteral("uninhibit")' in toggle
    # The key must be written with KConfig's Notify flag: that is the signal
    # NightLightManager listens for. A plain file write plus /KWin.reconfigure
    # saves the switch but never applies it until the next login.
    assert "KConfigBase::Notify" in toggle
    assert "KSharedConfig::openConfig" in toggle
    assert 'QStringLiteral("reconfigure")' not in toggle
    for key in ("Mode", "NightTemperature", "LatitudeAuto", "LongitudeAuto"):
        assert f'QStringLiteral("NightColor/{key}")' not in toggle


def test_bridge_trace_is_opt_in() -> None:
    source = (ROOT / "platform/src/kwin/KWinBridge.cpp").read_text()
    publish = source[source.index("void publishEvent("):source.index("void publishThumbnailError(")]
    assert 'qEnvironmentVariableIntValue("KOS_PLATFORM_TRACE_EVENTS") == 1' in publish
    assert publish.index("g_eventHandler(event)") < publish.index("if (traceEvents)")
    assert publish.index("if (traceEvents)") < publish.index("QJsonDocument(event).toJson")


def assert_thumbnail_fd_ownership(source: str) -> None:
    """Both ends of the screenshot pipe must have exactly one owner.

    Measured against the shipped binary before this was fixed: every capture
    leaked two descriptors - the drain's read end, and the local write end that
    was duplicated for QDBusUnixFileDescriptor and then never closed (that
    class duplicates what it is handed: Qt 6 setFileDescriptor() calls
    qt_safe_dup()). Two per capture reached RLIMIT_NOFILE after a few hundred
    thumbnails, and glib then aborted the whole daemon on the next thread that
    needed a wakeup pipe.
    """
    body = source[source.index("void captureThumbnail("):]
    body = body[:body.index("static QString normalizeName(")]
    # The capture is dispatched with asyncCall() so a stalled or slow KWin reply
    # cannot block every other bridge request. The message is still marshalled
    # and sent before the call returns (NoBlock defers the reply, not the send),
    # which is what lets the duplicated write end go back at that point.
    call_site = body.index("screenshot.asyncCall(")
    before_call = body[:call_site]
    after_call = body[call_site:]

    assert body.count("::dup(pipeFds[1])") == 1, "one local write end, no more"
    # The failed-dup exit is the only place this side may close either pipe end.
    assert before_call.count("::close(pipeFds[0])") == 1, "failed-dup exit closes the read end"
    assert before_call.count("::close(pipeFds[1])") == 1, "failed-dup exit closes the write end"
    assert "::close(dbusWriteFd)" not in before_call, \
        "the descriptor handed to D-Bus must outlive the call"
    # After the call both of our write ends go back: the pipe end, and the
    # duplicate we made for QDBusUnixFileDescriptor, which only copies it.
    assert after_call.count("::close(pipeFds[1])") == 1, "the pipe write end needs one owner"
    assert after_call.count("::close(dbusWriteFd)") == 1, \
        "the duplicated write end needs one owner"


def test_thumbnail_drain_owns_the_read_descriptor() -> None:
    source = (ROOT / "platform/src/kwin/KWinBridge.cpp").read_text()
    drain = source[source.index("auto pixelsFuture = QtConcurrent::run("):]
    drain = drain[:drain.index("QVariantMap options;")]
    # The loop returns from four branches. Hand-closing the read end on two of
    # them leaked one descriptor per capture, which eventually exhausted
    # RLIMIT_NOFILE and made glib abort the daemon inside a new thread.
    assert drain.count("::close(readFd)") == 1, "the read fd needs exactly one owner"
    assert drain.index("qScopeGuard") < drain.index("return"), "install the guard first"
    assert "::close(readFd);\n                return" not in drain, "no hand-closed exit"


def test_thumbnail_capture_closes_every_descriptor_it_opens() -> None:
    assert_thumbnail_fd_ownership((ROOT / "platform/src/kwin/KWinBridge.cpp").read_text())


def test_thumbnail_memory_is_bounded_and_recent_frames_are_reused() -> None:
    source = (ROOT / "platform/src/kwin/KWinBridge.cpp").read_text()
    assert "kThumbnailFreshMs" in source
    assert "cache-hit" in source
    assert "QtConcurrent::run(&m_thumbnailPool" in source
    assert "m_thumbnailPool.setMaxThreadCount" in source
    assert "QThreadPool::globalInstance()->start" not in source
    assert "image.copy().scaled" not in source
    assert "source.scaled" in source


def test_brightness_targets_one_kde_display() -> None:
    source = (DAEMON / "PlatformServerDisplay.cpp").read_text()
    assert "openScreenBrightness" in source
    assert 'property("DisplaysDBusNames")' in source
    assert 'QStringLiteral("org.kde.ScreenBrightness.Display")' in source
    # Behavior (targeting, partial failures, timeouts and fallback ordering)
    # is exercised by the private-bus kos-platform.brightness fixture.
    setter = source[source.index("class BrightnessWrite"):source.index("QJsonObject readSysfsBrightness()")]
    assert "asyncCall" in setter
    assert "QDBusInterface" not in setter[setter.index("public:"):]
    assert 'payload.value(QStringLiteral("displayId"))' in source


def test_lockscreen_feed_uses_daemon_owned_fixed_destination() -> None:
    """Weather text crosses IPC; paths and atomic publication stay in C++."""
    source = (ROOT
              / "shell/desktop/modules/weather/LockScreenFeedService.qml"
              ).read_text()
    assert 'PlatformClient.request("lockscreen.weather-publish", payload()' in source
    for obsolete in ("StandardPaths.writableLocation", "file.copy", "FileView", "LockFeed.qml"):
        assert obsolete not in source, "the client must not choose or stage a publication path"
    daemon = (DAEMON / "PlatformServerState.cpp").read_text()
    publisher = daemon[daemon.index('if (op == QLatin1String("lockscreen.weather-publish"))'):]
    publisher = publisher[:publisher.index('if (!op.startsWith(QStringLiteral("state.")))')]
    assert 'payload.value(QStringLiteral("path"))' not in publisher
    assert 'QStringLiteral("/plasma/shells/org.kos.desktop/contents/lockscreen")' in publisher
    assert '::open(directory.constData(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)' in publisher
    assert '::openat(dir, temporary.constData()' in publisher
    assert '::renameat(dir, temporary.constData(), dir, "LockFeed.qml")' in publisher
    assert 'QJsonDocument(QJsonArray{value})' in publisher
    assert 'QStringLiteral("theme-unavailable")' in publisher


def test_desktop_shortcut_accepts_only_an_installed_desktop_id() -> None:
    """The Shell names an installed app; the daemon owns both paths."""
    contract = (ROOT / "shared/contracts/platform.v1.md").read_text()
    assert "file.create-desktop-shortcut" in contract

    source = (DAEMON / "PlatformServerFiles.cpp").read_text()
    handler = source[source.index(
        'if (op == QStringLiteral("file.create-desktop-shortcut"))'):]
    handler = handler[:handler.index('if (op == QStringLiteral("file.transfer"))')]
    assert 'payload.value(QStringLiteral("desktopId"))' in handler
    # Destination and source are daemon-owned; no caller path may reach them.
    for key in ("source", "destination", "path", "desktopFile"):
        assert f'payload.value(QStringLiteral("{key}"))' not in handler
    assert "QStandardPaths::DesktopLocation" in handler
    assert "QFile::link" in handler
    assert 'QStringLiteral("created"), false' in handler

    qml = (ROOT / "shell/desktop/modules/common/AppActionService.qml").read_text()
    assert 'PlatformClient.request("file.create-desktop-shortcut"' in qml
    launcher = (ROOT / "shell/desktop/modules/applauncher/AppLauncherWindow.qml").read_text()
    assert '"send-to-desktop"' in launcher


def test_file_operations_do_not_resolve_shortcut_symlinks() -> None:
    """A desktop shortcut must be renamed/moved/trashed as a link."""
    source = (DAEMON / "PlatformServerFiles.cpp").read_text()

    def handler_for(operation: str) -> str:
        start = source.index(f'if (op == QStringLiteral("{operation}")')
        following = re.search(r'\n    if \(op == QStringLiteral\("', source[start + 1:])
        return source[start:start + 1 + following.start()] if following else source[start:]

    for operation in ("file.trash", "file.rename", "file.transfer"):
        assert "cleanEntryPath" in handler_for(operation), operation

    clipboard = (DAEMON / "PlatformServerClipboard.cpp").read_text()
    setter = clipboard[clipboard.index(
        'if (op == QStringLiteral("clipboard.set"))'):]
    setter = setter[:setter.index(
        'if (op == QStringLiteral("clipboard.read"))')]
    assert "cleanEntryPaths" in setter

    paths = (DAEMON / "PlatformPaths.cpp").read_text()
    entry = paths[paths.index("QString cleanEntryPath"):]
    entry = entry[:entry.index("QStringList cleanEntryPaths")]
    # Only the parent is canonicalised; the final entry is appended unchanged.
    assert "const QString canonicalParent = parentInfo.canonicalFilePath();" in entry
    assert "QDir(canonicalParent).filePath(fileName)" in entry
    assert "const QFileInfo entry(result);" in entry


def test_clipboard_preview_contract() -> None:
    """On-demand high-res clipboard previews stay bounded and cleaned up with history/pins."""
    clipboard = (DAEMON / "PlatformServerClipboard.cpp").read_text()
    pins = (DAEMON / "PlatformServerClipboardPins.cpp").read_text()
    assert 'QStringLiteral("clipboard.preview")' in clipboard
    assert "kClipboardPreviewMaxDimension" in clipboard
    assert "clipboardPreviewsDir()" in clipboard
    assert "clipboardPrunePngDir(clipboardPreviewsDir(), keep)" in clipboard
    assert "QDir(clipboardPreviewsDir()).removeRecursively()" in clipboard
    assert 'QStringLiteral(".preview.png")' in pins
    assert "runClipboardPinnedPreview" in pins

    client = (ROOT / "shell/desktop/modules/platform/PlatformClient.qml").read_text()
    assert '"clipboard.preview": true' in client

    service = (ROOT / "shell/desktop/modules/quicksearch/ClipboardService.qml").read_text()
    assert 'PlatformClient.request("clipboard.preview"' in service


if __name__ == "__main__":
    test_shortcuts_service_defaults()
    test_platform_contract_mentions_socket_and_errors()
    test_literal_shell_operations_have_daemon_handlers()
    test_application_launch_uses_kde_launcher_without_arbitrary_commands()
    test_theme_toggle_uses_the_safe_palette_path()
    test_nightlight_toggle_only_changes_persistent_master_switch()
    test_bridge_trace_is_opt_in()
    test_thumbnail_drain_owns_the_read_descriptor()
    test_thumbnail_capture_closes_every_descriptor_it_opens()
    test_thumbnail_memory_is_bounded_and_recent_frames_are_reused()
    test_brightness_targets_one_kde_display()
    test_lockscreen_feed_uses_daemon_owned_fixed_destination()
    test_desktop_shortcut_accepts_only_an_installed_desktop_id()
    test_file_operations_do_not_resolve_shortcut_symlinks()
    test_clipboard_preview_contract()
    print("platform contracts: ok")
