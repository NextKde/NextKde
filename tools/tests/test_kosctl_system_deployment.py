"""Exercise system deployment using a private prefix and a recording sudo stub."""
from pathlib import Path
import unittest

if __package__:
    from .kosctl_fixture import KosctlCliFixture, ROOT
else:
    from kosctl_fixture import KosctlCliFixture, ROOT


class DesktopDeployment(KosctlCliFixture):
    def setUp(self):
        super().setUp()
        self.prefix = Path(self.env["KOS_PREFIX"])
        self.config = Path(self.env["XDG_CONFIG_HOME"])
        self.shell = self.prefix / "share/plasma/shells/org.kos.desktop"
        self.laf = self.prefix / "share/plasma/look-and-feel/org.kos.desktop"
        self.state = self.prefix / "share/kos/plasma-shell-state"
        self.key = self.config / "shell-package"
        self.config.mkdir()
        self.key.write_text("previous.shell\n")
        self.env.update(HOME=str(self.root.parent), XDG_DATA_HOME=str(self.root / "data"),
                        XDG_STATE_HOME=str(self.root / "state"), SHELL_KEY=str(self.key))
        (self.root / "apps").symlink_to(ROOT / "apps")
        self.stub("kreadconfig6", r'''
[[ ${FAIL_READ:-0} == 0 ]] || exit 1
if [[ $* == *ShellPackage* ]]; then cat "$SHELL_KEY"; fi
''')
        self.stub("kwriteconfig6", r'''
echo "config $*" >> "$CALLS"
if [[ $* == *ShellPackage* ]]; then
    [[ ${FAIL_WRITE:-0} == 0 ]] || exit 1
    [[ ${IGNORE_WRITE:-0} == 0 ]] || exit 0
    if [[ ${!#} == --delete ]]; then : >"$SHELL_KEY"; else echo "${!#}" >"$SHELL_KEY"; fi
fi
''')
        self.stub("qdbus6", 'echo "bus $*" >> "$CALLS"')

    def test_lock_only_round_trip_restores_original_choice(self):
        self.remove_modules("build", "dependencies", "diagnostics", "runtime", "nix",
                            "privilege.sh", "deployment/kwin-files.sh")
        for _ in range(2):
            result, _ = self.run_cli("install", "lockscreen")
            self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.key.read_text().strip(), "org.kos.desktop")
        self.assertEqual(self.state.read_text().strip(), "previous.shell")
        for root in (self.laf, self.shell):
            self.assertTrue((root / "contents/lockscreen/LockScreen.qml").is_file())
            self.assertFalse((root / "tests").exists())
        result, _ = self.run_cli("uninstall", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.key.read_text().strip(), "previous.shell")
        self.assertFalse(self.state.exists())
        self.assertFalse(self.shell.exists())
        self.assertFalse(self.laf.exists())

    def test_removing_optional_skin_preserves_core_takeover(self):
        unit = self.config / "systemd/user/kos-shell.service"
        unit.parent.mkdir(parents=True)
        unit.touch()
        result, _ = self.run_cli("install", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        result, _ = self.run_cli("uninstall", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.shell / "contents/defaults").is_file())
        self.assertFalse((self.shell / "contents/lockscreen").exists())
        self.assertFalse(self.laf.exists())
        self.assertEqual(self.key.read_text().strip(), "org.kos.desktop")
        self.assertEqual(self.state.read_text().strip(), "previous.shell")

    def test_restore_failure_keeps_package_and_saved_key_for_retry(self):
        result, _ = self.run_cli("install", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        for options in (("uninstall",), ("uninstall", "lockscreen")):
            for failure in ("FAIL_WRITE", "FAIL_READ", "IGNORE_WRITE"):
                with self.subTest(options=options, failure=failure):
                    result, _ = self.run_cli(*options, **{failure: "1"})
                    self.assertNotEqual(result.returncode, 0)
                    self.assertTrue((self.shell / "contents/defaults").is_file())
                    self.assertEqual(self.state.read_text().strip(), "previous.shell")
        result, _ = self.run_cli("uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.key.read_text().strip(), "previous.shell")

    def test_uninstall_keeps_later_user_choice(self):
        result, _ = self.run_cli("install", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.key.write_text("custom.shell\n")
        result, calls = self.run_cli("uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.key.read_text().strip(), "custom.shell")
        self.assertFalse(any("changeShell" in c for c in calls))
        self.assertFalse(self.shell.exists())
        self.assertFalse(self.state.exists())

    def test_default_shell_and_wallpaper_survive_round_trip(self):
        self.key.write_text("")
        old = self.config / "plasma-org.kde.plasma.desktop-appletsrc"
        old.write_text("[Containments][12]\nplugin=org.kde.plasma.folder\n"
                       "[Containments][12][Wallpaper]\nImage=original\n"
                       "[Containments][13]\nplugin=org.kde.panel\n")
        result, _ = self.run_cli("install", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        copied = self.config / "plasma-org.kos.desktop-appletsrc"
        self.assertEqual(copied.read_text(), "[Containments][12]\nplugin=org.kde.desktopcontainment\n"
                         "[Containments][12][Wallpaper]\nImage=original\n")
        self.assertIn("org.kde.plasma.folder", old.read_text())
        result, _ = self.run_cli("uninstall", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.key.read_text(), "")
        self.assertTrue(copied.exists())

    def test_fallback_only_edits_the_shell_group(self):
        # Hide both KDE utilities without depending on the test host's PATH.
        module = self.root / "tools/lib/deployment/plasma.sh"
        module.write_text(module.read_text().replace("command -v k", "command -v missing-k"))
        config = self.config / "plasmashellrc"
        original = "[Other]\nShellPackage=keep\n[Shell]\nShellPackage=old\nOther=keep\n"
        config.write_text(original)
        result, _ = self.run_cli("install", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(config.read_text(), original.replace("=old", "=org.kos.desktop"))
        result, _ = self.run_cli("uninstall", "lockscreen")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(config.read_text(), original)

    def test_core_skin_removal_never_follows_link_to_source(self):
        unit = self.config / "systemd/user/kos-shell.service"
        unit.parent.mkdir(parents=True)
        unit.touch()
        source = self.root / "theme-source"
        item = source / "contents/lockscreen/LockScreen.qml"
        item.parent.mkdir(parents=True)
        item.touch()
        self.shell.parent.mkdir(parents=True)
        self.shell.symlink_to(source)
        for root in (True, False):
            if not root:
                self.shell.unlink()
                self.shell.mkdir()
                (self.shell / "contents").symlink_to(source / "contents")
            result, _ = self.run_cli("uninstall", "lockscreen")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(item.exists())


class PluginDeployment(KosctlCliFixture):
    def setUp(self):
        super().setUp()
        self.prefix = Path(self.env["KOS_PREFIX"])
        self.system = self.root.parent / "system prefix"
        self.system.mkdir(mode=0o755)
        self.plugins = self.system / "lib/qt6/plugins/kwin/effects/plugins"
        self.plugin = self.plugins / "kos_bridge.so"
        self.manifest = self.prefix / "share/kos/kwin-system-files.manifest"
        self.state = self.manifest.with_name("kwin-effect-state")
        self.manifest.parent.mkdir(parents=True)
        self.env.update(HOME=str(self.root.parent), TEST_SYSTEM=str(self.system),
                        KOS_BUILD_KWIN_PLUGINS="ON", KOS_SUDO_ASKPASS="1",
                        KOS_KWIN_CONFIG_HEADER=str(self.root / "missing-header"))
        common = self.root / "tools/lib/common.sh"
        common.write_text(common.read_text().replace("kwin_system_prefix=/usr", 'kwin_system_prefix="$TEST_SYSTEM"'))
        files = self.root / "tools/lib/deployment/kwin-files.sh"
        files.write_text(files.read_text().replace("${metadata%:*} == 0", "${metadata%:*} == $EUID"))
        self.stub("pkg-config", "exit 1")
        self.stub("systemctl", 'echo "service $*" >> "$CALLS"')
        self.stub("qdbus6", 'echo "bus $*" >> "$CALLS"')
        self.stub("kreadconfig6", 'if [[ $* == *blurEnabled* ]]; then echo false; fi')
        self.stub("kwriteconfig6", 'echo "config $*" >> "$CALLS"')
        self.stub("getenforce", 'echo "${LABEL:-Disabled}"')
        self.stub("restorecon", "exit 99")  # Only the recording sudo should handle it.
        settings = self.prefix / "bin/kos-settings"
        settings.parent.mkdir()
        settings.write_text('#!/bin/bash\necho "settings $*" >> "$CALLS"\n')
        settings.chmod(0o755)
        self.stub("cmake", r'''
set -eu
case "$1" in
    -S) mkdir -p -- "$4" ;;
    --install)
        [[ $4 == "$TEST_SYSTEM" && ${6:-} == kwin_plugins ]] || exit 0
        dir="$DESTDIR$4/${LAYOUT:-lib}/qt6/plugins/kwin/effects/plugins"
        mkdir -p -- "$dir"
        plugin="$dir/kos_bridge.so"
        case ${BAD_STAGE:-} in
            empty) exit 0 ;;
            link) ln -s /dev/null "$plugin"; exit 0 ;;
            pipe) mkfifo "$plugin"; exit 0 ;;
            extra) touch "$DESTDIR$4/unrelated" ;;
            mode) chmod 0775 "$dir" ;;
            abi) echo org.kde.kwin.EffectPluginFactory6.7.5 > "$plugin"; exit 0 ;;
        esac
        echo new > "$plugin"
        echo glass > "$dir/glass.so"
        chmod "${FILE_MODE:-0755}" "$plugin"
        ;;
esac
''')
        # This executable never invokes sudo. It accepts a closed set of commands
        # and only operates on paths in the private prefix.
        self.stub("sudo", r'''
set -eu
echo "sudo $*" >> "$CALLS"
[[ $1 != -A ]] || shift
case $1 in
    -n) [[ ${DENY:-0} == 0 ]] || exit 1
        if [[ ${TAMPER:-0} == 1 ]]; then
            echo tampered > "$KOS_BUILD_DIR/system-install-stage$TEST_SYSTEM/lib/qt6/plugins/kwin/effects/plugins/kos_bridge.so"
        fi
        exit 0 ;;
    -v) exit 1 ;;
esac
for path in "$@"; do
    case "$path" in
        "$TEST_SYSTEM"/*) [[ $(realpath -m -- "$path") == "$TEST_SYSTEM/"* ]] || exit 88 ;;
        /dev/stdin) ;;
        */*) exit 88 ;;
    esac
done
case $1 in
    cp) [[ ${FAIL_COPY:-0} == 0 ]] || exit 72
        if [[ ${CANCEL_COPY:-0} == 1 ]]; then kill -TERM 0; fi
        shift
        [[ $1 == -T && $2 == --no-preserve=ownership ]] || exit 89
        shift 2
        [[ $1 != -Z ]] || shift
        exec cp -T "$@" ;;
    mv) if [[ ${FAIL_RENAME:-0} == 1 && ${!#} == */kos_bridge.so && $4 == */.kos-* ]]; then exit 73; fi ;;
    rm) [[ ${FAIL_REMOVE:-0} == 0 ]] || exit 74
        if [[ ${FAIL_STALE:-0} == 1 && $4 == *.so && $# == 5 ]]; then
            rm -f -- "$4"
            exit 74
        fi ;;
    restorecon) [[ ${FAIL_RESTORECON:-0} == 0 ]] || exit 75
        exit 0 ;;
    install|mktemp|sha256sum|chmod|ln) ;;
    *) exit 89 ;;
esac
exec "$@"
''')

    def rebuild(self, **env):
        return self.run_cli("kwin-rebuild", "--deps=manual", **env)

    def seed_old(self):
        self.plugins.mkdir(parents=True)
        self.plugin.write_text("old")
        self.stale = self.plugins / "quickshell_context_menu_input.so"
        self.stale.write_text("retired")
        self.previous = f"{self.plugin}\n{self.stale}\n"
        self.manifest.write_text(self.previous)

    def test_rebuild_only_publishes_files_and_retires_old_entries(self):
        self.remove_modules("runtime/launch.sh", "diagnostics/runtime.sh", "diagnostics/doctor.sh")
        self.seed_old()
        unrelated = self.plugins / "other.so"
        unrelated.touch()
        with self.plugin.open() as mapped:
            result, calls = self.rebuild()
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(mapped.read(), "old")
        self.assertEqual(self.plugin.read_text(), "new\n")
        self.assertEqual(self.plugin.stat().st_mode & 0o777, 0o755)
        self.assertFalse(self.stale.exists())
        self.assertTrue(unrelated.exists())
        self.assertIn(str(self.plugin), self.manifest.read_text().splitlines())
        self.assertFalse(self.state.exists())
        self.assertFalse((self.prefix / "share/plasma").exists())
        self.assertFalse(any(c.startswith(("settings ", "config ", "service ", "bus ")) for c in calls), calls)
        self.assertTrue(any("cp -T --no-preserve=ownership" in c for c in calls))
        self.assertFalse(any("-Z" in c or "restorecon" in c for c in calls))
        result, calls = self.run_cli("uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.plugin.exists())
        self.assertTrue(unrelated.exists())
        self.assertFalse(any(c.startswith(("settings ", "config ")) for c in calls))

    def test_denial_copy_failure_and_changed_content_keep_previous_install(self):
        self.remove_modules("deployment/core.sh", "deployment/plasma.sh", "deployment/kwin.sh",
                            "deployment/lockscreen.sh", "runtime", "nix")
        self.seed_old()
        for problem in ("DENY", "FAIL_COPY", "TAMPER", "FAIL_RENAME"):
            with self.subTest(problem=problem):
                result, calls = self.rebuild(**{problem: "1"})
                self.assertNotEqual(result.returncode, 0, calls)
                self.assertIn("sudo -A -n true", calls)
                if problem == "DENY":
                    self.assertIn("sudo -A -v", calls)
                if problem == "TAMPER":
                    self.assertIn("staging changed", result.stderr)
                self.assertEqual(self.manifest.read_text(), self.previous)
                self.assertEqual(self.plugin.read_text(), "old")
                self.assertEqual(self.stale.read_text(), "retired")
                self.assertEqual(set(self.plugins.iterdir()), {self.plugin, self.stale}, result.stderr)

    def test_cancellation_during_publication_finishes_and_reports_success(self):
        self.seed_old()
        result, calls = self.rebuild(CANCEL_COPY="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("KWin effects rebuilt for KWin", result.stdout)
        self.assertEqual(self.plugin.read_text(), "new\n")
        self.assertFalse(self.stale.exists())
        self.assertIn(str(self.plugin), self.manifest.read_text().splitlines())
        self.assertEqual(set(self.plugins.iterdir()), {self.plugin, self.plugins / "glass.so"})

    def test_relabel_or_partial_stale_removal_failure_rolls_back(self):
        self.seed_old()
        second = self.plugins.parent / "kos_bridge.so"
        second.write_text("legacy")
        original = self.previous + f"{second}\n"
        self.manifest.write_text(original)
        for failure, code in (("FAIL_RESTORECON", 75), ("FAIL_STALE", 74)):
            with self.subTest(failure=failure):
                result, calls = self.rebuild(LABEL="Enforcing", **{failure: "1"})
                self.assertEqual(result.returncode, code, calls)
                self.assertNotIn("rollback failed", result.stderr)
                self.assertEqual(self.manifest.read_text(), original)
                self.assertEqual(self.plugin.read_text(), "old")
                self.assertEqual(self.stale.read_text(), "retired")
                self.assertEqual(second.read_text(), "legacy")
                self.assertEqual(set(self.plugins.parent.rglob("*")),
                                 {self.plugins, self.plugin, self.stale, second})

    def test_legacy_offline_blur_record_and_damaged_state(self):
        self.seed_old()
        self.state.write_text("blurEnabled=bad\n")
        result, calls = self.run_cli("uninstall")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Invalid saved blur setting", result.stderr)
        self.assertFalse(any(c.startswith(("settings ", "config ", "sudo ")) for c in calls))
        self.assertTrue(self.plugin.exists())
        self.state.write_text("blurEnabled=\n")
        result, calls = self.run_cli("uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any("blurEnabled --type bool true" in c for c in calls))
        self.assertFalse(self.state.exists())
        self.assertFalse(self.plugin.exists())

    def test_reject_invalid_stage_before_authorization(self):
        for problem in ("empty", "link", "pipe", "extra", "mode", "abi", "0664", "4755"):
            with self.subTest(problem=problem):
                result, calls = self.rebuild(**{("FILE_MODE" if problem.isdigit() else "BAD_STAGE"): problem})
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(c.startswith("sudo ") for c in calls), calls)
                self.assertFalse(self.manifest.exists())

    def test_manifest_paths_and_directory_aliases_cannot_escape(self):
        outside = self.root.parent / "outside"
        outside.mkdir()
        (self.system / "lib").symlink_to(outside)
        for path in (self.plugin, self.system / "bin/other", self.system / "lib64/../bin/other", outside):
            self.manifest.write_text(f"{path}\n")
            result, calls = self.run_cli("uninstall")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("unsafe manifest entry", result.stderr)
            self.assertFalse(any(c.startswith("sudo ") for c in calls), calls)
            self.assertTrue(self.manifest.exists())
        result, calls = self.rebuild()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(c.startswith("sudo ") for c in calls), calls)

    def test_active_selinux_relabels_multiarch_and_lib64_files(self):
        (self.system / "lib64").symlink_to("lib")
        for mode, layout in (("Enforcing", "lib/x86_64-linux-gnu"), ("Permissive", "lib64")):
            result, calls = self.rebuild(LABEL=mode, LAYOUT=layout)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(any("cp -T --no-preserve=ownership -Z " in c for c in calls))
            self.assertTrue(any("restorecon" in c for c in calls))
        self.assertTrue(self.plugin.exists())

    def test_active_selinux_still_uses_destination_labels_without_restorecon(self):
        # Hide the optional utility in the fixture even if the host provides it.
        module = self.root / "tools/lib/deployment/kwin-files.sh"
        module.write_text(module.read_text().replace("command -v restorecon", "command -v missing-restorecon"))
        result, calls = self.rebuild(LABEL="Enforcing")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any("cp -T --no-preserve=ownership -Z " in c for c in calls))
        self.assertFalse(any("restorecon" in c for c in calls))

    def test_uninstall_retries_without_notifying_or_reloading_kwin(self):
        self.seed_old()
        self.state.write_text("blurEnabled=false\n")
        result, calls = self.run_cli("uninstall", FAIL_REMOVE="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.state.exists())
        self.assertTrue(self.plugin.exists())
        self.assertEqual(self.manifest.read_text(), self.previous)
        self.assertFalse(any("--delete" in c for c in calls))
        result, retry = self.run_cli("uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("settings --restore-window-defaults", retry)
        self.assertTrue(any("blurEnabled --type bool false" in c for c in retry))
        self.assertFalse(any("--notify" in c or "org.kde.KWin" in c for c in calls + retry))
        self.assertFalse(self.state.exists())
        self.assertFalse(self.manifest.exists())
        self.assertFalse(self.plugin.exists())


if __name__ == "__main__":
    unittest.main()
