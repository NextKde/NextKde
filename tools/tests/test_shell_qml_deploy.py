"""Installer regressions: real file copies in temporary trees, no Shell launch."""
import importlib.util
import os
from pathlib import Path
import re
import shutil
import shlex
import signal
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

    def write_artifact_tree(self, include_panel=True):
        build = self.root / 'build'
        names = ['platform/kos-platform', 'bin/kos-data-service', 'apps/settings/kos-settings',
                 'apps/settings/kos-apps', 'apps/settings/kos-flatpak-worker',
                 'apps/settings/kos-app-update-agent',
                 'apps/settings/gtk-module/libkos-gtk-window-controls.so',
                 'apps/settings/gtk4-observer/libkos-gtk4-window-controls.so']
        if include_panel:
            names.append('platform/fcitx-panel/libnextkde-inputpanel.so')
        for name in names:
            path = build / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('fixture')
            path.chmod(0o755)
        return build

    def write_nix_artifact_tree(self):
        build = self.root / 'nix-result'
        names = ['libexec/kos-platform', 'libexec/kos-data-service', 'bin/kos-settings',
                 'bin/kos-apps', 'bin/kos-flatpak-worker', 'bin/kos-app-update-agent',
                 'lib/gtk-3.0/modules/libkos-gtk-window-controls.so',
                 'lib/libkos-gtk4-window-controls.so']
        for name in names:
            path = build / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('fixture')
            path.chmod(0o755)
        (build / 'share/kos/settings').mkdir(parents=True)
        return build

    def deployment_script(self):
        names = ('fcitx_addon_dir', 'fcitx_panel_artifact_state',
                 'validate_fcitx_panel_artifact', 'deploy_fcitx_panel_artifact',
                 'deploy_artifacts')
        return '\n'.join(function(name) for name in names) + '\n'

    def run_configure_build(self, fcitx_available, configure_failure=False):
        build = self.root / 'build'
        build.mkdir()
        (build / 'kos-configure-inputs').write_text('previous configure inputs\n')
        (build / 'kos-fcitx-panel').write_text('enabled\n')
        panel = build / 'platform/fcitx-panel'
        panel.mkdir(parents=True)
        (panel / 'stale-output').write_text('stale')
        args_file = self.root / 'configure-args'
        script = function('configure_build') + r'''
prepare_cmake_build_dir() { :; }
configure_if_needed() {
    printf '%s\n' "$@" > "$ARGS_FILE"
    return "$CONFIGURE_FAILURE"
}
fcitx_panel_build_available() { [[ "$FCITX_AVAILABLE" == 1 ]]; }
build_dir=$BUILD_DIR
project_dir=/source
kwin_system_prefix=/usr
configure_build
'''
        result = subprocess.run(
            ['bash', '-euc', script],
            text=True,
            capture_output=True,
            env={
                **os.environ,
                'ARGS_FILE': str(args_file),
                'BUILD_DIR': str(build),
                'CONFIGURE_FAILURE': '1' if configure_failure else '0',
                'FCITX_AVAILABLE': '1' if fcitx_available else '0',
                'KOS_BUILD_KWIN_PLUGINS': 'ON',
                'KOS_BUILD_TYPE': 'Release',
            },
        )
        args = args_file.read_text().splitlines() if args_file.exists() else []
        return result, build, args

    def test_configure_build_removes_panel_outputs_when_headers_disappear(self):
        result, build, args = self.run_configure_build(fcitx_available=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((build / 'kos-configure-inputs').exists())
        self.assertFalse((build / 'platform/fcitx-panel').exists())
        self.assertEqual((build / 'kos-fcitx-panel').read_text(), 'disabled\n')
        index = args.index('Fcitx5Core_DIR')
        self.assertEqual(
            args[index - 1:index + 3],
            ['-U', 'Fcitx5Core_DIR', '-U', 'Fcitx5ModuleDBus_DIR'],
        )

    def test_fcitx_panel_probe_requires_the_build_minimum_version(self):
        bin_dir = self.root / 'bin'
        bin_dir.mkdir()
        pkg_config = bin_dir / 'pkg-config'
        pkg_config.write_text("""#!/bin/sh
case "$1" in
    --atleast-version=5.0.24) [ "$FCITX_VERSION_OK" = 1 ] ;;
    --variable=libdir) printf '%s\\n' "$FCITX_LIBDIR" ;;
    *) exit 1 ;;
esac
""")
        pkg_config.chmod(0o755)
        lib_dir = self.root / 'lib'
        for package in ('Fcitx5Core', 'Fcitx5ModuleDBus'):
            (lib_dir / 'cmake' / package).mkdir(parents=True)
        script = function('fcitx_panel_build_available') + '''
if fcitx_panel_build_available; then
    printf 'available\\n'
else
    printf 'unavailable\\n'
fi
'''
        for version_ok, module_present, expected in (
            (False, True, 'unavailable'),
            (True, False, 'unavailable'),
            (True, True, 'available'),
        ):
            with self.subTest(version_ok=version_ok, module_present=module_present):
                module_dir = lib_dir / 'cmake/Fcitx5ModuleDBus'
                if module_present:
                    module_dir.mkdir(exist_ok=True)
                elif module_dir.exists():
                    module_dir.rmdir()
                result = subprocess.run(
                    ['bash', '-euc', script],
                    text=True,
                    capture_output=True,
                    env={
                        **os.environ,
                        'PATH': f"{bin_dir}:{os.environ['PATH']}",
                        'FCITX_LIBDIR': str(lib_dir),
                        'FCITX_VERSION_OK': '1' if version_ok else '0',
                    },
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), expected)

    def test_failed_configure_does_not_overwrite_previous_fcitx_state(self):
        result, build, _ = self.run_configure_build(
            fcitx_available=False,
            configure_failure=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((build / 'kos-fcitx-panel').read_text(), 'enabled\n')

    def test_preflight_precedes_runtime_cleanup(self):
        tools = self.project / 'tools/deploy'
        tools.mkdir(parents=True)
        shutil.copy2(ROOT / 'tools/deploy/deploy-shell-qml.py', tools)
        build = self.write_artifact_tree()
        (self.shared / 'i18n/I18n.qml').unlink()
        script = self.deployment_script() + 'spatial_built() { return 1; }\n'
        script += 'project_dir="$1"; prefix="$2"; config_dir="$3"; deploy_artifacts "$4"\n'
        result = subprocess.run(['bash', '-euc', script, 'fixture', str(self.project),
                                 str(self.root / 'prefix'), str(self.root / 'config'), str(build)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Missing or empty QML runtime file', result.stderr)
        self.assertNotIn('deploy-runtime.py', result.stderr)
        self.assertFalse((self.root / 'prefix').exists())

    def test_enabled_fcitx_panel_missing_from_build_fails_before_runtime_cleanup(self):
        tools = self.project / 'tools/deploy'
        tools.mkdir(parents=True)
        shutil.copy2(ROOT / 'tools/deploy/deploy-shell-qml.py', tools)
        build = self.write_artifact_tree(include_panel=False)
        (build / 'kos-fcitx-panel').write_text('enabled\n')
        prefix = self.root / 'prefix'
        prefix.mkdir()
        (prefix / 'old-runtime').write_text('preserve')
        script = self.deployment_script() + 'spatial_built() { return 1; }\n'
        script += 'project_dir="$1"; prefix="$2"; config_dir="$3"; deploy_artifacts "$4"\n'
        result = subprocess.run(['bash', '-euc', script, 'fixture', str(self.project),
                                 str(prefix), str(self.root / 'config'), str(build)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Missing build artifact:', result.stderr)
        self.assertIn('platform/fcitx-panel/libnextkde-inputpanel.so', result.stderr)
        self.assertEqual((prefix / 'old-runtime').read_text(), 'preserve')

    def test_nix_fcitx_panel_missing_fails_before_runtime_cleanup(self):
        tools = self.project / 'tools/deploy'
        tools.mkdir(parents=True)
        shutil.copy2(ROOT / 'tools/deploy/deploy-shell-qml.py', tools)
        build = self.write_nix_artifact_tree()
        prefix = self.root / 'prefix'
        prefix.mkdir()
        (prefix / 'old-runtime').write_text('preserve')
        script = self.deployment_script() + 'spatial_built() { return 1; }\n'
        script += 'project_dir="$1"; prefix="$2"; config_dir="$3"; deploy_artifacts "$4"\n'
        result = subprocess.run(['bash', '-euc', script, 'fixture', str(self.project),
                                 str(prefix), str(self.root / 'config'), str(build)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Missing build artifact:', result.stderr)
        self.assertIn('lib/fcitx5/libnextkde-inputpanel.so', result.stderr)
        self.assertEqual((prefix / 'old-runtime').read_text(), 'preserve')

    def test_disabled_or_unrecorded_fcitx_panel_removes_previous_adapter(self):
        build = self.write_artifact_tree(include_panel=True)
        prefix = self.root / 'prefix'
        data_home = self.root / 'data'
        addon_dir = data_home / 'fcitx5/addon'
        library = prefix / 'lib/fcitx5/libnextkde-inputpanel.so'
        config = addon_dir / 'nextkde-inputpanel.conf'
        unrelated = addon_dir / 'other-addon.conf'
        script = '\n'.join(function(name) for name in (
            'fcitx_addon_dir', 'fcitx_panel_artifact_state',
            'validate_fcitx_panel_artifact', 'deploy_fcitx_panel_artifact'))
        script += '\nproject_dir="$1"; deploy_fcitx_panel_artifact "$2" false "$3"\n'
        for state in (None, 'disabled\n', 'off\n'):
            with self.subTest(state=state):
                library.parent.mkdir(parents=True, exist_ok=True)
                addon_dir.mkdir(parents=True, exist_ok=True)
                library.write_bytes(b'old-library')
                config.write_text('old-config')
                unrelated.write_text('keep')
                state_file = build / 'kos-fcitx-panel'
                if state is None:
                    state_file.unlink(missing_ok=True)
                else:
                    state_file.write_text(state)
                result = subprocess.run(
                    ['bash', '-euc', script, 'fixture', str(ROOT), str(build), str(prefix)],
                    capture_output=True, text=True,
                    env={**os.environ, 'XDG_DATA_HOME': str(data_home)},
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse(library.exists())
                self.assertFalse(config.exists())
                self.assertEqual(unrelated.read_text(), 'keep')

    def test_failed_deployment_never_takes_over_desktop(self):
        script = function('install_all') + '''
is_nixos() { return 1; }
ensure_build_dependencies() { :; }
build() { :; }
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
