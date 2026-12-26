"""Exercise the Debian Fcitx dependency selector with command stubs."""
from pathlib import Path
import os
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
KOSCTL = (ROOT / 'tools/kosctl').read_text()
WRAPPER = (ROOT / 'tools/install-debian13.sh').read_text()


def array(source, name):
    return re.search(r'^' + name + r'=\((.*?)\)', source, re.M | re.S).group()


def packages(source, name):
    return array(source, name).split('(', 1)[1].rsplit(')', 1)[0].split()


def function(source, name):
    return re.search(r'^' + name + r'\(\) \{.*?^\}', source, re.M | re.S).group()


class DebianFcitxSelection(unittest.TestCase):
    def test_split_packages_match_the_wrapper_and_stay_optional(self):
        kosctl_packages = packages(KOSCTL, 'debian_fcitx_build_packages')
        wrapper_packages = packages(WRAPPER, 'debian_fcitx_build_packages')
        self.assertEqual(kosctl_packages, wrapper_packages)
        self.assertEqual(
            kosctl_packages,
            ['libfcitx5core-dev', 'fcitx5-modules-dev'],
        )
        core_packages = set(packages(KOSCTL, 'debian_core_build_packages'))
        self.assertTrue(core_packages.isdisjoint(kosctl_packages))

    def run_kosctl_selection(self, fcitx):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'sudo.log'
            script = '\n'.join([
                array(KOSCTL, 'debian_core_build_packages'),
                array(KOSCTL, 'debian_kwin_build_packages'),
                array(KOSCTL, 'debian_fcitx_build_packages'),
                function(KOSCTL, 'kwin_plugins_enabled'),
                function(KOSCTL, 'fcitx_runtime_installed'),
                function(KOSCTL, 'ensure_build_dependencies'),
            ])
            # Only intercept discovery and package state. Never mutate the host.
            script += r'''
is_nixos() { return 1; }
command() {
    if [[ "$1" == -v ]]; then
        [[ "$2" == apt-get || ( "$2" == fcitx5 && "$FCITX" == 1 ) ]]
    else
        builtin command "$@"
    fi
}
debian_apt_lists_ready() { return 0; }
debian_resolve_package() { printf '%s' "${1%% *}"; }
debian_quickshell_hint() { :; }
dpkg() {
    [[ "$1" == -s ]] || exit 91
    [[ " $MISSING " != *" $2 "* ]]
}
kos_sudo() {
    printf '%s\n' "$@" >> "$LOG"
}
ensure_build_dependencies
'''
            result = subprocess.run(
                ['bash', '-euc', script],
                text=True,
                capture_output=True,
                env={
                    **os.environ,
                    'FCITX': '1' if fcitx else '0',
                    'KOS_BUILD_KWIN_PLUGINS': 'ON',
                    'LOG': str(log),
                    'MISSING': 'libfcitx5core-dev fcitx5-modules-dev',
                },
            )
            args = log.read_text().splitlines() if log.exists() else []
            return result.returncode, args

    def test_kosctl_only_installs_split_headers_for_an_existing_runtime(self):
        self.assertEqual(self.run_kosctl_selection(fcitx=False), (0, []))
        self.assertEqual(
            self.run_kosctl_selection(fcitx=True),
            (0, [
                'env', 'DEBIAN_FRONTEND=noninteractive',
                'apt-get', 'install', '-y',
                'libfcitx5core-dev', 'fcitx5-modules-dev',
            ]),
        )

    def run_wrapper_selection(self, fcitx):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'resolved.log'
            script = '\n'.join([
                array(WRAPPER, 'debian_core_build_packages'),
                array(WRAPPER, 'debian_kwin_build_packages'),
                array(WRAPPER, 'debian_runtime_packages'),
                array(WRAPPER, 'debian_spatial_build_packages'),
                array(WRAPPER, 'debian_fcitx_build_packages'),
                function(WRAPPER, 'install_dependencies'),
            ])
            script += r'''
step() { :; }
info() { :; }
ok() { :; }
warn() { :; }
die() { return 1; }
apt_update() { return 0; }
compgen() { return 0; }
resolve_pkg() {
    printf '%s\n' "$1" >> "$LOG"
    printf '%s' "$1"
    return 0
}
dpkg() { return 0; }
run() { return 0; }
command() {
    if [[ "$1" == -v && "$2" == fcitx5 ]]; then
        [[ "$FCITX" == 1 ]]
    else
        builtin command "$@"
    fi
}
KOS_SPATIAL=off
install_dependencies
'''
            result = subprocess.run(
                ['bash', '-euc', script],
                text=True,
                capture_output=True,
                env={**os.environ, 'FCITX': '1' if fcitx else '0', 'LOG': str(log)},
            )
            resolved = log.read_text().splitlines() if log.exists() else []
            return result.returncode, resolved

    def test_wrapper_only_adds_split_headers_for_an_existing_runtime(self):
        fcitx_packages = packages(WRAPPER, 'debian_fcitx_build_packages')
        code, absent = self.run_wrapper_selection(fcitx=False)
        self.assertEqual(code, 0)
        self.assertTrue(set(fcitx_packages).isdisjoint(absent))
        code, present = self.run_wrapper_selection(fcitx=True)
        self.assertEqual(code, 0)
        self.assertTrue(set(fcitx_packages) <= set(present))


if __name__ == '__main__':
    unittest.main()
