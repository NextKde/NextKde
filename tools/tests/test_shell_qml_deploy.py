"""Installer regressions: real file copies in temporary trees, no Shell launch."""
import importlib.util
import os
from pathlib import Path
import pty
import re
import shutil
import shlex
import signal
import stat
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('deploy_shell', ROOT / 'tools/deploy/deploy-shell-qml.py')
DEPLOY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(DEPLOY)
KOSCTL = (ROOT / 'tools/kosctl').read_text()
ALIASES = [Path('shared/qml') / n for n in ('controls', 'foundation', 'i18n')]
ALIASES += [Path('Kos/Ui') / n for n in DEPLOY.MODULES]
ALIASES += [Path('shared/Icons'), Path('Kos/Icons')]


def function(name):
    return re.search(r'^' + name + r'\(\) \{.*?^\}', KOSCTL, re.M | re.S).group()


def service_section(unit):
    return re.search(r'^\[Service\]\n(.*?)(?=^\[|\Z)', unit, re.M | re.S).group(1)


class ShellDeployment(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.project = self.root / 'source'
        self.shell = self.project / 'shell'
        self.shared = self.project / 'shared/qml'
        self.output = self.root / 'installed'
        shutil.copytree(ROOT / 'shell', self.shell, symlinks=True)
        shutil.copytree(ROOT / 'shared/qml', self.shared)
        shutil.copytree(ROOT / 'shared/Icons', self.shared.parent / 'Icons')

    def damage_aliases(self, kind):
        for alias in ALIASES:
            target = self.shell / alias
            if target.is_symlink() or target.is_file():
                target.unlink()
            elif target.exists():
                shutil.rmtree(target)
            if kind == 'directory':
                target.mkdir()
            elif kind == 'file':
                target.write_text('../../../shared/qml/' + target.name)
            elif kind == 'dangling':
                target.symlink_to('/nonexistent/kos-fixture')

    def assert_materialized(self):
        DEPLOY.check_installed(self.output)
        self.assertEqual((self.output / 'shared/Icons/NextKdeIcons.ttf').read_bytes(),
                         (self.shared.parent / 'Icons/NextKdeIcons.ttf').read_bytes())
        self.assertEqual((self.output / 'Kos/Icons').resolve(),
                         (self.output / 'shared/Icons').resolve())
        for name in DEPLOY.MODULES:
            for base in (self.output / 'shared/qml', self.output / 'Kos/Ui'):
                self.assertFalse((base / name).is_symlink())
                self.assertEqual((base / name / 'qmldir').read_bytes(),
                                 (self.shared / name / 'qmldir').read_bytes())
        for name in ('I18n.qml', 'ZhCatalog.mjs', 'PtBrCatalog.mjs', 'SystemLanguage.mjs'):
            self.assertEqual((self.output / 'shared/qml/i18n' / name).read_bytes(),
                             (self.shared / 'i18n' / name).read_bytes())
        splash_policy = self.output / 'splash/SplashBackgroundPolicy.mjs'
        self.assertFalse(splash_policy.is_symlink())
        self.assertEqual(splash_policy.read_bytes(),
                         (self.shared / 'foundation/SplashBackgroundPolicy.mjs').read_bytes())

    def test_source_alias_variants(self):
        for kind in ('original', 'directory', 'file', 'dangling', 'missing'):
            with self.subTest(kind=kind):
                if kind != 'original':
                    self.damage_aliases(kind)
                DEPLOY.deploy(self.shell, self.shared, self.output)
                self.assert_materialized()

    def test_packaged_real_directories_and_new_module(self):
        self.damage_aliases('directory')
        extra = self.shared / 'future'
        extra.mkdir()
        (extra / 'Extra.qml').write_text('import QtQuick\nItem {}\n')
        (extra / 'qmldir').write_text('Extra 1.0 Extra.qml\n')
        DEPLOY.deploy(self.shell, self.shared, self.output)
        self.assert_materialized()
        self.assertTrue((self.output / 'shared/qml/future/Extra.qml').is_file())

    def test_shell_unit_stops_through_graceful_ipc(self):
        unit = (ROOT / 'packaging/systemd/kos-shell.service.in').read_text()
        service = service_section(unit)
        stop = re.search(r'^ExecStop=(.*)$', service, re.M).group(1)
        self.assertEqual(
            stop,
            "-/bin/sh -c '@QS_EXEC@ kill --pid \"$MAINPID\" || true; "
            "while [ -n \"$MAINPID\" ] && kill -0 \"$MAINPID\" 2>/dev/null; "
            "do sleep 0.1; done'")
        self.assertRegex(service, r'(?m)^TimeoutStopSec=10s$')

    def test_shell_unit_waits_when_quickshell_kill_returns_early(self):
        unit = (ROOT / 'packaging/systemd/kos-shell.service.in').read_text()
        service = service_section(unit)
        stop = re.search(r'^ExecStop=(.*)$', service, re.M).group(1)
        fake_qs = self.root / 'qs-0.3.0'
        fake_qs.write_text('#!/bin/sh\nkill -TERM "$3"\n')
        fake_qs.chmod(0o755)
        ready = self.root / 'ready'
        pidfile = self.root / 'pid'
        reaper = self.root / 'reaper.sh'
        reaper.write_text("""#!/bin/sh
/bin/sh -c 'trap "sleep 0.4; exit 0" TERM; : > "$READY"; while :; do sleep 0.05; done' &
child=$!
printf '%s\n' "$child" > "$PIDFILE"
wait "$child"
""")
        reaper.chmod(0o755)
        helper = subprocess.Popen(
            [str(reaper)],
            env={**os.environ, 'READY': str(ready), 'PIDFILE': str(pidfile)},
            start_new_session=True,
        )
        target_pid = None
        try:
            deadline = time.monotonic() + 2
            while (not ready.exists() or not pidfile.exists()) and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertTrue(ready.exists(), 'fixture process did not install its TERM trap')
            self.assertTrue(pidfile.exists(), 'fixture process did not publish its PID')
            target_pid = int(pidfile.read_text())
            command = shlex.split(stop[1:].replace('@QS_EXEC@', str(fake_qs)))
            subprocess.run(
                command,
                env={**os.environ, 'MAINPID': str(target_pid)},
                check=True,
                timeout=5,
            )
            with self.assertRaises(ProcessLookupError,
                                   msg='ExecStop returned before the main process exited'):
                os.kill(target_pid, 0)
        finally:
            try:
                os.killpg(helper.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            helper.wait(timeout=2)

    def test_start_does_not_prestart_units_before_restart(self):
        start_all = function('start_all')
        self.assertNotIn('systemctl --user enable --now', start_all)
        enable = 'systemctl --user enable "${kos_units[@]}"'
        restart = 'systemctl --user restart "${kos_units[@]}"'
        self.assertLess(start_all.index(enable), start_all.index(restart))
        self.assertNotRegex(start_all, r'systemctl --user start(?:\s|$)')

    def test_readonly_packaged_input(self):
        for path in [self.shell, *self.shell.rglob('*')]:
            if not path.is_symlink():
                path.chmod(0o555 if path.is_dir() else 0o444)
        try:
            DEPLOY.deploy(self.shell, self.shared, self.output)
            self.assert_materialized()
        finally:
            for path in [self.shell, *self.shell.rglob('*')]:
                if not path.is_symlink():
                    path.chmod(0o755 if path.is_dir() else 0o644)

    def test_missing_canonical_files_preserves_previous_installation(self):
        self.output.mkdir()
        sentinel = self.output / 'old-runtime'
        sentinel.write_text('preserve')
        for relative in ('i18n/qmldir', 'i18n/I18n.qml', 'i18n/ZhCatalog.mjs', 'foundation/KosButton.qml'):
            with self.subTest(relative=relative):
                target = self.shared / relative
                data = target.read_bytes()
                target.unlink()
                with self.assertRaises(ValueError):
                    DEPLOY.deploy(self.shell, self.shared, self.output)
                self.assertEqual(sentinel.read_text(), 'preserve')
                target.write_bytes(data)

    def test_post_copy_check_precedes_destination_replacement(self):
        self.output.mkdir()
        (self.output / 'old-runtime').write_text('preserve')
        with patch.object(DEPLOY, 'check_installed', side_effect=ValueError('copy incomplete')):
            with self.assertRaises(ValueError):
                DEPLOY.deploy(self.shell, self.shared, self.output)
        self.assertTrue((self.output / 'old-runtime').is_file())

    def test_missing_font_preserves_previous_installation(self):
        self.output.mkdir()
        (self.output / 'old-runtime').write_text('preserve')
        (self.shared.parent / 'Icons/NextKdeIcons.ttf').unlink()
        with self.assertRaises(ValueError):
            DEPLOY.deploy(self.shell, self.shared, self.output)
        self.assertTrue((self.output / 'old-runtime').is_file())

    def test_preflight_precedes_runtime_cleanup(self):
        tools = self.project / 'tools/deploy'
        tools.mkdir(parents=True)
        shutil.copy2(ROOT / 'tools/deploy/deploy-shell-qml.py', tools)
        build = self.root / 'build'
        for name in ('platform/kos-platform', 'bin/kos-data-service', 'apps/settings/kos-settings',
                     'apps/settings/kos-apps', 'apps/settings/kos-flatpak-worker',
                     'apps/settings/kos-app-update-agent',
                     'apps/settings/gtk-module/libkos-gtk-window-controls.so',
                     'apps/settings/gtk4-observer/libkos-gtk4-window-controls.so',
                     'platform/fcitx-panel/libnextkde-inputpanel.so'):
            path = build / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('fixture')
            path.chmod(0o755)
        (self.shared / 'i18n/I18n.qml').unlink()
        script = function('deploy_artifacts') + '\nspatial_built() { return 1; }\n'
        script += 'project_dir="$1"; prefix="$2"; config_dir="$3"; deploy_artifacts "$4"\n'
        result = subprocess.run(['bash', '-euc', script, 'fixture', str(self.project),
                                 str(self.root / 'prefix'), str(self.root / 'config'), str(build)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Missing or empty QML runtime file', result.stderr)
        self.assertNotIn('deploy-runtime.py', result.stderr)
        self.assertFalse((self.root / 'prefix').exists())

    def test_manual_install_logs_terminal_output(self):
        script = function('prune_install_logs') + '\n' + function('run_logged_install') + '''
fixture_install() { printf 'install output\\n'; return 7; }
run_logged_install fixture_install
'''
        master, slave = pty.openpty()
        try:
            result = subprocess.run(
                ['bash', '-euo', 'pipefail', '-c', script],
                env={**os.environ, 'XDG_STATE_HOME': str(self.root / 'state')},
                stdin=slave, stdout=slave, stderr=slave, timeout=10)
        finally:
            os.close(slave)
            os.close(master)
        self.assertEqual(result.returncode, 7)
        logs = list((self.root / 'state/kos/logs/install').glob('install-*.log'))
        self.assertEqual(len(logs), 1)
        self.assertEqual(stat.S_IMODE(logs[0].parent.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(logs[0].stat().st_mode), 0o600)
        self.assertEqual(logs[0].read_text(), 'install output\n')

    def test_piped_install_does_not_add_a_second_log(self):
        script = function('prune_install_logs') + '\n' + function('run_logged_install') + '''
fixture_install() { printf 'install output\\n'; }
run_logged_install fixture_install
'''
        result = subprocess.run(
            ['bash', '-euo', 'pipefail', '-c', script],
            env={**os.environ, 'XDG_STATE_HOME': str(self.root / 'state')},
            capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, 'install output\n')
        self.assertFalse((self.root / 'state/kos/logs').exists())

    def test_manual_install_logs_keep_latest_twenty(self):
        script = function('prune_install_logs') + '''
prune_install_logs "$1" "$2"
'''
        logs = self.root / 'logs'
        logs.mkdir()
        for index in range(24):
            path = logs / f'install-old-{index:02d}.log'
            path.write_text(str(index))
            os.utime(path, (1000 + index, 1000 + index))
        keep = logs / 'install-current.log'
        keep.write_text('current')
        os.utime(keep, (2000, 2000))
        subprocess.run(
            ['bash', '-euo', 'pipefail', '-c', script, 'sh', str(logs), str(keep)],
            check=True, timeout=10)
        self.assertEqual(len(list(logs.iterdir())), 20)
        self.assertTrue(keep.exists())
        self.assertFalse((logs / 'install-old-04.log').exists())
        self.assertTrue((logs / 'install-old-05.log').exists())

    def test_failed_deployment_never_takes_over_desktop(self):
        script = function('install_all') + '''
is_nixos() { return 1; }
ensure_build_dependencies() { :; }
build() { :; }
authorize_kwin_sudo() { :; }
deploy_artifacts() { return 1; }
install_kwin_plugins() { echo unexpected; }
take_over_plasma_desktop() { echo unexpected; }
warn_notification_claimers() { echo unexpected; }
print_install_summary() { echo unexpected; }
build_dir=fixture
install_all
echo unexpected
'''
        result = subprocess.run(['bash', '-euc', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')

    def test_authorization_failure_stops_before_deploy(self):
        script = function('install_all') + '''
is_nixos() { return 1; }
ensure_build_dependencies() { :; }
build() { :; }
authorize_kwin_sudo() { return 1; }
deploy_artifacts() { echo unexpected; }
install_kwin_plugins() { echo unexpected; }
take_over_plasma_desktop() { echo unexpected; }
warn_notification_claimers() { echo unexpected; }
print_install_summary() { echo unexpected; }
build_dir=fixture
install_all
echo unexpected
'''
        result = subprocess.run(['bash', '-euc', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')

    def test_kwin_authorization_cancel_is_quiet(self):
        script = function('authorize_kwin_sudo') + '''
kwin_plugins_enabled() { return 0; }
kos_sudo() {
    if [[ "$1" == "-n" ]]; then
        printf 'sudo: a password is required\\n' >&2
        return 1
    fi
    printf 'sudo: no password was provided\\nsudo: a password is required\\n' >&2
    return 1
}
authorize_kwin_sudo
'''
        result = subprocess.run(
            ['bash', '-euo', 'pipefail', '-c', script],
            env={**os.environ, 'KOS_SUDO_ASKPASS': '1'},
            capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(
            result.stderr,
            'Administrator authorization was cancelled or failed; KWin plugins were not changed.\n')

    def test_kwin_authorization_uses_terminal_sudo_without_askpass(self):
        calls = self.root / 'sudo-calls'
        script = function('authorize_kwin_sudo') + '''
kwin_plugins_enabled() { return 0; }
sudo() {
    printf '%s\\n' "$*" >> "$CALLS"
    [[ "$1" == "-n" ]] && return 1
    return 0
}
kos_sudo() { echo unexpected >&2; return 1; }
authorize_kwin_sudo
'''
        result = subprocess.run(
            ['bash', '-euo', 'pipefail', '-c', script],
            env={**os.environ, 'KOS_SUDO_ASKPASS': '', 'CALLS': str(calls)},
            capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        self.assertEqual(calls.read_text().splitlines(), ['-n true', '-v'])

    def test_existing_spatial3d_plugin_is_preserved_across_qml_deploy(self):
        spatial_dir = self.output / 'Kos/Spatial3D'
        spatial_dir.mkdir(parents=True)
        (spatial_dir / 'qmldir').write_text('module Kos.Spatial3D\nplugin kos_spatial3d\n')
        (spatial_dir / 'libkos_spatial3d.so').write_bytes(b'elf-fixture')
        DEPLOY.deploy(self.shell, self.shared, self.output)
        self.assert_materialized()
        self.assertEqual((self.output / 'Kos/Spatial3D/qmldir').read_text(),
                         'module Kos.Spatial3D\nplugin kos_spatial3d\n')
        self.assertEqual((self.output / 'Kos/Spatial3D/libkos_spatial3d.so').read_bytes(),
                         b'elf-fixture')


if __name__ == '__main__':
    unittest.main()
