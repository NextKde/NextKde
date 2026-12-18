"""Exercise the actual dependency selector with command stubs; run only in CI/VM."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

if __package__:
    from .kosctl_fixture import adapter_script, print_adapter_packages
else:
    from kosctl_fixture import adapter_script, print_adapter_packages


class FedoraSelection(unittest.TestCase):
    def run_selection(self, missing='', plugins='ON', failure=False, fcitx=False):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'sudo.log'
            script = adapter_script('fedora')
            # Only intercept package-manager discovery. No host package mutation.
            script += r'''
is_nixos() { return 1; }
command() {
    if [[ "$1" == -v && "$2" == qs ]]; then
        printf '/usr/bin/qs\n'
    elif [[ "$1" == -v ]]; then
        [[ "$2" == python3 || ( "$2" == fcitx5 && "$FCITX" == 1 ) ]]
    else
        builtin command "$@"
    fi
}
rpm() {
    [[ "$1" == -q && "$2" == --whatprovides ]] || exit 91
    [[ " $MISSING " != *" $3 "* ]]
}
sudo() {
    printf '%s\n' "$@" >> "$LOG"
    return "$INSTALL_FAILURE"
}
build_dir=${LOG%/*}
glass_build_dir="$build_dir/glass"
check_build_configuration() { return 1; }
ensure_build_dependencies install deps
'''
            result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True,
                env={**os.environ, 'MISSING': missing, 'LOG': str(log),
                     'INSTALL_FAILURE': '1' if failure else '0',
                     'KOS_BUILD_KWIN_PLUGINS': plugins,
                     'FCITX': '1' if fcitx else '0'})
            return result.returncode, log.read_text().splitlines() if log.exists() else []

    def test_installed_virtual_provider_does_not_reinstall(self):
        self.assertEqual(self.run_selection(), (0, []))

    def test_only_missing_required_packages_are_installed(self):
        self.assertEqual(self.run_selection('zlib-devel opencv-devel cliphist'),
                         (0, ['dnf', 'install', '-y', 'zlib-devel']))

    def test_disabled_features_and_optional_runtime_are_not_installed(self):
        self.assertEqual(self.run_selection('kwin-devel opencv-devel cliphist', 'OFF'),
                         (0, []))

    def test_fcitx_panel_headers_follow_the_runtime(self):
        self.assertEqual(self.run_selection('fcitx5-devel'), (0, []))
        self.assertEqual(
            self.run_selection('fcitx5-devel', fcitx=True),
            (0, ['dnf', 'install', '-y', 'fcitx5-devel']),
        )

    def test_install_failure_stops_execution(self):
        code, args = self.run_selection('cmake', failure=True)
        self.assertNotEqual(code, 0)
        self.assertEqual(args, ['dnf', 'install', '-y', 'cmake'])

    def test_qt6_qttools_is_required_for_qdbus_qt6(self):
        code, args = self.run_selection('qt6-qttools')
        self.assertEqual((code, args), (0, ['dnf', 'install', '-y', 'qt6-qttools']))

    def test_resolve_qdbus_bin_finds_qdbus_qt6_on_fedora(self):
        with tempfile.TemporaryDirectory() as directory:
            bin_dir = Path(directory) / 'bin'
            bin_dir.mkdir()
            qdbus_qt6 = bin_dir / 'qdbus-qt6'
            qdbus_qt6.write_text('#!/bin/sh\nexit 0\n')
            qdbus_qt6.chmod(0o755)
            bash = shutil.which('bash') or '/bin/bash'
            script = adapter_script('fedora') + '\nresolve_qdbus_bin\n'
            result = subprocess.run([bash, '-euc', script], text=True, capture_output=True,
                env={'PATH': str(bin_dir)})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), str(qdbus_qt6))

if __name__ == '__main__':
    if sys.argv[1:] == ['--packages']:
        print_adapter_packages('fedora')
    else:
        unittest.main()
