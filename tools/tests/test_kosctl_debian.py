"""Exercise the Debian installer and shared APT adapter with command stubs."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

if __package__:
    from .kosctl_fixture import LIB, adapter_packages, adapter_script
else:
    from kosctl_fixture import LIB, adapter_packages, adapter_script

ROOT = Path(__file__).resolve().parents[2]
WRAPPER = (ROOT / 'tools/install-debian13.sh').read_text()


class DebianFcitxSelection(unittest.TestCase):
    def test_split_packages_have_one_owner_and_stay_optional(self):
        groups = adapter_packages('debian')
        kosctl_packages = groups['fcitx']
        self.assertNotRegex(WRAPPER, r'(?:debian|adapter)_\w+_packages=\(')
        self.assertNotIn('resolve_pkg()', WRAPPER)
        self.assertEqual(
            kosctl_packages,
            ['libfcitx5core-dev', 'fcitx5-modules-dev'],
        )
        core_packages = set(groups['core'])
        self.assertTrue(core_packages.isdisjoint(kosctl_packages))

    def test_apt_resolves_alternatives_and_skips_unavailable_packages(self):
        script = adapter_script('debian') + r"""
debian_apt_lists_ready() { return 0; }
apt-cache() { [[ $1 == show && ( $2 == provider || $2 == installed ) ]]; }
dpkg() { [[ $1 == -s && $2 == installed ]]; }
kos_sudo() { printf 'sudo %s\n' "$*"; }
deps[id]=ubuntu
deps[codename]=resolute
install_missing_packages deps "missing provider" installed quickshell
"""
        result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("PPA", result.stdout)
        self.assertIn("Not in the configured apt repositories:\n  quickshell", result.stdout)
        self.assertEqual(result.stdout.splitlines()[-1],
                         "sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y provider")

    def run_kosctl_selection(self, fcitx, desktop=False, distro="debian"):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'sudo.log'
            script = adapter_script('debian')
            # Only intercept discovery and package state. Never mutate the host.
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
deps[id]=$TEST_DISTRO
build_dir=${LOG%/*}
glass_build_dir="$build_dir/glass"
check_build_configuration() { printf 'disabled\n'; }
ensure_build_dependencies install deps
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
                    'MISSING': 'libfcitx5core-dev fcitx5-modules-dev bluez libopencv-dev',
                    'TEST_DISTRO': distro,
                    'KOS_DEBIAN13_SETUP': '1' if desktop else '0',
                    'KOS_BUILD_SPATIAL': 'OFF',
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

    def test_desktop_packages_are_scoped_to_the_debian_wrapper(self):
        code, args = self.run_kosctl_selection(fcitx=True, desktop=True)
        self.assertEqual(code, 0)
        self.assertIn('bluez', args)
        self.assertIn('libfcitx5core-dev', args)
        self.assertNotIn('libopencv-dev', args)
        self.assertEqual(self.run_kosctl_selection(False, desktop=True, distro='ubuntu'), (0, []))

    def test_desktop_profile_and_proxy_retry(self):
        script = adapter_script('debian') + r"""
debian_apt_lists_ready() { return 0; }
apt-cache() { [[ $2 != libglib2.0-0t64 ]]; }
dpkg() { return 1; }
kos_sudo() { printf '%s\n' "$*"; [[ "$*" == *Acquire::http::Proxy=* ]]; }
debian_install_desktop_dependencies auto http://proxy cmake qml6-module-qtquick-dialogs
"""
        result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        direct, retry = result.stdout.splitlines()
        self.assertNotIn('Proxy', direct)
        self.assertIn('Acquire::https::Proxy=http://proxy', retry)
        self.assertEqual(direct.split('install -y ')[1], retry.split('install -y ')[1])
        self.assertEqual(direct.split().count('qml6-module-qtquick-dialogs'), 1)
        for package in ('network-manager', 'libglib2.0-0', 'libopencv-dev', 'cmake'):
            self.assertIn(package, direct.split())

    def test_legacy_recipe_preserves_optional_packages(self):
        script = adapter_script('debian') + r"""
debian_apt_lists_ready() { return 0; }
apt-cache() { return 0; }
dpkg() { return 1; }
command() { [[ "$1 $2" == "-v fcitx5" && $FCITX == 1 ]]; }
kos_sudo() { printf '%s\n' "$@"; }
debian_install_legacy_dependencies off ""
"""
        for fcitx in ('0', '1'):
            result = subprocess.run(['bash', '-euc', script], text=True, capture_output=True,
                                    env={**os.environ, 'FCITX': fcitx})
            self.assertEqual(result.returncode, 0, result.stderr)
            args = result.stdout.splitlines()
            for package in ('libgtk-3-dev', 'libgtk-4-dev', 'kwin-dev', 'bluez'):
                self.assertIn(package, args)
            for package in adapter_packages('debian')['fcitx']:
                self.assertEqual(package in args, fcitx == '1')
            self.assertNotIn('quickshell', args)
            self.assertNotIn('libopencv-dev', args)


class DebianWrapper(unittest.TestCase):
    def run_wrapper(self, *args, legacy=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tools = root / 'source tree/tools'
            tools.mkdir(parents=True)
            shutil.copytree(LIB, tools / 'lib')
            (tools / 'kosctl').write_text('# legacy' if legacy else '# --deps=manual')
            (tools / 'kosctl').chmod(0o755)
            (tools / 'release').mkdir()
            (tools / 'release/source-release.py').touch()
            (tools.parent / '.git').mkdir()
            # Simulate selection removing the adapter from the checkout.
            script = WRAPPER.rsplit('main "$@"', 1)[0] + r"""
log_init() { LOG_FILE=/dev/null; }
require_non_root() { :; }
preflight() { OS_ID=debian; OS_VERSION_ID=13; }
detect_proxy() { PROXY_URL=""; }
setup_sudo() { :; }
apt_update() { echo update >> "$TRACE"; }
ensure_quickshell() { echo quickshell >> "$TRACE"; }
git() { echo "fixture"; }
apt-cache() { return 0; }
dpkg() { return 1; }
compgen() { return 0; }
run() {
    if [[ $1 == env ]]; then
        if [[ $LEGACY == 1 ]]; then
            rm "$CLONE_DIR/tools/lib/dependencies/"{debian,manager}.sh
        fi
    else
        echo "$*" >> "$TRACE"
    fi
}
kosctl_run() { echo "$* setup=$KOS_DEBIAN13_SETUP" >> "$TRACE"; }
verify_install() { :; }
print_summary() { :; }
main "$@"
"""
            trace = root / 'calls'
            trace.touch()
            installer = root / 'installer'
            installer.write_text(script)
            result = subprocess.run(['bash', str(installer), '--dir', str(tools.parent), *args],
                                    text=True, capture_output=True, env={**os.environ,
                                    'TRACE': str(trace), 'LEGACY': str(int(legacy))})
            return result, trace.read_text().splitlines()

    def test_wrapper_routes_auto_and_manual_to_kosctl(self):
        result, calls = self.run_wrapper('--all')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls[-5:], ['quickshell', 'doctor --deps=auto setup=0',
                         'install --deps=auto setup=1', 'install lockscreen setup=0', 'install apps setup=0'])
        result, calls = self.run_wrapper('--no-deps')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ['doctor --deps=manual setup=0', 'install --deps=manual setup=0'])

    def test_legacy_tag_uses_bootstrap_adapter(self):
        result, calls = self.run_wrapper(legacy=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('libgtk-4-dev', calls[1])
        self.assertEqual(calls[-2:], ['doctor setup=0', 'install setup=0'])

    def test_no_deps_refuses_old_installers_before_provisioning(self):
        result, calls = self.run_wrapper('--no-deps', legacy=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('--deps=manual', result.stderr)
        self.assertEqual(calls, [])


if __name__ == '__main__':
    unittest.main()
