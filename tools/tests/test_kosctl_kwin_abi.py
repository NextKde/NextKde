"""Exercise kosctl qdbus resolution and KWin plugin ABI mismatch checks."""
from pathlib import Path
import os
import shlex
import shutil
import subprocess
import tempfile
import unittest

if __package__:
    from .kosctl_fixture import KosctlCliFixture
else:
    from kosctl_fixture import KosctlCliFixture

TOOLS = Path(__file__).resolve().parents[1]
PROBES = ''.join(f'source {shlex.quote(str(TOOLS / "lib" / path))}\n'
                 for path in ('common.sh', 'diagnostics/kwin.sh', 'deployment/kwin-files.sh'))


class KosctlQdbusAndKWinAbiTests(unittest.TestCase):
    def test_resolve_qdbus_bin_prefers_qdbus6_then_qdbus_qt6(self):
        with tempfile.TemporaryDirectory() as directory:
            bin_dir = Path(directory) / 'bin'
            bin_dir.mkdir()
            qdbus_qt6 = bin_dir / 'qdbus-qt6'
            qdbus_qt6.write_text('#!/bin/sh\nexit 0\n')
            qdbus_qt6.chmod(0o755)

            bash = shutil.which('bash') or '/bin/bash'
            script = PROBES + '\nresolve_qdbus_bin\n'
            fedora_res = subprocess.run(
                [bash, '-euc', script], text=True, capture_output=True,
                env={'PATH': str(bin_dir)})
            self.assertEqual(fedora_res.returncode, 0, fedora_res.stderr)
            self.assertEqual(fedora_res.stdout.strip(), str(qdbus_qt6))

            qdbus6 = bin_dir / 'qdbus6'
            qdbus6.write_text('#!/bin/sh\nexit 0\n')
            qdbus6.chmod(0o755)
            arch_res = subprocess.run(
                [bash, '-euc', script], text=True, capture_output=True,
                env={'PATH': str(bin_dir)})
            self.assertEqual(arch_res.returncode, 0, arch_res.stderr)
            self.assertEqual(arch_res.stdout.strip(), str(qdbus6))

    def test_target_version_does_not_fall_back_to_sdk_header(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fake_kwin = root / 'kwin_wayland'
            fake_kwin.write_text('#!/bin/sh\necho "kwin 6.8.3"\n')
            fake_kwin.chmod(0o755)
            header = root / 'config-kwin.h'
            header.write_text('#define KWIN_PLUGIN_VERSION_STRING "6.7.5"\n')
            script = PROBES + 'detect_kwin_target_version'
            env = {**os.environ, 'KOS_KWIN_CONFIG_HEADER': str(header)}
            for target, expected in ((fake_kwin, '6.8.3'), (root / 'missing', '')):
                with self.subTest(target=target):
                    result = subprocess.run(
                        ['bash', '-euc', script], text=True, capture_output=True,
                        env={**env, 'KOS_KWIN_WAYLAND_BIN': str(target)})
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.strip(), expected)

    def test_sdk_mismatch_stops_staging(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk = root / 'config-kwin.h'
            sdk.write_text('#define KWIN_PLUGIN_VERSION_STRING "6.7.5"\n')
            (root / 'kos-kwin-sdk-header').write_text(f'{sdk}\n')
            script = PROBES
            script += """
build_dir=$BUILD
glass_build_dir=$BUILD/glass
detect_kwin_target_version() { echo 6.8.3; }
cmake() { echo unexpected; }
stage_kwin_plugins
"""
            result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'BUILD': str(root), 'KOS_KWIN_CONFIG_HEADER': '',
                     'KOS_BUILD_KWIN_PLUGINS': 'ON'})
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('6.7.5', result.stderr)
            self.assertIn('6.8.3', result.stderr)
            self.assertFalse((root / 'system-install-stage').exists())
            self.assertNotIn('unexpected', result.stdout)

    def test_staged_effects_reject_conflicts_and_report_unknown(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plugin_dir = root / 'kwin/effects/plugins'
            plugin_dir.mkdir(parents=True)
            glass = plugin_dir / 'glass.so'
            glass.write_bytes(b'\x7fELF\x00org.kde.kwin.EffectPluginFactory6.7.5\x00')
            (plugin_dir / 'kos_bridge.so').write_bytes(b'\x7fELF\x00')
            script = PROBES + 'check_staged_kwin_effects "$STAGE" "$TARGET_KWIN"'
            for target, code in (('6.8.3', 1), ('6.7.5', 0), ('', 0)):
                with self.subTest(target=target):
                    result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True,
                        env={**os.environ, 'STAGE': str(root), 'TARGET_KWIN': target})
                    self.assertEqual(result.returncode, code, result.stderr)
                    self.assertIn('kos_bridge.so: staged ABI comparison unchecked', result.stdout)

    def test_installed_abi_and_current_loading_are_reported_separately(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plugins = root / 'kwin/effects/plugins'
            plugins.mkdir(parents=True)
            effect = plugins / 'glass.so'
            effect.write_bytes(b'\x7fELF\x00org.kde.kwin.EffectPluginFactory6.7.5\x00')
            manifest = root / 'manifest'
            manifest.write_text(f'{effect}\n{plugins / "kos_bridge.so"}\n')
            script = PROBES + """
kwin_manifest=$MANIFEST
detect_kwin_target_version() { echo 6.8.3; }
kwin_session_info() { echo 'KWin version: 6.7.5'; }
kwin_session_dbus() { echo glass; }
report_kwin_effects
"""
            result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'MANIFEST': str(manifest), 'KOS_BUILD_KWIN_PLUGINS': 'ON'})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('glass: installed ABI 6.7.5, target 6.8.3', result.stdout)
            self.assertIn('glass: loaded in current session', result.stdout)
            self.assertIn('kos_bridge: file missing', result.stdout)
            self.assertIn('kos_bridge: not loaded in current session', result.stdout)

    @unittest.skipUnless(shutil.which('kreadconfig6') and shutil.which('kwriteconfig6'),
                         'requires KDE configuration tools')
    def test_install_leaves_live_and_native_effects_alone(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bin_dir = root / 'bin'
            bin_dir.mkdir()
            # Record notifications but use the real KDE tools for reads and writes.
            for name, command in [('kwriteconfig6', 'echo "$@"\nexec "$WRITER" "$@"'),
                                  ('kos-settings', 'echo "$@"')]:
                tool = bin_dir / name
                tool.write_text('#!/bin/sh\n' + command + '\n')
                tool.chmod(0o755)
            env = dict(os.environ, prefix=directory, HOME=directory, XDG_CONFIG_HOME=directory,
                       PATH=f"{bin_dir}:{os.environ['PATH']}", WRITER=shutil.which('kwriteconfig6'))
            script = '\n'.join([
                f'source {shlex.quote(str(TOOLS / "lib/common.sh"))}',
                f'source {shlex.quote(str(TOOLS / "lib/deployment/kwin.sh"))}',
                'remember_blur_state() { :; }',
                'enable_kwin_effects',
            ])
            key = 'kos_dock_window_animationEnabled'
            for enabled in (None, 'true', 'false'):
                config = root / 'kwinrc'
                config.write_text('[Plugins]\nsquashEnabled=true\n'
                                  + (f'{key}={enabled}\n' if enabled else ''))
                result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True, env=env)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"{key}={enabled or 'true'}", config.read_text().splitlines())
                self.assertIn('squashEnabled=true', config.read_text().splitlines())
                self.assertIn('--install-window-defaults', result.stdout)
                self.assertNotRegex(result.stdout, r'--notify|squashEnabled|magiclampEnabled')


class KWinRebuild(KosctlCliFixture):
    def test_kwin_rebuild_requires_plugins_enabled(self):
        res, calls = self.run_cli("kwin-rebuild", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="OFF")
        self.assertEqual(res.returncode, 1)
        self.assertIn('KWin plugin building is disabled', res.stderr)
        self.assertEqual(calls, [])


if __name__ == '__main__':
    unittest.main()
