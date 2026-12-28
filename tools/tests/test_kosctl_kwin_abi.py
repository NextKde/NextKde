"""Exercise kosctl qdbus resolution and KWin plugin ABI mismatch checks."""
from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile
import unittest

SOURCE = (Path(__file__).resolve().parents[1] / 'kosctl').read_text()


def function(name):
    return re.search(r'^' + name + r'\(\) \{.*?^\}', SOURCE, re.M | re.S).group()


class KosctlQdbusAndKWinAbiTests(unittest.TestCase):
    def test_resolve_qdbus_bin_prefers_qdbus6_then_qdbus_qt6(self):
        with tempfile.TemporaryDirectory() as directory:
            bin_dir = Path(directory) / 'bin'
            bin_dir.mkdir()
            qdbus_qt6 = bin_dir / 'qdbus-qt6'
            qdbus_qt6.write_text('#!/bin/sh\nexit 0\n')
            qdbus_qt6.chmod(0o755)

            bash = shutil.which('bash') or '/bin/bash'
            script = function('resolve_qdbus_bin') + '\nresolve_qdbus_bin\n'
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

    def test_detect_running_kwin_version_and_header_fallback(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fake_kwin = root / 'kwin_wayland'
            fake_kwin.write_text('#!/bin/sh\necho "kwin 6.8.3"\n')
            fake_kwin.chmod(0o755)
            header = root / 'config-kwin.h'
            header.write_text('#define KWIN_PLUGIN_VERSION_STRING "6.7.5"\n')

            script = '\n'.join([
                function('detect_kwin_header_version'),
                function('detect_running_kwin_version'),
                'detect_running_kwin_version',
            ])
            res = subprocess.run(
                ['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'KOS_KWIN_WAYLAND_BIN': str(fake_kwin),
                     'KOS_KWIN_CONFIG_HEADER': str(header)})
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stdout.strip(), '6.8.3')

            fallback_res = subprocess.run(
                ['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'KOS_KWIN_WAYLAND_BIN': str(root / 'missing'),
                     'KOS_KWIN_CONFIG_HEADER': str(header)})
            self.assertEqual(fallback_res.returncode, 0, fallback_res.stderr)
            self.assertEqual(fallback_res.stdout.strip(), '6.7.5')

    def test_installed_kwin_plugin_abi_mismatches_detects_stale_and_clean(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plugins_dir = root / 'usr/lib64/qt6/plugins/kwin/effects/plugins'
            plugins_dir.mkdir(parents=True)
            glass = plugins_dir / 'glass.so'
            bridge = plugins_dir / 'kos_bridge.so'
            glass.write_bytes(b'\x7fELF\x00org.kde.kwin.EffectPluginFactory6.7.5\x00')
            bridge.write_bytes(b'\x7fELF\x00org.kde.kwin.EffectPluginFactory6.7.5\x00')
            manifest = root / 'kwin-system-files.manifest'
            manifest.write_text(f'{glass}\n{bridge}\n/usr/share/locale/pt_BR/LC_MESSAGES/kwin_effects_glass.mo\n')

            script = '\n'.join([
                f'kwin_manifest="{manifest}"',
                function('read_kwin_effect_plugin_abi'),
                function('installed_kwin_plugin_abi_mismatches'),
                'installed_kwin_plugin_abi_mismatches "$TARGET_KWIN"',
            ])
            mismatch = subprocess.run(
                ['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'TARGET_KWIN': '6.8.3'})
            self.assertEqual(mismatch.returncode, 0, mismatch.stderr)
            self.assertEqual(mismatch.stdout.splitlines(), ['glass:6.7.5', 'kos_bridge:6.7.5'])

            clean = subprocess.run(
                ['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'TARGET_KWIN': '6.7.5'})
            self.assertEqual(clean.returncode, 0, clean.stderr)
            self.assertEqual(clean.stdout.strip(), '')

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
            script = '\n'.join(['remember_blur_state() { :; }',
                                function('enable_kwin_effects'), 'enable_kwin_effects'])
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

    def test_kwin_rebuild_requires_plugins_enabled(self):
        # The rebuild subcommand must refuse to run when KWin plugin building is
        # disabled rather than silently configuring a tree without the effect
        # components (which `cmake --install --component kwin_plugins` would
        # then find empty).
        script = '\n'.join([
            function('kwin_plugins_enabled'),
            function('kwin_rebuild'),
            'kwin_rebuild',
        ])
        res = subprocess.run(
            ['bash', '-euc', script], text=True, capture_output=True,
            env={**os.environ, 'KOS_BUILD_KWIN_PLUGINS': 'OFF'})
        self.assertEqual(res.returncode, 1)
        self.assertIn('KWin plugin building is disabled', res.stderr)

    def test_cancelling_waits_until_the_plugins_are_replaced(self):
        # Ctrl+C and Cancel in Settings signal the whole process group. Stopping
        # between `rm` and `cp` would leave the next session without effects.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bin_dir = root / 'bin'
            bin_dir.mkdir()
            system = root / 'usr'
            plugin = system / 'lib/qt6/plugins/kwin/effects/plugins/kos_bridge.so'
            plugin.parent.mkdir(parents=True)
            plugin.write_text('old')
            manifest = root / 'manifest'
            manifest.write_text(f'{plugin}\n')
            for name, body in {
                'cmake': f'mkdir -p "$DESTDIR{plugin.parent}"; '
                         f'printf new > "$DESTDIR{plugin}"',
                # The signal arrives while the old files are being removed.
                'sudo': '"$@"; [[ $1 != rm ]] || { kill -TERM 0; sleep 0.2; }',
            }.items():
                path = bin_dir / name
                path.write_text(f'#!/usr/bin/env bash\n{body}\n')
                path.chmod(0o755)
            script = '\n'.join([
                'kwin_plugins_enabled() { :; }',
                'is_nixos() { return 1; }',
                'enable_kwin_effects() { :; }',
                'warn_replaced_decoration_selected() { :; }',
                function('kos_sudo'),
                function('install_kwin_plugins'),
                'install_kwin_plugins',
                'kill -TERM 0; sleep 5',
            ])
            res = subprocess.run(
                ['bash', '-euc', script], text=True, capture_output=True,
                start_new_session=True,
                env={**os.environ, 'PATH': f'{bin_dir}:{os.environ["PATH"]}',
                     'build_dir': str(root / 'build'),
                     'glass_build_dir': str(root / 'build/glass'),
                     'kwin_system_prefix': str(system),
                     'kwin_manifest': str(manifest)})
            self.assertTrue(plugin.exists(), res.stderr)
            self.assertEqual(plugin.read_text(), 'new')
            self.assertIn('Installed and enabled', res.stdout)
            # Afterwards the same signal ends the script again.
            self.assertEqual(res.returncode, -15, res.stderr)


if __name__ == '__main__':
    unittest.main()
