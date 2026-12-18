"""Exercise the OpenSUSE dependency selector with command stubs."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import unittest

if __package__:
    from .kosctl_fixture import ROOT, adapter_packages, adapter_script, print_adapter_packages
else:
    from kosctl_fixture import ROOT, adapter_packages, adapter_script, print_adapter_packages


class OpenSuseSelection(unittest.TestCase):
    def run_selection(self, missing='', plugins='ON', failure=False, fcitx=False):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'sudo.log'
            script = adapter_script('opensuse')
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
    [[ "$1" == -q ]] || exit 91
    [[ " $MISSING " != *" $2 "* ]]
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
            result = subprocess.run(
                ['bash', '-euc', script],
                text=True,
                capture_output=True,
                env={
                    **os.environ,
                    'MISSING': missing,
                    'LOG': str(log),
                    'INSTALL_FAILURE': '1' if failure else '0',
                    'KOS_BUILD_KWIN_PLUGINS': plugins,
                    'FCITX': '1' if fcitx else '0',
                },
            )
            return result.returncode, log.read_text().splitlines() if log.exists() else []

    def test_default_dependency_groups_are_explicit(self):
        groups = adapter_packages('opensuse')
        self.assertTrue(
            {'flatpak-devel', 'libostree-devel', 'gtk3-devel', 'gtk4-devel'}
            <= set(groups['core'])
        )
        self.assertNotIn('fcitx5-devel', groups['core'])
        self.assertIn('fcitx5-devel', groups['fcitx'])
        self.assertIn('kwin6-devel', groups['kwin'])

    def test_documentation_lists_the_complete_default_build(self):
        groups = adapter_packages('opensuse')
        expected = set(groups['core'] + groups['kwin'])
        for name in ('GettingStarted.md', 'GettingStarted.zh-CN.md'):
            document = (ROOT / 'docs' / name).read_text()
            start = document.index('sudo zypper install \\\n')
            end = document.index('\n```', start)
            listed = set(
                document[start:end]
                .replace('\\', '')
                .split()[3:]
            )
            self.assertEqual(listed, expected, name)

    def test_installed_packages_do_not_reinstall(self):
        self.assertEqual(self.run_selection(), (0, []))

    def test_only_missing_required_packages_are_installed(self):
        self.assertEqual(
            self.run_selection('cmake gtk4-devel kwin6-devel opencv-devel cliphist'),
            (0, ['zypper', '--non-interactive', 'install', '--',
                 'cmake', 'gtk4-devel', 'kwin6-devel']),
        )

    def test_disabled_features_and_optional_runtime_are_not_installed(self):
        self.assertEqual(
            self.run_selection(
                'kwin6-devel opencv-devel cliphist',
                plugins='OFF',
            ),
            (0, []),
        )

    def test_cache_signature_covers_all_required_packages_and_converges(self):
        with tempfile.TemporaryDirectory() as directory:
            build = Path(directory)
            configure_stamp = build / 'kos-configure-inputs'
            configure_stamp.write_text('old configure inputs\n')
            script = adapter_script('opensuse')
            script += r'''
build_dir=$BUILD_DIR
rpm() { printf '%s=1\n' "${@: -1}"; }
command() {
    if [[ "$1" == -v ]]; then
        [[ "$2" == zypper ]]
    else
        builtin command "$@"
    fi
}
refresh_build_dependency_signature "$build_dir/opensuse-build-dependencies" "$(opensuse_build_dependency_signature)"
[[ ! -f "$build_dir/kos-configure-inputs" ]]
touch "$build_dir/kos-configure-inputs"
refresh_build_dependency_signature "$build_dir/opensuse-build-dependencies" "$(opensuse_build_dependency_signature)"
[[ -f "$build_dir/kos-configure-inputs" ]]
wc -l < "$build_dir/opensuse-build-dependencies"
'''
            result = subprocess.run(
                ['bash', '-euc', script],
                text=True,
                capture_output=True,
                env={
                    **os.environ,
                    'BUILD_DIR': str(build),
                    'KOS_BUILD_KWIN_PLUGINS': 'ON',
                },
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            groups = adapter_packages('opensuse')
            expected = len(groups['core']) + len(groups['kwin'])
            self.assertEqual(int(result.stdout.strip()), expected)

    def test_fcitx_panel_headers_follow_the_runtime(self):
        self.assertEqual(self.run_selection('fcitx5-devel'), (0, []))
        self.assertEqual(
            self.run_selection('fcitx5-devel', fcitx=True),
            (0, ['zypper', '--non-interactive', 'install', '--', 'fcitx5-devel']),
        )

    def test_install_failure_stops_execution(self):
        code, args = self.run_selection('cmake', failure=True)
        self.assertNotEqual(code, 0)
        self.assertEqual(
            args,
            ['zypper', '--non-interactive', 'install', '--', 'cmake'],
        )


if __name__ == '__main__':
    if sys.argv[1:] == ['--packages']:
        print_adapter_packages('opensuse')
    else:
        unittest.main()
