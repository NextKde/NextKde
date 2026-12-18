"""Exercise kosctl's dependency diagnostics against the real CMake projects."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
KOSCTL = ROOT / "tools/kosctl"


class BuildDependencies(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.work = Path(self.directory.name)
        self.bin = self.work / "bin"
        self.bin.mkdir()
        # Keep unrelated runtime checks independent of the test session.
        self.command("qs", 'printf "%s\\n" "Quickshell 0.3.2"')
        self.command("plasmashell", 'printf "%s\\n" "plasmashell 6.8.2"')
        self.command("kwin_wayland", 'printf "%s\\n" "kwin 6.8.2"')
        self.command("qtpaths6", 'printf "%s\\n" "6.12.0"')
        self.command("systemctl", "exit 0")
        self.build = self.work / "normal build"
        self.build.mkdir()
        self.scratch = self.work / "scratch"
        self.scratch.mkdir()
        self.cache = self.build / "CMakeCache.txt"
        self.cache.write_text("existing build cache\n")
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:{os.environ['PATH']}",
            KOS_BUILD_DIR=str(self.build),
            KOS_PREFIX=str(self.work / "prefix"),
            TMPDIR=str(self.scratch),
            KOS_BUILD_KWIN_PLUGINS="OFF",
            PACKAGE_LOG=str(self.work / "package-queries"),
        )

    def command(self, name, body):
        script = self.bin / name
        script.write_text(f"#!/bin/bash\n{body}\n")
        script.chmod(0o755)

    def kosctl(self, action, **overrides):
        return subprocess.run(
            [str(KOSCTL), action],
            cwd=ROOT,
            env={**self.env, **overrides},
            capture_output=True,
            text=True,
            timeout=60,
        )

    def assert_cache_untouched(self):
        self.assertEqual(self.cache.read_text(), "existing build cache\n")
        self.assertEqual(list(self.build.iterdir()), [self.cache])
        self.assertEqual(list(self.scratch.iterdir()), [])

    def test_doctor_uses_interfaces_with_or_without_package_manager(self):
        # Retain the tools needed to configure the project while hiding package
        # managers, even if they are installed in the test environment.
        system_tools = self.work / "system-tools"
        system_tools.mkdir()
        managers = {"pacman", "apt-get", "apt-cache", "dpkg", "zypper", "dnf", "rpm"}
        for directory in os.get_exec_path():
            if not Path(directory).is_dir():
                continue
            for command in Path(directory).iterdir():
                link = system_tools / command.name
                if command.name not in managers and command.is_file() and not link.is_symlink():
                    link.symlink_to(command.absolute())
        path = f"{self.bin}:{system_tools}"
        without_manager = self.kosctl("doctor", PATH=path, ID="solus")
        for manager in ("dnf", "rpm"):
            self.command(manager, 'printf "%s\\n" "$*" >> "$PACKAGE_LOG"; exit 1')
        with_dnf = self.kosctl("doctor", PATH=path, ID="openmandriva", ID_LIKE="fedora")
        for result in (without_manager, with_dnf):
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("CMake configuration succeeded", result.stdout)
        self.assertFalse(Path(self.env["PACKAGE_LOG"]).exists())
        self.assert_cache_untouched()

    def test_doctor_and_build_report_the_same_missing_development_interface(self):
        pkg_config = shutil.which("pkg-config")
        self.assertIsNotNone(pkg_config, "This test needs the core build dependencies")
        self.command("pkg-config", r'''
for arg in "$@"; do
    if [[ "$arg" == gtk+-3.0 ]]; then
        printf 'Package gtk+-3.0 was not found in the pkg-config search path.\n' >&2
        exit 1
    fi
done
exec "$REAL_PKG_CONFIG" "$@"
''')
        env = {"PKG_CONFIG": str(self.bin / "pkg-config"), "REAL_PKG_CONFIG": pkg_config}
        diagnostic = self.kosctl("doctor", **env)
        self.assertNotEqual(diagnostic.returncode, 0, diagnostic.stdout)
        self.assertIn("CMake Error", diagnostic.stderr)
        self.assertIn("gtk+-3.0", diagnostic.stderr)
        self.assert_cache_untouched()
        build = self.kosctl("build", KOS_BUILD_DIR=str(self.work / "failed build"), **env)
        self.assertNotEqual(build.returncode, 0, build.stdout)
        self.assertIn("CMake Error", build.stderr)
        self.assertIn("gtk+-3.0", build.stderr)


if __name__ == "__main__":
    unittest.main()
