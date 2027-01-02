"""Exercise the real install/start CLI against private user files and stub services."""
import json
from pathlib import Path
import shutil
import unittest

if __package__:
    from .kosctl_fixture import KosctlCliFixture, ROOT
else:
    from kosctl_fixture import KosctlCliFixture, ROOT


UNITS = "kos-platform.service kos-data.service kos-shell.service"


class UserDeployment(KosctlCliFixture):
    def setUp(self):
        super().setUp()
        home = self.root.parent / "home"
        home.mkdir()
        self.prefix = home / ".local"
        self.config = home / ".config"
        self.addon = home / "custom fcitx/addon/nextkde-inputpanel.conf"
        self.record = self.prefix / "share/kos/release.json"
        self.units = self.config / "systemd/user"
        self.build = Path(self.env["KOS_BUILD_DIR"])
        self.env.update(HOME=str(home), KOS_PREFIX=str(self.prefix), XDG_CONFIG_HOME=str(self.config),
                        XDG_DATA_HOME=str(self.prefix / "share"), XDG_STATE_HOME=str(home / "state"),
                        XDG_RUNTIME_DIR=str(home / "run"), FCITX_DATA_HOME=str(self.addon.parent.parent),
                        KOS_AI_STATE_DIR=str(home / "ai"), KOS_SKIP_SYSTEMD="0",
                        KOS_KWIN_CONFIG_HEADER=str(home / "missing-header"))
        # Only the CLI and its modules need copies. Deployment reads the real templates.
        for name in ("VERSION", "shell", "shared", "apps", "platform", "services", "kwin",
                     "packaging", "tools/deploy", "tools/release"):
            (self.root / name).symlink_to(ROOT / name)

        for name in ("platform/kos-platform", "bin/kos-data-service", "apps/settings/kos-settings",
                     "apps/settings/kos-apps", "apps/settings/kos-app-update-agent",
                     "apps/settings/kos-flatpak-worker", "platform/fcitx-panel/libnextkde-inputpanel.so",
                     "apps/settings/gtk-module/libkos-gtk-window-controls.so",
                     "apps/settings/gtk4-observer/libkos-gtk4-window-controls.so"):
            path = self.build / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("#!/bin/sh\nexit 0\n")
            path.chmod(0o755)
        self.options = self.build / "kos-optional-artifacts"
        self.options.write_text("fcitx=ON\nflatpak=ON\n")
        for name in ("go", "patchelf", "kbuildsycoca6", "pkg-config"):
            self.stub(name, "exit 0")
        self.stub("cmake", r'''
case "$1" in
    -S) mkdir -p "$4" ;;
    --install)
        printf 'stage\n' >> "$CALLS"
        dir="$DESTDIR/usr/lib/qt6/plugins/kwin/effects/plugins"
        mkdir -p "$dir"
        echo stub > "$dir/kos_bridge.so" ;;
esac
''')
        self.stub("kreadconfig6", r'''
if [[ $* == *ShellPackage* && -f "$XDG_CONFIG_HOME/shell-package" ]]; then
    cat "$XDG_CONFIG_HOME/shell-package"
fi
''')
        self.stub("kwriteconfig6", r'''
echo "write $*" >> "$CALLS"
if [[ $* == *ShellPackage* ]]; then
    if [[ ${!#} == --delete ]]; then rm -f "$XDG_CONFIG_HOME/shell-package"
    else echo "${!#}" > "$XDG_CONFIG_HOME/shell-package"; fi
fi
''')
        self.stub("systemctl", r'''
echo "$*" >> "$CALLS"
if [[ $2 == "${FAIL_SERVICE_ACTION:-}" ]]; then exit 73; fi
''')

    def service_actions(self, calls):
        return [c for c in calls if c.startswith("--user ") and
                not c.startswith(("--user show", "--user import-environment"))]

    def test_deploy_only_refreshes_user_qml(self):
        self.stub("uv", 'exit 96')
        settings = self.prefix / "share/kos/settings"
        settings.mkdir(parents=True)
        self.record.write_text("previous")
        result, calls = self.run_cli("deploy")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.config / "quickshell/kos/shell.qml").is_file())
        self.assertTrue((settings / "pages").is_dir())
        self.assertTrue((settings / "components/SettingsItem.qml").is_file())
        self.assertEqual(self.record.read_text(), "previous")
        self.assertFalse(self.units.exists())
        self.assertEqual(calls, [])

    def test_install_registers_units_and_start_restarts_once(self):
        self.remove_modules("deployment/kwin-files.sh", "deployment/kwin.sh", "privilege.sh",
                            "build/kwin.sh", "diagnostics/build.sh", "nix")
        # An unrelated directory left by a previous build cannot select the Nix layout.
        (self.build / "share/kos/settings").mkdir(parents=True)
        result, calls = self.run_cli("install", "--deps=manual")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.service_actions(calls), ["--user daemon-reload", "--user enable " + UNITS])
        for name in UNITS.split():
            self.assertEqual((self.units / name).stat().st_mode & 0o777, 0o644)
        self.assertIn(f"ExecStart={self.bin}/qs ", (self.units / "kos-shell.service").read_text())
        self.assertIn(f"ExecStart={self.prefix}/libexec/kos-data-service",
                      (self.units / "kos-data.service").read_text())
        self.assertEqual(json.loads(self.record.read_text())["dependencyMode"], "manual")
        self.assertNotIn("Installation incomplete", result.stderr)
        self.assertIn(str(self.prefix / "lib/fcitx5/libnextkde-inputpanel"), self.addon.read_text())
        self.assertTrue((self.prefix / "bin/kos-flatpak-worker").is_file())
        self.remove_modules("dependencies", "deployment", "build", "runtime/launch.sh")
        result, calls = self.run_cli("start")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.service_actions(calls), ["--user daemon-reload", "--user enable " + UNITS,
                                                       "--user restart " + UNITS])
        result, calls = self.run_cli("start", FAIL_SERVICE_ACTION="restart")
        self.assertEqual(result.returncode, 73)
        self.assertNotIn("KOS started", result.stdout)
        self.assertFalse(any(c.startswith("write ") for c in calls))

    def test_disabled_targets_ignore_stale_outputs_and_preserve_installed_panel(self):
        self.options.write_text("fcitx=OFF\nflatpak=OFF\n")
        worker = self.prefix / "bin/kos-flatpak-worker"
        library = self.prefix / "lib/fcitx5/libnextkde-inputpanel.so"
        other = self.addon.with_name("other.conf")
        for path in (worker, library, self.addon, other):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("old")
        result, calls = self.run_cli("install", "--deps=manual", KOS_SKIP_SYSTEMD="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.service_actions(calls), [])
        for path in (library, self.addon, other):
            self.assertEqual(path.read_text(), "old")
        self.assertFalse(worker.exists())

    def test_automatic_fallback_does_not_persist_an_explicit_manual_preference(self):
        self.etc_release.write_text("ID=other-linux\n")
        result, calls = self.run_cli("install", "--deps=auto")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Dependencies: manual", result.stdout)
        self.assertEqual(json.loads(self.record.read_text())["dependencyMode"], "auto")
        self.assertFalse(any(c.startswith("sudo ") for c in calls))

    def test_uninstall_removes_units_and_preserves_unrelated_user_state(self):
        result, _ = self.run_cli("install", "--deps=manual")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        state = Path(self.env["XDG_STATE_HOME"]) / "quickshell/kos/preferences"
        state.parent.mkdir(parents=True, exist_ok=True)
        state.write_text("keep")
        other = self.addon.with_name("other.conf")
        other.write_text("keep")
        result, calls = self.run_cli("uninstall")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.service_actions(calls), [
            "--user disable --now kos-shell.service kos-platform.service kos-data.service",
            "--user daemon-reload",
        ])
        for path in (self.record, self.addon, self.prefix / "lib/fcitx5/libnextkde-inputpanel.so",
                     self.config / "quickshell/kos", *(self.units / unit for unit in UNITS.split())):
            self.assertFalse(path.exists(), path)
        self.assertEqual(state.read_text(), "keep")
        self.assertEqual(other.read_text(), "keep")

    def make_nix_result(self):
        # Emulate only the flake result. Use the normal Nix deployment branch.
        store = self.root / "store"
        (self.root / "flake.nix").touch()
        (self.root / "result").symlink_to(store)
        self.stub("nix", '[[ "$1" == build ]]')
        for relative in ("libexec/kos-platform", "libexec/kos-data-service",
                         "bin/kos-settings", "bin/kos-apps", "bin/kos-app-update-agent",
                         "lib/gtk-3.0/modules/libkos-gtk-window-controls.so",
                         "lib/libkos-gtk4-window-controls.so", "lib/fcitx5/libnextkde-inputpanel.so",
                         "share/kos/platform/kwin/window-bridge.js", "share/kos/settings/main.qml",
                         "share/kos/release.json", "share/applications/kos-settings.desktop",
                         "share/applications/org.kos.Platform.desktop", "share/applications/org.kos.Shell.desktop",
                         *("lib/systemd/user/" + unit for unit in UNITS.split())):
            path = store / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(relative)
            path.chmod(0o755)
        (store / "share/kos-desktop").mkdir()
        (store / "share/kos-desktop/shell").symlink_to(ROOT / "shell")
        (store / "share/shared").symlink_to(ROOT / "shared")
        return store

    def test_nix_layout_links_binaries_and_copies_units_and_panel(self):
        self.remove_modules("build", "dependencies", "privilege.sh", "deployment/kwin-files.sh",
                            "deployment/plasma.sh", "deployment/lockscreen.sh")
        store = self.make_nix_result()
        result, calls = self.run_cli("nix", "install")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.service_actions(calls), ["--user daemon-reload", "--user enable " + UNITS])
        self.assertTrue((self.prefix / "libexec/kos-platform").is_symlink())
        self.assertFalse((self.prefix / "bin/kos-flatpak-worker").exists())
        self.assertEqual(self.record.read_text(), "share/kos/release.json")
        self.assertTrue(self.addon.is_file())
        self.assertEqual((self.prefix / "lib/fcitx5/libnextkde-inputpanel.so").read_text(),
                         "lib/fcitx5/libnextkde-inputpanel.so")
        for unit in UNITS.split():
            self.assertFalse((self.units / unit).is_symlink())
            self.assertEqual((self.units / unit).read_text(), "lib/systemd/user/" + unit)
        # A build alone must not redirect already deployed binaries.
        (self.root / "result").unlink()
        (self.root / "result").symlink_to(self.build)
        self.assertEqual((self.prefix / "libexec/kos-platform").resolve(strict=True),
                         store / "libexec/kos-platform")
        result, calls = self.run_cli("nix", "start")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.service_actions(calls), ["--user daemon-reload", "--user enable " + UNITS,
                                                       "--user restart " + UNITS])

    def test_nixos_preflight_preserves_previous_release_and_skips_system_writes(self):
        store = self.make_nix_result()
        (self.root.parent / "NIXOS").touch()
        self.record.parent.mkdir(parents=True)
        self.record.write_text("previous")
        (store / "lib/systemd/user/kos-shell.service").unlink()
        result, calls = self.run_cli("install", KOS_BUILD_KWIN_PLUGINS="ON")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Missing build artifact:", result.stderr)
        self.assertIn("kos-shell.service", result.stderr)
        self.assertEqual(calls, [])
        self.assertEqual(self.record.read_text(), "previous")
        self.assertFalse(self.units.exists())

    def test_missing_enabled_worker_leaves_previous_install_untouched(self):
        self.record.parent.mkdir(parents=True)
        self.record.write_text("previous")
        (self.build / "apps/settings/kos-flatpak-worker").unlink()
        result, calls = self.run_cli("install", "--deps=manual")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Missing build artifact:", result.stderr)
        self.assertIn("kos-flatpak-worker", result.stderr)
        self.assertEqual(self.record.read_text(), "previous")
        self.assertEqual(self.service_actions(calls), [])

    def test_invalid_plugin_manifest_stops_before_replacing_user_files(self):
        self.record.parent.mkdir(parents=True)
        self.record.write_text("previous")
        manifest = self.record.with_name("kwin-system-files.manifest")
        manifest.write_text("/usr/bin/unrelated\n")
        result, calls = self.run_cli("install", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unsafe manifest entry", result.stderr)
        self.assertEqual(self.record.read_text(), "previous")
        self.assertEqual(manifest.read_text(), "/usr/bin/unrelated\n")
        self.assertFalse(self.units.exists())
        self.assertFalse(any(c.startswith(("sudo ", "write ")) for c in calls))

    def test_missing_service_template_preserves_runtime_and_record(self):
        self.record.parent.mkdir(parents=True)
        self.record.write_text("previous")
        runtime = self.config / "quickshell/kos/shell.qml"
        runtime.parent.mkdir(parents=True)
        runtime.write_text("previous runtime")
        # Replace only the fixture's symlink. Never edit the source templates.
        services = self.root / "services"
        services.unlink()
        (services / "data-service").mkdir(parents=True)
        result, calls = self.run_cli("install", "--deps=manual")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("kos-data.service.in", result.stderr)
        self.assertEqual(runtime.read_text(), "previous runtime")
        self.assertEqual(self.record.read_text(), "previous")
        self.assertEqual(self.service_actions(calls), [])
        self.assertFalse((Path(self.env["XDG_STATE_HOME"]) / "kos/install-backups").exists())

    def test_copy_failure_stops_before_system_install_takeover_or_stamp(self):
        self.stub("cp", r'''
if [[ ${!#} == "$KOS_PREFIX/share/shared/qml/" ]]; then exit 72; fi
exec "$REAL_CP" "$@"
''')
        result, calls = self.run_cli("install", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON",
                                     REAL_CP=shutil.which("cp"))
        self.assertEqual(result.returncode, 72, result.stdout + result.stderr)
        self.assertIn("stage", calls)
        self.assertTrue((self.prefix / "bin/kos-settings").exists())
        self.assertEqual(self.service_actions(calls), [])
        self.assertFalse(any(c.startswith(("sudo ", "write ")) for c in calls), calls)
        self.assertFalse((self.prefix / "share/kos/kwin-system-files.manifest").exists())
        self.assertFalse((self.prefix / "share/plasma/shells/org.kos.desktop").exists())
        self.assertFalse(self.record.exists())

    def test_failed_enable_prevents_desktop_takeover_and_record(self):
        result, calls = self.run_cli("install", "--deps=manual", FAIL_SERVICE_ACTION="enable")
        self.assertEqual(result.returncode, 73, result.stdout + result.stderr)
        self.assertFalse(any(c.startswith("write ") for c in calls), calls)
        self.assertFalse(self.record.exists())

    def test_failed_qml_deployment_never_takes_over_desktop(self):
        self.stub("python3", r'''
if [[ $1 == */deploy-shell-qml.py && $2 == deploy ]]; then
    echo "QML deployment failed" >&2
    exit 74
fi
exec "$REAL_PYTHON" "$@"
''')
        result, calls = self.run_cli("install", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON",
                                     REAL_PYTHON=shutil.which("python3"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("QML deployment failed", result.stderr)
        self.assertEqual(self.service_actions(calls), [])
        self.assertFalse(any(c.startswith(("write ", "sudo ")) for c in calls))
        self.assertFalse((self.prefix / "share/plasma").exists())
        self.assertFalse(self.record.exists())

    def test_denied_plugin_authorization_stops_before_takeover_and_stamp(self):
        self.record.parent.mkdir(parents=True)
        self.record.write_text("previous")
        result, calls = self.run_cli("install", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON",
                                     KOS_SUDO_ASKPASS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("sudo authorization failed", result.stderr)
        self.assertIn("retry ./tools/kosctl install --deps=manual", result.stderr)
        self.assertLess(calls.index("stage"), calls.index("--user enable " + UNITS))
        self.assertLess(calls.index("--user enable " + UNITS), calls.index("sudo -A -n true"))
        self.assertEqual(calls[-1], "sudo -A -v")
        self.assertFalse(any(c.startswith("write ") for c in calls))
        self.assertFalse((self.prefix / "share/plasma").exists())
        self.assertFalse((self.record.parent / "kwin-system-files.manifest").exists())
        self.assertFalse(self.record.exists())
        backups = Path(self.env["XDG_STATE_HOME"]) / "kos/install-backups"
        records = list(backups.glob("*/release.json"))
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0].read_text(), "previous")


if __name__ == "__main__":
    unittest.main()
