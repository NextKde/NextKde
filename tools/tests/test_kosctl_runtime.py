"""Exercise launch and flake commands without starting a desktop or invoking Nix."""
from pathlib import Path
import socket
import tempfile
import unittest

if __package__:
    from .kosctl_fixture import KosctlCliFixture
else:
    from kosctl_fixture import KosctlCliFixture


class LaunchCommands(KosctlCliFixture):
    def setUp(self):
        super().setUp()
        # Keep AF_UNIX paths short even when the checkout or TMPDIR is long.
        runtime = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(runtime.cleanup)
        self.runtime = Path(runtime.name)
        self.env.update(XDG_RUNTIME_DIR=runtime.name, QSG_RHI_BACKEND="",
                        QML_IMPORT_PATH="/custom imports", QML2_IMPORT_PATH="/legacy")
        self.build = Path(self.env["KOS_BUILD_DIR"])
        self.shell = str(self.root / "shell")
        self.settings = self.build / "apps/settings/kos-settings"
        self.installed = f"{self.root}/config/quickshell/kos:{self.root}/prefix/lib/qt6/qml"
        self.source = f"{self.build}/qml:{self.shell}:{self.installed}"
        self.stub("qs", r'''
printf '%s\n' qs "$@" >> "$CALLS"
printf '%s\n' "$QML_IMPORT_PATH" "$QML2_IMPORT_PATH" "$QSG_RHI_BACKEND"
exit "${QS_EXIT:-0}"
''')
        self.stub("systemctl", 'echo systemctl >> "$CALLS"; exit 99')

    def add_socket(self, name):
        with socket.socket(socket.AF_UNIX) as sock:
            sock.bind(str(self.runtime / f"kos-{name}.sock"))

    def test_source_and_installed_use_distinct_launch_paths(self):
        self.remove_modules("dependencies", "diagnostics", "deployment", "build", "nix",
                            "runtime/services.sh", "privilege.sh")
        backend = self.root / "config/kos/render-backend"
        backend.parent.mkdir(parents=True)
        backend.write_text("opengl\n")
        result, calls = self.run_cli("run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ["qs", "-p", self.shell])
        self.assertEqual(result.stdout.splitlines(), [self.source + ":/custom imports:/legacy"] * 2 + ["opengl"])
        result, calls = self.run_cli("run", "installed", QML2_IMPORT_PATH="/custom imports",
                                     QSG_RHI_BACKEND="vulkan", QS_EXIT="41")
        self.assertEqual(result.returncode, 41)
        self.assertEqual(calls, ["qs", "-c", "kos"])
        self.assertEqual(result.stdout.splitlines(), [self.installed + ":/custom imports"] * 2 + ["vulkan"])
        self.assertFalse(self.build.exists())

    def test_dev_requires_both_services_and_only_replaces_the_source_shell(self):
        self.add_socket("platform")
        result, calls = self.run_cli("dev")
        self.assertEqual(result.returncode, 1)
        self.assertIn("kos-data.service", result.stderr)
        self.assertEqual(calls, [])
        self.add_socket("data")
        for args in (("dev",), ("dev", "shell")):
            with self.subTest(args=args):
                result, calls = self.run_cli(*args)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls, ["qs", "-p", self.shell, "kill", "qs", "-p", self.shell])
                self.assertIn(self.source + ":/custom imports:/legacy", result.stdout)
        self.assertFalse(self.build.exists())

    def test_settings_uses_the_matching_build_and_checkout_with_only_platform(self):
        result, calls = self.run_cli("dev", "settings")
        self.assertEqual(result.returncode, 1)
        self.assertIn(str(self.settings), result.stderr)
        self.settings.parent.mkdir(parents=True)
        self.settings.write_text('#!/bin/bash\nprintf "%s\\n" "$0" "$KOS_SHELL_DIR" '
                                 '"$QML_IMPORT_PATH" "$QML2_IMPORT_PATH" >> "$CALLS"\nexit 42\n')
        self.settings.chmod(0o755)
        result, calls = self.run_cli("dev", "settings")
        self.assertEqual(result.returncode, 1)
        self.assertIn("kos-platform.sock", result.stderr)
        self.assertEqual(calls, [])
        self.add_socket("platform")
        result, calls = self.run_cli("dev", "settings", KOS_SHELL_DIR="/unrelated")
        self.assertEqual(result.returncode, 42, result.stderr)
        self.assertEqual(calls, [str(self.settings), self.shell] + [self.source + ":/custom imports:/legacy"] * 2)
        for path in (self.settings, self.root / "apps/settings", self.shell, self.runtime / "kos-platform.sock"):
            self.assertIn(str(path), result.stdout)

    def test_app_and_button_dispatch_preserve_arguments(self):
        script = self.root / "tools/install-apps.sh"
        script.write_text('#!/bin/bash\nprintf "%s\\n" "$@" >> "$CALLS"\nexit 32\n')
        script.chmod(0o755)
        args = ["--app", "calendar", "--version", "a b", "--backend=source"]
        result, calls = self.run_cli("install", "apps", *args)
        self.assertEqual(result.returncode, 32)
        self.assertEqual(calls, args)
        integration = self.root / "tools/integration"
        integration.mkdir()
        for command, file, args in (
            ("gtk-buttons", "gtk-window-buttons.py", ["adapt", "example", "--title", "two words *"]),
            ("firefox-buttons", "firefox_buttons.py", ["install", "--profile", "my profile"]),
        ):
            (integration / file).write_text("import sys\nprint(*sys.argv[1:], sep='\\n')\n")
            result, calls = self.run_cli(command, *args)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.splitlines(), args)
            self.assertEqual(calls, [])


class NixCommands(KosctlCliFixture):
    def setUp(self):
        super().setUp()
        self.stub("nix", 'printf "%s\\n" "$@" >> "$CALLS"; exit "${NIX_EXIT:-0}"')
        self.flake = self.root / "flake.nix"
        self.flake.touch()
        self.build_args = ["build", "--impure", f"{self.root}#packages.x86_64-linux.kos-desktop",
                           "--out-link", str(self.root / "result")]

    def test_build_and_shell_forward_the_checkout_as_one_argument(self):
        for action, args in (("build", self.build_args), ("shell", ["develop", str(self.root), "--impure"])):
            result, calls = self.run_cli("nix", action)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(calls, args)
        self.assertFalse((self.root / "prefix").exists())

    def test_install_never_deploys_after_failed_build_or_missing_result(self):
        result, calls = self.run_cli("nix", "install", NIX_EXIT="71")
        self.assertEqual(result.returncode, 71)
        self.assertEqual(calls, self.build_args)
        result, calls = self.run_cli("nix", "install")
        self.assertEqual(result.returncode, 1)
        self.assertIn("result symlink not found", result.stderr)
        self.assertEqual(calls, self.build_args)
        self.assertFalse((self.root / "prefix").exists())

    def test_status_is_read_only_and_reports_only_deployed_units(self):
        self.remove_modules("dependencies", "diagnostics", "deployment", "build", "runtime", "privilege.sh")
        self.flake.unlink()
        unit = self.root / "config/systemd/user/kos-data.service"
        unit.parent.mkdir(parents=True)
        unit.touch()
        (self.root / "result").symlink_to(self.bin)
        result, calls = self.run_cli("nix-status")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, [])
        self.assertIn(f"{self.root}/result -> {self.bin}", result.stdout)
        self.assertIn("kos-data.service deployed", result.stdout)
        self.assertIn("kos-shell.service not deployed", result.stdout)
        (self.root / "result").unlink()
        (self.root / "result").symlink_to(self.root / "missing")
        result, calls = self.run_cli("nix-status")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("broken build result", result.stdout)
        self.assertEqual(calls, [])
        self.assertFalse((self.root / "build").exists())

    def test_nixos_never_rebuilds_system_plugins_in_the_checkout(self):
        (self.root.parent / "NIXOS").touch()
        self.remove_modules("build", "deployment", "runtime", "diagnostics", "privilege.sh")
        for mode in ("auto", "manual"):
            result, calls = self.run_cli("kwin-rebuild", f"--deps={mode}", KOS_BUILD_KWIN_PLUGINS="ON")
            self.assertEqual(result.returncode, 1)
            self.assertIn("NixOS flake", result.stderr)
            self.assertEqual(calls, [])
        self.assertFalse((self.root / "build").exists())

    def test_missing_modules_and_invalid_subcommands_stop_before_work(self):
        for args in ((), ("dev", "other"), ("nix",), ("nix", "other")):
            result, calls = self.run_cli(*args)
            self.assertEqual(result.returncode, 2)
            self.assertIn("Usage:", result.stderr)
            self.assertEqual(calls, [])
        for module, args in (("runtime/launch.sh", ("run",)), ("nix/flake.sh", ("nix", "build"))):
            path = self.root / "tools/lib" / module
            source = path.read_text()
            path.unlink()
            result, calls = self.run_cli(*args)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(str(path), result.stderr)
            self.assertEqual(calls, [])
            path.write_text(source)
        self.assertFalse((self.root / "build").exists())


if __name__ == "__main__":
    unittest.main()
