"""Exercise dependency selection through kosctl without touching the desktop or package DB."""

import json
import os
import shutil
import subprocess
import unittest

if __package__:
    from .kosctl_fixture import KosctlCliFixture
else:
    from kosctl_fixture import KosctlCliFixture


class DependencyModes(KosctlCliFixture):
    def assert_reaches_build_without_packages(self, *args, **env):
        result, calls = self.run_cli(*args, **env)
        self.assertEqual(result.returncode, 42, (calls, result.stdout, result.stderr))
        self.assertTrue(calls, result.stdout)
        self.assertTrue(all(call.startswith("cmake ") for call in calls), calls)
        self.assertFalse((self.root / "prefix").exists())
        return result.stdout

    def test_only_load_the_selected_adapter_before_creating_build_files(self):
        self.etc_release.write_text("ID=arch")
        adapter = self.root / "tools/lib/dependencies/arch.sh"
        adapter.unlink()
        result, calls = self.run_cli("install")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(adapter), result.stderr)
        self.assertEqual(calls, [])
        self.assertFalse((self.root / "build").exists())
        adapter.write_text("invalid() {\n")
        result, calls = self.run_cli("install")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(adapter), result.stderr)
        self.assertEqual(calls, [])
        self.assertFalse((self.root / "build").exists())
        self.assert_reaches_build_without_packages("install", "--deps=manual")

    def test_doctor_checks_interfaces_without_loading_the_installer(self):
        self.etc_release.write_text("ID=arch\n")
        self.remove_modules("dependencies/arch.sh", "privilege.sh", "deployment", "runtime",
                            "nix", "build/core.sh", "build/kwin.sh")
        result, calls = self.run_cli("doctor", "--deps=auto")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("auto (arch via pacman)", result.stdout)
        self.assertIn("Desktop runtime", result.stdout)
        self.assertTrue(any(c.startswith("cmake -S ") for c in calls))
        self.assertFalse(any(c.startswith(("pacman ", "sudo ")) for c in calls))
        self.assertFalse((self.root / "build").exists())

    def test_doctor_reports_optional_fcitx_panel_state(self):
        script = r'''
source tools/lib/common.sh
source tools/lib/build/cmake.sh
source tools/lib/diagnostics/doctor.sh
is_nixos() { return 1; }
check_build_configuration() { return 0; }
check_desktop_runtime() { return 0; }
stale_kos_units() { :; }
report_kwin_effects() { :; }
cmake() { :; }
ninja() { :; }
go() { :; }
python3() { :; }
fcitx_panel_build_available() { [[ $HEADERS == 1 ]]; }
command() {
    if [[ $1 == -v && $2 == fcitx5 ]]; then
        [[ $RUNTIME == 1 ]]
        return
    fi
    builtin command "$@"
}
KOS_BUILD_KWIN_PLUGINS=OFF
doctor
'''
        cases = (
            ("1", "1", "input method panel available"),
            ("1", "0", "panel headers found; Fcitx5 runtime is not installed"),
            ("0", "1", "input method panel unavailable (Fcitx5 development headers missing)"),
            ("0", "0", "Fcitx5 not installed; optional input method panel skipped"),
        )
        for headers, runtime, expected in cases:
            with self.subTest(headers=headers, runtime=runtime):
                result = subprocess.run(
                    ["bash", "-euc", script],
                    cwd=self.root,
                    env={**os.environ, "HEADERS": headers, "RUNTIME": runtime},
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(expected, result.stdout)

    def test_core_only_build_needs_no_session_adapter_or_plugin_modules(self):
        self.remove_modules("dependencies", "diagnostics", "build/kwin.sh", "deployment",
                            "runtime", "nix", "privilege.sh")
        self.assert_reaches_build_without_packages("build")

    def test_broken_required_module_stops_before_probes_and_writes(self):
        self.etc_release.write_text("ID=arch\n")
        plasma = self.root / "tools/lib/deployment/plasma.sh"
        for content in ("", "broken() {\n"):
            plasma.write_text(content)
            result, calls = self.run_cli("install", CONFIGURE_FAIL="1")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(str(plasma), result.stderr)
            self.assertEqual(calls, [])
            self.assertFalse((self.root / "build").exists())
            self.assertFalse((self.root / "prefix").exists())

    def test_incomplete_adapter_never_triggers_package_installation(self):
        self.etc_release.write_text("ID=arch\n")
        adapter = self.root / "tools/lib/dependencies/arch.sh"
        source = adapter.read_text()
        for content in ("", source.replace("adapter_package_installed()", "unavailable_query()")):
            adapter.write_text(content)
            result, calls = self.run_cli("install", CONFIGURE_FAIL="1")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(str(adapter), result.stderr)
            self.assertEqual(calls, [])
            self.assertFalse((self.root / "build").exists())
        self.assert_reaches_build_without_packages("install", "--deps=manual")

    def test_nixos_doctor_skips_source_plugin_installation_requirements(self):
        (self.root.parent / "NIXOS").touch()
        self.remove_modules("deployment", "privilege.sh", "nix")
        effect = self.root / "kwin/effects/plugins/glass.so"
        effect.parent.mkdir(parents=True)
        effect.write_bytes(b"org.kde.kwin.EffectPluginFactory6.7.5")
        manifest = self.root / "prefix/share/kos/kwin-system-files.manifest"
        manifest.parent.mkdir(parents=True)
        manifest.write_text(f"{effect}\n")
        result, calls = self.run_cli("doctor", KOS_BUILD_KWIN_PLUGINS="ON")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Dependencies: declarative", result.stdout)
        self.assertIn("KWin effects", result.stdout)
        self.assertNotIn("kwriteconfig6", result.stdout)
        self.assertIn("Rebuild the NixOS flake", result.stdout)
        self.assertNotIn("kwin-rebuild", result.stdout)
        self.assertFalse(any(c.startswith("sudo ") for c in calls))

    def test_missing_backend_tool_falls_back_to_manual(self):
        self.etc_release.write_text("ID=fedora\nVERSION_ID=45")
        (self.bin / "rpm").unlink()
        # Keep rpm hidden even on a host with a real RPM database.
        for tool in ("bash", "dirname", "mkdir", "rm", "mktemp", "python3", "nproc",
                     "timeout", "cat", "grep", "sed", "head", "awk", "cut", "sort", "tr", "tail"):
            (self.bin / tool).symlink_to(shutil.which(tool))
        output = self.assert_reaches_build_without_packages("install", PATH=str(self.bin))
        self.assertIn("required package tool rpm is unavailable", output)

    def test_debian_and_ubuntu_share_apt_but_keep_identity(self):
        for system, version in (("debian", "13"), ("ubuntu", "26.04"), ("ubuntu", "26.10")):
            with self.subTest(system=system, version=version):
                self.etc_release.write_text(f"ID={system}\nVERSION_ID={version}\n")
                output = self.assert_reaches_build_without_packages("install")
                self.assertIn(f"auto ({system} {version} via apt-get)", output)

    def test_early_dispatch_works_without_modules(self):
        shutil.rmtree(self.root / "tools/lib")
        for action, script in (("version", "release/source-release.py"),
                               ("update", "release/source-release.py"),
                               ("gtk-buttons", "integration/gtk-window-buttons.py"),
                               ("firefox-buttons", "integration/firefox_buttons.py")):
            with self.subTest(action=action):
                target = self.root / "tools" / script
                target.parent.mkdir(exist_ok=True)
                target.write_text("import sys; print(sys.argv[0])")
                result, calls = self.run_cli(action)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), str(target))
                self.assertEqual(calls, [])
                self.assertFalse((self.root / "build").exists())

    def test_invalid_mode_stops_before_probes(self):
        result, calls = self.run_cli("install", "--deps=invalid")
        self.assertEqual(result.returncode, 2)
        self.assertEqual(calls, [])

    def test_explicit_mode_overrides_bad_record(self):
        record = self.root / "bad-record"
        record.write_text('{"dependencyMode":"unknown"}')
        result, calls = self.run_cli("install", KOS_RELEASE_RECORD=str(record))
        self.assertEqual(result.returncode, 1)
        self.assertEqual(calls, [])
        self.assertIn("--deps=manual", result.stderr)
        self.assert_reaches_build_without_packages("install", "--deps=manual", KOS_RELEASE_RECORD=str(record))

    def test_unreadable_mode_has_an_actionable_error_without_a_traceback(self):
        record = self.root / "incomplete release.json"
        for data in ("{", "[]", "null"):
            with self.subTest(data=data):
                record.write_text(data)
                result, calls = self.run_cli("install", KOS_RELEASE_RECORD=str(record))
                self.assertEqual(result.returncode, 1)
                self.assertIn(str(record), result.stderr)
                self.assertIn("--deps=manual", result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                self.assertEqual(calls, [])
                self.assertFalse((self.root / "build").exists())

    def test_legacy_record_without_mode_defaults_to_auto_and_accepts_override(self):
        self.etc_release.write_text("ID=arch\n")
        record = self.root / "legacy.json"
        record.write_text(json.dumps({"version": "0.1.0", "revision": "legacy"}))
        output = self.assert_reaches_build_without_packages("install", KOS_RELEASE_RECORD=str(record))
        self.assertIn("auto (arch via pacman)", output)
        output = self.assert_reaches_build_without_packages("install", "--deps=manual",
                                                            KOS_RELEASE_RECORD=str(record))
        self.assertIn("manual (explicit manual mode)", output)
        self.assertNotIn("dependencyMode", json.loads(record.read_text()))

    def test_arch_installs_only_missing_package_with_askpass_then_retries(self):
        self.etc_release.write_text("ID=arch")
        self.stub("pacman", r'''
printf 'pacman %s\n' "$*" >> "$CALLS"
[[ "$*" != "-Q cmake" ]]
''')
        self.stub("sudo", r'''printf 'sudo %s\n' "$*" >> "$CALLS"''')
        result, calls = self.run_cli("install", CONFIGURE_FAIL="1", KOS_SUDO_ASKPASS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([c for c in calls if c.startswith("sudo ")], ["sudo -A pacman -S --needed -- cmake"])
        self.assertTrue(calls[0].startswith("cmake "), calls)
        self.assertTrue(calls[-1].startswith("cmake "), calls)
        self.assertFalse((self.root / "prefix").exists())

    def test_foreign_dnf_or_zypper_does_not_select_a_package_recipe(self):
        for system in ("mageia", "openmandriva", "solus"):
            with self.subTest(system=system):
                self.etc_release.write_text(f"ID={system}\nID_LIKE=fedora\n")
                stdout = self.assert_reaches_build_without_packages("install")
                self.assertIn(system, stdout)
                self.assertIn("manual", stdout)

    def test_explicit_manual_mode_skips_queries_with_matching_supported_recipe(self):
        self.etc_release.write_text('ID=fedora\nVERSION_ID="44"\n')
        stdout = self.assert_reaches_build_without_packages("install", "--deps=manual")
        self.assertIn("manual", stdout)

    def test_manual_mode_reaches_kwin_build_without_package_operations(self):
        self.etc_release.write_text("ID=opensuse-tumbleweed\n")
        self.assert_reaches_build_without_packages("kwin-rebuild", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON")

    def test_auto_uses_fallback_identity_and_stops_on_package_install_failure(self):
        self.usr_release.write_text('ID=fedora\nVERSION_ID="44"\n')
        # Return an installed provider for every queried package except CMake.
        self.stub("rpm", r'''
printf 'rpm %s\n' "$*" >> "$CALLS"
[[ "$*" != "-q --whatprovides cmake" ]]
''')
        result, calls = self.run_cli("install", CONFIGURE_FAIL="1")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("sudo dnf install -y cmake", calls)
        self.assertFalse(any(call.startswith("cmake --build ") for call in calls), calls)

        # The next invocation sees a working SDK and skips the failed installer.
        self.assert_reaches_build_without_packages("install")

    def test_unlisted_fedora_version_stays_manual_even_with_dnf(self):
        self.etc_release.write_text('ID=fedora\nVERSION_ID="43"\n')
        stdout = self.assert_reaches_build_without_packages("install")
        self.assertIn("no package recipe for fedora 43", stdout)

    def test_successful_configuration_skips_recipe_even_when_auto_is_selected(self):
        self.etc_release.write_text('ID=fedora\nVERSION_ID="44"\n')
        stdout = self.assert_reaches_build_without_packages("install", "--deps=auto")
        self.assertIn("auto (fedora 44 via dnf)", stdout)

    def test_nixos_core_install_keeps_the_declarative_path(self):
        (self.root.parent / "NIXOS").touch()
        (self.root / "flake.nix").touch()
        self.stub("nix", 'printf "nix %s\\n" "$*" >> "$CALLS"; exit 44')
        result, calls = self.run_cli("install", "--deps=manual")
        self.assertEqual(result.returncode, 44, (calls, result.stdout, result.stderr))
        self.assertIn("Dependencies: declarative", result.stdout)
        self.assertEqual(len(calls), 1, calls)
        self.assertTrue(calls[0].startswith("nix build "), calls)

    def test_saved_manual_mode_is_used_by_doctor_and_subsequent_installs(self):
        self.etc_release.write_text("ID=arch\n")
        record = self.root / "prefix/share/kos/release.json"
        record.parent.mkdir(parents=True)
        record.write_text(json.dumps({"dependencyMode": "manual"}))
        result, calls = self.run_cli("doctor")
        self.assertEqual(result.returncode, 0, (calls, result.stdout, result.stderr))
        self.assertIn("manual", result.stdout)
        result, calls = self.run_cli("install")
        self.assertEqual(result.returncode, 42, (calls, result.stdout, result.stderr))
        self.assertTrue(all(call.startswith("cmake ") for call in calls), calls)

    def test_unreachable_bus_is_informational_only_for_doctor(self):
        self.stub("dbus-send", "exit 1")
        result, calls = self.run_cli("doctor", "--deps=manual")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("session D-Bus unreachable", result.stdout)
        self.assertNotIn("KWin effects", result.stdout)
        self.assertTrue(all(call.startswith("cmake ") for call in calls), calls)
        self.assertFalse((self.root / "build").exists())
        result, calls = self.run_cli("install", "--deps=manual", KOS_SKIP_SYSTEMD="0")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("session D-Bus unreachable", result.stdout)
        self.assertEqual(calls, [])

    def test_session_mode_and_diagnostic_sections(self):
        for mode, code in (("Wayland", 0), ("X11", 1)):
            with self.subTest(mode=mode):
                self.stub("qdbus6", f'echo "Operation Mode: {mode}"')
                result, calls = self.run_cli("doctor", "--deps=manual")
                self.assertEqual(result.returncode, code, result.stdout + result.stderr)
                self.assertIn(f"compositor reports {mode}", result.stdout)
                headings = ("Build dependencies", "Desktop runtime", "Optional integrations")
                positions = [result.stdout.index(section) for section in headings]
                self.assertEqual(positions, sorted(positions))
                self.assertTrue(all(call.startswith("cmake ") for call in calls), calls)

    def test_doctor_reports_sdk_conflict_and_keeps_reporting_session(self):
        header = self.root / "config-kwin.h"
        header.write_text('#define KWIN_PLUGIN_VERSION_STRING "6.7.5"\n')
        self.stub("qdbus6", 'echo "KWin version: 6.7.5"')
        result, calls = self.run_cli("doctor", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON",
                                     KOS_KWIN_CONFIG_HEADER=str(header))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("SDK ABI 6.7.5", result.stderr)
        self.assertIn("target KWin 6.8.2", result.stderr)
        self.assertIn("KWin effects", result.stdout)
        self.assertIn("target version is 6.8.2", result.stdout)
        self.assertFalse((self.root / "build").exists())
        self.assertTrue(all(call.startswith("cmake ") for call in calls), calls)

    def test_build_without_session_retries_then_reuses_core_cache(self):
        self.etc_release.write_text("ID=opensuse-tumbleweed")
        prefix = self.root / "custom SDK"
        self.env.update(CMAKE_PREFIX_PATH=str(prefix), KOS_BUILD_TYPE="Release", DISPLAY="", WAYLAND_DISPLAY="",
                        DBUS_SESSION_BUS_ADDRESS="")
        self.stub("cmake", r'''
printf 'cmake %s\n' "$*" >> "$CALLS"
[[ $1 != --build ]] || exit 42
[[ -e "$CMAKE_PREFIX_PATH/installed" ]] || exit 43
mkdir -p "$4"
touch "$4/CMakeCache.txt"
''')
        result, calls = self.run_cli("build")
        self.assertEqual(result.returncode, 43, result.stderr)
        self.assertEqual(len(calls), 1)
        self.assertFalse((self.root / "build/kos-configure-inputs").exists())
        prefix.mkdir()
        (prefix / "installed").touch()
        self.assert_reaches_build_without_packages("build")
        self.assertIn("-DKOS_BUILD_KWIN_PLUGINS=OFF", self.log.read_text())
        self.assert_reaches_build_without_packages("build")
        self.assertEqual(len(self.log.read_text().splitlines()), 1)
        self.assertTrue(self.log.read_text().startswith("cmake --build "))
        # A failed reconfiguration can already have modified CMakeCache.txt.
        # Switching back to the last good options must retry configuration.
        (prefix / "installed").unlink()
        failed, _ = self.run_cli("build", KOS_BUILD_TYPE="Debug")
        self.assertEqual(failed.returncode, 43)
        (prefix / "installed").touch()
        self.assert_reaches_build_without_packages("build")
        self.assertIn("cmake -S ", self.log.read_text())
        self.env["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=/mock-bus"
        self.assert_reaches_build_without_packages("install", "--deps=manual")
        self.assertIn("cmake -S ", self.log.read_text())

    def test_plugin_only_rebuild_stops_before_staging_on_glass_failure(self):
        self.stub("cmake", r"""
printf 'cmake %s\n' "$*" >> "$CALLS"
case "$1" in
    -S) mkdir -p "$4" ;;
    --build)
        if [[ $2 == */kwin-effects-glass && $3 == --parallel ]]; then
            exit 46
        fi ;;
    *) exit 99 ;;
esac
""")
        result, calls = self.run_cli("kwin-rebuild", "--deps=manual", KOS_BUILD_KWIN_PLUGINS="ON")
        self.assertEqual(result.returncode, 46, result.stdout + result.stderr)
        self.assertEqual(sum(c.endswith("--target clean") for c in calls), 2)
        targets = [c for c in calls if "--target kos_bridge" in c]
        self.assertEqual(len(targets), 1)
        self.assertIn("kos_decoration kos_surface_shape", targets[0])
        self.assertFalse(any("--install" in c or c.startswith("sudo ") for c in calls))
        self.assertFalse((self.root / "build/system-install-stage").exists())

    def test_kwin_upgrade_reconfigures_both_trees_and_records_only_success(self):
        header = self.root / "config-kwin.h"
        self.env.update(KOS_KWIN_CONFIG_HEADER=str(header), KOS_BUILD_KWIN_PLUGINS="ON")
        self.stub("cmake", r'''
printf 'cmake %s\n' "$*" >> "$CALLS"
if [[ $1 == -S ]]; then
    mkdir -p "$4"
    touch "$4/CMakeCache.txt"
elif [[ $2 == */kwin-effects-glass && $3 == --parallel ]]; then
    exit "${GLASS_RESULT:-0}"
fi
''')
        self.stub("go", "exit 0")
        (self.root / "services/data-service").mkdir(parents=True)
        (self.root / "tools/release").mkdir()
        (self.root / "tools/release/source-release.py").touch()
        stamp = self.root / "build/kwin-plugin-api-version"
        for version, status, expected in (("6.8.1", 0, 2), ("6.8.1", 0, 0),
                                          ("6.8.2", 45, 2), ("6.8.2", 0, 2)):
            with self.subTest(version=version, status=status):
                header.write_text(f'#define KWIN_PLUGIN_VERSION_STRING "{version}"\n')
                result, calls = self.run_cli("build", GLASS_RESULT=str(status))
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertTrue(all(call.startswith("cmake ") for call in calls), calls)
                self.assertEqual(sum(c.startswith("cmake -S ") for c in calls), expected)
                self.assertEqual(sum(c.endswith("--target clean") for c in calls), expected)
                self.assertEqual(stamp.read_text().strip(), "6.8.1" if status else version)

    def test_build_records_the_sdk_selected_during_this_configuration(self):
        build = self.root / "build"
        build.mkdir()
        old = self.root / "previous SDK.h"
        new = self.root / "current SDK.h"
        old.write_text('#define KWIN_PLUGIN_VERSION_STRING "6.8.1"\n')
        new.write_text('#define KWIN_PLUGIN_VERSION_STRING "6.8.2"\n')
        (build / "kos-kwin-sdk-header").write_text(f"{old}\n")
        stamp = build / "kwin-plugin-api-version"
        stamp.write_text("6.8.1\n")
        self.stub("cmake", r'''
printf 'cmake %s\n' "$*" >> "$CALLS"
if [[ $1 == -S ]]; then
    mkdir -p "$4"
    touch "$4/CMakeCache.txt"
    printf '%s\n' "$NEW_SDK" > "$4/kos-kwin-sdk-header"
fi
''')
        self.stub("go", "exit 0")
        (self.root / "services/data-service").mkdir(parents=True)
        (self.root / "tools/release").mkdir()
        (self.root / "tools/release/source-release.py").touch()
        for expected in (2, 0):
            result, calls = self.run_cli("build", KOS_BUILD_KWIN_PLUGINS="ON",
                                         KOS_KWIN_CONFIG_HEADER="", NEW_SDK=str(new))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(stamp.read_text(), "6.8.2\n")
            self.assertEqual(sum(c.endswith("--target clean") for c in calls), expected)
            self.assertEqual(sum(c.startswith("cmake -S ") for c in calls), expected)

    def test_incompatible_runtime_stops_deployment_but_not_build(self):
        self.stub("qs", 'printf "%s\\n" "Quickshell 0.2.1"')
        result, calls = self.run_cli("install", "--deps=manual")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Quickshell", result.stdout + result.stderr)
        self.assertFalse(any(call.startswith("cmake --build ") for call in calls), calls)
        self.assert_reaches_build_without_packages("build")

    def test_unreachable_user_manager_stops_deployment_but_not_build(self):
        self.stub("systemctl", "exit 1")
        result, calls = self.run_cli("install", "--deps=manual")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("systemd --user", result.stdout + result.stderr)
        self.assertFalse(any(call.startswith("cmake --build ") for call in calls), calls)
        self.assert_reaches_build_without_packages("build")

    def test_disabled_plugins_do_not_bypass_desktop_checks(self):
        self.stub("plasmashell", 'printf "%s\\n" "plasmashell 5.27.12"')
        result, _ = self.run_cli("install", "--deps=manual")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("5.27.12", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
