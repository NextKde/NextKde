"""Isolated kosctl entry point and module fixtures for CLI tests."""
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]

LIB = ROOT / "tools/lib"


def adapter_script(name):
    paths = (LIB / "common.sh", LIB / "privilege.sh", LIB / "build/cmake.sh",
             LIB / "dependencies/manager.sh")
    imports = "\n".join(f"source {shlex.quote(str(path))}" for path in paths)
    return (f"{imports}\nproject_dir={shlex.quote(str(ROOT))}\n"
            f"load_dependency_adapter {shlex.quote(name)}\n"
            f"declare -A deps=([backend]={shlex.quote(name)} [id]={shlex.quote(name)} [codename]='')\n")


def adapter_packages(name):
    """Read the same arrays as the installer, including multi-word APT alternatives."""
    script = adapter_script(name) + r'''
for package in "${adapter_core_packages[@]}"; do printf 'core\t%s\n' "$package"; done
for package in "${adapter_kwin_packages[@]}"; do printf 'kwin\t%s\n' "$package"; done
for package in "${adapter_fcitx_packages[@]}"; do printf 'fcitx\t%s\n' "$package"; done
'''
    output = subprocess.check_output(["bash", "-euc", script], text=True, timeout=10)
    groups = {"core": [], "kwin": [], "fcitx": []}
    for line in output.splitlines():
        group, package = line.split("\t", 1)
        groups[group].append(package)
    return groups


def print_adapter_packages(name):
    packages = (p for group in adapter_packages(name).values() for p in group)
    print("\n".join(dict.fromkeys(packages)))


class KosctlCliFixture(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name) / "source checkout"
        self.etc_release = self.root.parent / "etc-os-release"
        self.usr_release = self.root.parent / "usr-os-release"
        # Preserve the checkout layout and redirect identity probes only in the copy.
        self.kosctl = self.root / "tools/kosctl"
        for path in [ROOT / "tools/kosctl", *sorted((ROOT / "tools/lib").rglob("*.sh"))]:
            target = self.root / path.relative_to(ROOT)
            target.parent.mkdir(parents=True, exist_ok=True)
            source = path.read_text().replace("/etc/os-release", str(self.etc_release))
            source = source.replace("/usr/lib/os-release", str(self.usr_release))
            target.write_text(source.replace("/etc/NIXOS", str(self.root.parent / "NIXOS")))
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "calls"
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:{os.environ['PATH']}",
            CALLS=str(self.log),
            DBUS_SESSION_BUS_ADDRESS="unix:path=/mock-bus",
            KOS_BUILD_DIR=str(self.root / "build"),
            KOS_PREFIX=str(self.root / "prefix"),
            XDG_CONFIG_HOME=str(self.root / "config"),
            KOS_BUILD_KWIN_PLUGINS="OFF",
        )
        self.env.pop("KOS_RELEASE_RECORD", None)
        for command in ("pacman", "apt-get", "apt-cache", "dpkg", "zypper", "dnf", "rpm", "sudo"):
            self.stub(command, 'printf "%s %s\\n" "${0##*/}" "$*" >> "$CALLS"; exit 1')
        self.stub("cmake", r'''
printf 'cmake %s\n' "$*" >> "$CALLS"
[[ $1 != --build ]] || exit 42
[[ ${CONFIGURE_FAIL:-0} != 1 ]] || exit 43
mkdir -p -- "$4"
printf 'fcitx=ON\n' > "$4/kos-optional-artifacts"
''')
        self.stub("qs", 'printf "%s\\n" "Quickshell 0.3.2"')
        self.stub("plasmashell", 'printf "%s\\n" "plasmashell 6.8.2"')
        self.stub("qtpaths6", 'printf "%s\\n" "6.12.0"')
        self.stub("kwin_wayland", 'printf "%s\\n" "kwin 6.8.2"')
        self.stub("dbus-send", "exit 0")
        self.stub("qdbus6", "exit 1")
        self.stub("kwriteconfig6", "exit 99")
        self.stub("systemctl", "exit 0")

    def remove_modules(self, *names):
        """Simulate an incomplete checkout without modifying the real modules."""
        for name in names:
            path = self.root / "tools/lib" / name
            if path.is_dir():
                shutil.rmtree(path)
            else:
                path.unlink()

    def stub(self, name, script):
        path = self.bin / name
        path.write_text(f"#!/bin/bash\n{script}\n")
        path.chmod(0o755)

    def run_cli(self, *args, **env):
        self.log.write_text("")
        result = subprocess.run(
            ["bash", str(self.kosctl), *args],
            env={**self.env, **env},
            cwd=self.root.parent,
            capture_output=True,
            text=True,
            start_new_session=True,
            timeout=20,
        )
        return result, self.log.read_text().splitlines()
