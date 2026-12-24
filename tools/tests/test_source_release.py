"""Run in a VM or hosted CI only; never installs or launches the desktop."""
import importlib.util
import io
import json
import os
import shutil
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import urllib.error

spec = importlib.util.spec_from_file_location("source_release", Path(__file__).parents[1] / "release/source-release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class SelectionTests(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory()
        self.addCleanup(self.workspace.cleanup)
        self.remote = Path(self.workspace.name) / "origin"
        self.root = Path(self.workspace.name) / "checkout"
        self.remote.mkdir()
        self.git(self.remote, "init", "-b", "main")
        self.git(self.remote, "config", "user.name", "VM Test")
        self.git(self.remote, "config", "user.email", "vm@example.invalid")
        (self.remote / "VERSION").write_text("0.1.0\n")
        self.git(self.remote, "add", "VERSION")
        self.git(self.remote, "commit", "-m", "first release")
        self.git(self.remote, "tag", "-a", "v0.1.0", "-m", "first release")
        self.first = self.git(self.remote, "rev-parse", "HEAD")
        (self.remote / "VERSION").write_text("0.2.0-dev\n")
        self.git(self.remote, "commit", "-am", "continue development")
        self.git(self.remote, "tag", "v9.9.9")  # deliberately mismatched tag
        self.latest = self.git(self.remote, "rev-parse", "HEAD")
        subprocess.run(["git", "clone", str(self.remote), str(self.root)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    @staticmethod
    def git(root, *args):
        return subprocess.check_output(["git", "-C", str(root), *args], text=True, stderr=subprocess.DEVNULL).strip()

    def test_explicit_annotated_tag_selects_exact_commit(self):
        release.select(self.root, "v0.1.0")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.first)
        self.assertEqual(self.git(self.root, "rev-parse", "main"), self.latest)
        self.assertEqual(release.identity(self.root)["version"], "0.1.0")
        self.assertEqual(self.git(self.root, "rev-parse", "--is-shallow-repository"), "false")

    def test_shallow_selection_does_not_download_removed_iteration_blobs(self):
        capture = self.remote / "old-iteration.bin"
        capture.write_bytes(os.urandom(4096))
        self.git(self.remote, "add", ".")
        self.git(self.remote, "commit", "-m", "old UI iteration capture")
        blob = self.git(self.remote, "rev-parse", "HEAD:old-iteration.bin")
        capture.unlink()
        (self.remote / "VERSION").write_text("0.1.1\n")
        self.git(self.remote, "add", "-A")
        self.git(self.remote, "commit", "-m", "clean source release")
        self.git(self.remote, "tag", "v0.1.1")
        expected = self.git(self.remote, "rev-parse", "HEAD")
        (self.remote / "VERSION").write_text("0.2.0-dev\n")
        self.git(self.remote, "commit", "-am", "continue development")
        shutil.rmtree(self.root)
        subprocess.run(["git", "clone", "--depth", "1", self.remote.as_uri(), str(self.root)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        release.select(self.root, "v0.1.1")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), expected)
        self.assertEqual(self.git(self.root, "rev-parse", "--is-shallow-repository"), "true")
        historical = subprocess.run(["git", "-C", str(self.root), "cat-file", "-e", blob], capture_output=True)
        self.assertNotEqual(historical.returncode, 0, "Removed screenshot history was downloaded")

    def test_stable_resolves_then_uses_exact_tag(self):
        with patch.object(release, "latest_release", return_value="v0.1.0"):
            release.select(self.root, "stable")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.first)

    def test_check_main_reports_upstream_without_moving_head(self):
        (self.remote / "VERSION").write_text("0.2.1\n")
        self.git(self.remote, "commit", "-am", "newer development")
        expected = self.git(self.remote, "rev-parse", "HEAD")
        data = release.check(self.root, "main")
        self.assertEqual(data["channel"], "main")
        self.assertEqual(data["target"], "origin/main")
        self.assertEqual(data["tag"], "")
        self.assertEqual(data["revision"], expected)
        self.assertEqual(data["behind"], 1)
        self.assertEqual(data["ahead"], 0)
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_check_stable_reports_tag_without_moving_head(self):
        with patch.object(release, "latest_release", return_value="v0.1.0"):
            data = release.check(self.root, "stable")
        self.assertEqual(data["channel"], "stable")
        self.assertEqual(data["target"], "v0.1.0")
        self.assertEqual(data["tag"], "v0.1.0")
        self.assertEqual(data["revision"], self.first)
        self.assertEqual(data["behind"], 0)
        self.assertEqual(data["ahead"], 1)
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_check_failed_fetch_raises_and_leaves_head(self):
        with patch.object(release, "latest_release", return_value="v8.8.8"):
            with self.assertRaises(subprocess.CalledProcessError):
                release.check(self.root, "stable")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_check_cli_rejects_another_repository(self):
        result = subprocess.run(["python3", str(Path(__file__).parents[1] / "release/source-release.py"),
            "--root", str(self.root), "check", "main", "--repo", "https://github.com/other/repository.git"],
            text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("differs", result.stderr)
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_development_can_follow_detached_tag(self):
        release.select(self.root, "v0.1.0")
        release.select(self.root, "main")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_update_across_module_boundary_uses_selected_tree(self):
        tools = Path(__file__).resolve().parents[1]
        target = self.remote / "tools"
        (target / "release").mkdir(parents=True)
        shutil.copy2(tools.parent / ".gitignore", self.remote)
        shutil.copy2(tools / "release/source-release.py", target / "release")
        # The earlier revision has the source selector but no Bash modules.
        (self.remote / "VERSION").write_text("0.1.1\n")
        (target / "kosctl").write_text(
            '#!/bin/bash\nset -eu\n[[ $1 == update ]]\n'
            'exec python3 "$(dirname "$0")/release/source-release.py" select "$2"\n')
        (target / "kosctl").chmod(0o755)
        self.git(self.remote, "add", ".gitignore", "tools", "VERSION")
        self.git(self.remote, "commit", "-m", "standalone selector")
        self.git(self.remote, "tag", "v0.1.1")
        shutil.copy2(tools / "kosctl", target)
        shutil.copytree(tools / "lib", target / "lib")
        (self.remote / "VERSION").write_text("0.2.0\n")
        self.git(self.remote, "add", "tools", "VERSION")
        self.git(self.remote, "commit", "-m", "ship modular CLI")
        revision = self.git(self.remote, "rev-parse", "HEAD")
        release.select(self.root, "v0.1.1")
        # A local flake output must not make an otherwise clean checkout dirty.
        (self.root / "result").symlink_to(self.root.parent / "store-output")

        record = self.root.parent / "previous release.json"
        record.write_text(json.dumps({"version": "0.1.1", "revision": "legacy"}))
        env = dict(os.environ, KOS_RELEASE_RECORD=str(record), HOME=self.workspace.name)

        def invoke(*args):
            return subprocess.run([str(self.root / "tools/kosctl"), *args], cwd=self.root.parent,
                                  env=env, text=True, capture_output=True, timeout=15, check=True).stdout

        for _ in range(2):
            self.assertFalse((self.root / "tools/lib").exists())
            invoke("update", "main")
            self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), revision)
            invoke("nix-status")  # Exercise the selected revision's module loader.
            for module in (tools / "lib").rglob("*.sh"):
                selected = self.root / "tools" / module.relative_to(tools)
                self.assertEqual(selected.read_bytes(), module.read_bytes(), module)
            version = invoke("version")
            self.assertIn("Installed: 0.1.1 (legacy)", version)
            self.assertIn(f"Source: 0.2.0 ({revision})", version)
            self.assertEqual(self.git(self.root, "status", "--porcelain"), "")
            invoke("update", "v0.1.1")
        self.assertFalse((self.root / "tools/lib").exists())

    def test_untracked_file_blocks_switch(self):
        (self.root / "personal.qml").write_text("keep this")
        with self.assertRaisesRegex(ValueError, "local changes"):
            release.select(self.root, "v0.1.0")
        self.assertEqual((self.root / "personal.qml").read_text(), "keep this")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_modified_version_blocks_switch(self):
        (self.root / "VERSION").write_text("0.3.0-dev\n")
        with self.assertRaisesRegex(ValueError, "local changes"):
            release.select(self.root, "v0.1.0")

    def test_failed_fetch_does_not_reuse_previous_fetch_head(self):
        release.select(self.root, "v0.1.0")
        with self.assertRaises(subprocess.CalledProcessError):
            release.select(self.root, "v8.8.8")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.first)

    def test_wrong_tag_version_does_not_checkout(self):
        with self.assertRaisesRegex(ValueError, "disagrees"):
            release.select(self.root, "v9.9.9")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.latest)

    def test_other_repository_does_not_change_origin(self):
        with self.assertRaisesRegex(ValueError, "differs"):
            release.select(self.root, "main", "https://github.com/other/repository.git")
        self.assertEqual(self.git(self.root, "remote", "get-url", "origin"), str(self.remote))

    def stamp(self, destination, *extra):
        built = destination.with_suffix(".build.json")
        built.write_text(json.dumps({"version": "0.1.0", "revision": "built-commit", "tag": "", "dirty": False}))
        subprocess.run(["python3", str(Path(__file__).parents[1] / "release/source-release.py"),
            "--root", str(self.root), "stamp", str(destination), "--from-file", str(built), *extra],
            check=True, capture_output=True, text=True)
        return json.loads(destination.read_text())

    def test_stamp_without_source_root_omits_it(self):
        data = self.stamp(Path(self.workspace.name) / "release.json")
        self.assertNotIn("sourceRoot", data)
        self.assertEqual(data["revision"], "built-commit")

    def test_stamp_records_resolved_source_root(self):
        source = self.root / ".."
        data = self.stamp(Path(self.workspace.name) / "release.json", "--source-root", str(source))
        self.assertEqual(data["sourceRoot"], str(source.resolve()))
        self.assertEqual(data["revision"], "built-commit")

    def test_stamp_is_snapshot_not_current_checkout(self):
        record = Path(self.workspace.name) / "installed" / "release.json"
        release.write_identity(record, release.identity(self.root))
        release.select(self.root, "v0.1.0")
        self.assertEqual(json.loads(record.read_text())["revision"], self.latest)
        self.assertEqual(release.identity(self.root)["revision"], self.first)

    def test_archive_does_not_inherit_enclosing_git_identity(self):
        archive = self.root / "archive"
        archive.mkdir()
        (archive / "VERSION").write_text("0.1.0\n")
        self.assertEqual(release.identity(archive)["revision"], "unknown")


class ApiTests(unittest.TestCase):
    def test_no_release_does_not_fall_back_to_main(self):
        error = urllib.error.HTTPError("https://api.github.com", 404, "Not Found", {}, None)
        with patch.object(release.urllib.request, "urlopen", side_effect=error):
            with self.assertRaisesRegex(ValueError, "No latest official release"):
                release.latest_release("https://github.com/SuceV587/NextKde.git")

    def test_rate_limit_is_explained(self):
        error = urllib.error.HTTPError("https://api.github.com", 403, "Forbidden", {}, None)
        with patch.object(release.urllib.request, "urlopen", side_effect=error):
            with self.assertRaisesRegex(ValueError, "rate limit"):
                release.latest_release("https://github.com/SuceV587/NextKde.git")

    def test_unreachable_api_is_explained(self):
        error = urllib.error.URLError("Name or service not known")
        with patch.object(release.urllib.request, "urlopen", side_effect=error):
            with self.assertRaisesRegex(ValueError, "Cannot reach api.github.com"):
                release.latest_release("https://github.com/SuceV587/NextKde.git")

    def test_prerelease_rejected_even_if_api_returns_it(self):
        payload = io.BytesIO(json.dumps({"tag_name": "v0.1.0-rc.1", "prerelease": True}).encode())
        with patch.object(release.urllib.request, "urlopen", return_value=payload):
            with self.assertRaisesRegex(ValueError, "not a stable"):
                release.latest_release("https://github.com/SuceV587/NextKde.git")

    def test_canonical_api_repository_and_stable_tag(self):
        payload = io.BytesIO(json.dumps({"tag_name": "v0.1.0", "prerelease": False, "draft": False}).encode())
        with patch.object(release.urllib.request, "urlopen", return_value=payload) as request:
            self.assertEqual(release.latest_release("https://github.com/SuceV587/NextKde.git"), "v0.1.0")
        self.assertEqual(request.call_args.args[0].full_url, "https://api.github.com/repos/SuceV587/NextKde/releases/latest")


class CliTests(unittest.TestCase):
    def test_version_reports_installed_and_source_without_creating_build_directory(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "tools/release").mkdir(parents=True)
            original = Path(__file__).parents[1]
            for name in ("kosctl", "release/source-release.py"):
                shutil.copy(original / name, root / "tools" / name)
            (root / "VERSION").write_text("0.2.0-dev\n")
            record = root / "installed" / "share" / "kos" / "release.json"
            release.write_identity(record, {"version": "0.1.0", "revision": "installed-commit", "dirty": False})
            result = subprocess.run(["bash", str(root / "tools" / "kosctl"), "version"],
                env={**os.environ, "KOS_PREFIX": str(root / "installed"), "KOS_RELEASE_RECORD": str(record)},
                text=True, capture_output=True, check=True)
            self.assertIn("Installed: 0.1.0 (installed-commit)", result.stdout)
            self.assertIn("Source: 0.2.0-dev (unknown)", result.stdout)
            self.assertFalse((root / ".build").exists())

    def test_version_without_git_still_reports_archive_version(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("0.1.0\n")
            with patch.object(release, "git", side_effect=FileNotFoundError("git")):
                self.assertEqual(release.identity(root)["revision"], "unknown")


if __name__ == "__main__":
    unittest.main()
