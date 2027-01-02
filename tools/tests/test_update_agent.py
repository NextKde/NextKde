"""Run in a VM or hosted CI only; never runs sudo, a build, or an install.

The agent is driven as a subprocess against a throwaway checkout, a local
"remote", and fake askpass/kosctl scripts placed first on PATH.
"""
import fcntl
import importlib.machinery
import importlib.util
import json
import os
from datetime import datetime, timedelta
from pathlib import Path
import pty
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

AGENT = Path(__file__).parents[1] / "update/kos-update-agent.py"
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/common"))
import agent_logs


def load_agent():
    spec = importlib.util.spec_from_loader(
        "kos_update_agent",
        importlib.machinery.SourceFileLoader("kos_update_agent", str(AGENT)),
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


STATUS_KEYS = {
    "schemaVersion", "state", "stage", "checkedAt", "startedAt", "finishedAt",
    "sourceRoot", "channel", "branch", "upstream", "dirty", "ahead", "behind",
    "canFastForward", "sourceAhead", "installedVersion", "installedRevision",
    "sourceVersion", "sourceRevision", "logPath", "needsRestart", "error",
}
FAKE_KOSCTL = """#!{python}
import json, os, pathlib, sys
with pathlib.Path(os.environ["FAKE_CALLS"]).open("a") as stream:
    stream.write("args={{}}\\n".format(" ".join(sys.argv[1:])))
    stream.write("askpass={{}}\\n".format(os.environ.get("KOS_SUDO_ASKPASS", "")))
    stream.write("sudoaskpass={{}}\\n".format(os.environ.get("SUDO_ASKPASS", "")))
    stream.write("cwd={{}}\\n".format(os.getcwd()))
status = os.environ.get("FAKE_STATUS")
if status:
    data = json.loads(pathlib.Path(status).read_text())
    with pathlib.Path(os.environ["FAKE_CALLS"]).open("a") as stream:
        stream.write("status={{}}/{{}}\\n".format(data["state"], data["stage"]))
record = os.environ.get("FAKE_RECORD")
if record and os.environ.get("FAKE_VERSION"):
    pathlib.Path(record).write_text(json.dumps({{
        "version": os.environ["FAKE_VERSION"],
        "revision": "installed-after-update",
        "tag": "",
        "dirty": False,
        "sourceRoot": os.environ.get("FAKE_SOURCE_ROOT", ""),
    }}))
output = int(os.environ.get("FAKE_OUTPUT_BYTES", "0"))
if output:
    sys.stdout.write("A" * output)
sys.stdout.write("kosctl-output-marker\\n")
sys.exit(int(os.environ.get("FAKE_EXIT", "0")))
"""


class UpdateAgentTests(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory()
        self.addCleanup(self.workspace.cleanup)
        base = Path(self.workspace.name)
        self.remote = base / "origin"
        self.root = base / "checkout"
        self.bin = base / "bin"
        self.state_home = base / "state"
        self.home = base / "home"
        self.calls = base / "kosctl-calls.log"
        self.record = base / "release.json"
        self.bin.mkdir()
        self.home.mkdir()
        self.remote.mkdir()
        self.fake_kosctl = base / "fake-kosctl"
        self.git(self.remote, "init", "-b", "main")
        self.configure(self.remote)
        (self.remote / "VERSION").write_text("0.1.0\n")
        self.git(self.remote, "add", ".")
        self.git(self.remote, "commit", "-m", "first release")
        subprocess.run(["git", "clone", str(self.remote), str(self.root)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.configure(self.root)
        self.head = self.git(self.root, "rev-parse", "HEAD")
        self.write_script(self.fake_kosctl, FAKE_KOSCTL.format(python=sys.executable))
        self.write_script(self.bin / "askpass", "#!/bin/sh\necho secret\n")
        self.write_record("0.1.0", self.head)

    @staticmethod
    def git(root, *args):
        return subprocess.check_output(["git", "-C", str(root), *args],
                                       text=True, stderr=subprocess.DEVNULL).strip()

    def configure(self, root):
        self.git(root, "config", "user.name", "VM Test")
        self.git(root, "config", "user.email", "vm@example.invalid")

    @staticmethod
    def write_script(path, text):
        path.write_text(text)
        path.chmod(0o755)

    def write_record(self, version, revision, source_root=None):
        self.record.write_text(json.dumps({
            "version": version,
            "revision": revision,
            "tag": "",
            "dirty": False,
            "sourceRoot": str(source_root or self.root),
        }))

    def advance(self, count=1):
        for index in range(1, count + 1):
            (self.remote / "VERSION").write_text(f"0.1.{index}\n")
            self.git(self.remote, "commit", "-am", f"commit {index}")
        return self.git(self.remote, "rev-parse", "HEAD")

    def env(self, **overrides):
        environment = {**os.environ}
        for name in ("KOS_SUDO_ASKPASS", "KOS_UPDATE_AGENT_STATE_DIR", "KOS_PREFIX"):
            environment.pop(name, None)
        environment.update({
            "PATH": f"{self.bin}:{os.environ.get('PATH', '/usr/bin:/bin')}",
            "HOME": str(self.home),
            "XDG_STATE_HOME": str(self.state_home),
            "KOS_RELEASE_RECORD": str(self.record),
            "KOS_UPDATE_AGENT_KOSCTL": str(self.fake_kosctl),
            "SUDO_ASKPASS": str(self.bin / "askpass"),
            "FAKE_CALLS": str(self.calls),
        })
        environment.update({name: str(value) for name, value in overrides.items()})
        return environment

    def agent(self, *args, **overrides):
        return subprocess.run([sys.executable, str(AGENT), *args],
                              env=self.env(**overrides), text=True,
                              capture_output=True, timeout=120)

    def status_path(self):
        return self.state_home / "kos/update/status.json"

    def logs_dir(self):
        return self.state_home / "kos/logs/update"

    def read_status(self):
        status = json.loads(self.status_path().read_text())
        self.assertEqual(status["schemaVersion"], 1)
        self.assertEqual(set(status), STATUS_KEYS)
        return status

    def assert_utc(self, value):
        parsed = datetime.fromisoformat(value)
        self.assertIsNotNone(parsed.tzinfo, value)
        self.assertEqual(parsed.utcoffset(), timedelta(0), value)

    def kosctl_calls(self):
        return dict(line.split("=", 1) for line in self.calls.read_text().splitlines())

    def run_in_terminal(self, *args, **overrides):
        env = self.env(**overrides)
        pid, master = pty.fork()
        if pid == 0:
            os.execve(sys.executable, [sys.executable, str(AGENT), *args], env)
        self.addCleanup(os.close, master)
        os.set_blocking(master, False)
        output = bytearray()
        status = None
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            try:
                chunk = os.read(master, 65536)
            except BlockingIOError:
                chunk = None
            except OSError:
                chunk = b""
            if chunk:
                output.extend(chunk)
                continue
            done, code = os.waitpid(pid, os.WNOHANG)
            if done:
                status = code
                break
            time.sleep(0.02)
        if status is None:
            os.kill(pid, 9)
            os.waitpid(pid, 0)
            self.fail("terminal agent did not finish")
        while True:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break
            if not chunk:
                break
            output.extend(chunk)
        return os.waitstatus_to_exitcode(status), output.decode(errors="replace")

    def test_check_reports_available(self):
        self.advance(2)
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "available")
        self.assertEqual(status["behind"], 2)
        self.assertEqual(status["ahead"], 0)
        self.assertTrue(status["canFastForward"])
        self.assertEqual(status["channel"], "main")
        self.assertEqual(status["branch"], "main")
        self.assertEqual(status["upstream"], "origin/main")
        self.assertFalse(status["dirty"])
        self.assertEqual(status["sourceRevision"], self.head)
        self.assertEqual(status["installedVersion"], "0.1.0")
        self.assertEqual(status["sourceVersion"], "0.1.0")
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.head)
        for name in ("startedAt", "checkedAt", "finishedAt"):
            self.assert_utc(status[name])
        directory = self.state_home / "kos/update"
        logs = self.logs_dir()
        self.assertEqual(stat.S_IMODE(directory.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(logs.stat().st_mode), 0o700)
        self.assertTrue(Path(status["logPath"]).is_relative_to(logs))
        for path in (directory / "status.json", directory / "agent.lock",
                     Path(status["logPath"])):
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600, path.name)

    def test_check_reports_up_to_date(self):
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "up-to-date")
        self.assertEqual(status["behind"], 0)
        self.assertEqual(status["stage"], "done")

    def test_each_operation_gets_its_own_log(self):
        self.advance(1)
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        check_log = Path(self.read_status()["logPath"])
        log_text = check_log.read_text()
        self.assertIn("--- check channel=main ---", log_text)
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root)
        self.assertEqual(result.returncode, 0, result.stderr)
        run_log = Path(self.read_status()["logPath"])
        self.assertNotEqual(run_log, check_log)
        self.assertIn("--- run channel=main ---", run_log.read_text())
        self.assertIn("kosctl-output-marker", run_log.read_text())
        self.assertNotIn("kosctl-output-marker", check_log.read_text())

    def test_old_operation_logs_are_pruned(self):
        logs = self.logs_dir()
        logs.mkdir(parents=True)
        oldest = logs / "check-old.log"
        oldest.write_bytes(b"x" * (4 * 1024 * 1024))
        os.utime(oldest, (0, 0))
        previous = logs / "run-previous.log"
        previous.write_text("previous\n")
        os.utime(previous, (1, 1))
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        current = Path(self.read_status()["logPath"])
        self.assertTrue(current.exists(), "the current log should exist")
        self.assertFalse(oldest.exists(), "older logs beyond the size cap should be dropped")
        self.assertTrue(previous.exists(), "the previous operation log should be kept")
        self.assertLess(current.stat().st_size, 64 * 1024)
        self.assertIn("--- check channel=main ---", current.read_text())

    def test_large_install_output_is_trimmed_within_budget(self):
        self.advance(1)
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root, FAKE_OUTPUT_BYTES=5 * 1024 * 1024)
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        logs = list(self.logs_dir().glob("*.log"))
        self.assertLessEqual(
            sum(path.stat().st_size for path in logs), agent_logs.LOG_LIMIT_BYTES
        )
        run_log = Path(status["logPath"])
        self.assertLessEqual(run_log.stat().st_size, agent_logs.LOG_LIMIT_BYTES)
        self.assertIn("kosctl-output-marker", run_log.read_text())
        self.assertIn("state=updated", run_log.read_text())

    def test_unreachable_remote_blocks_before_the_long_timeout(self):
        self.git(self.root, "remote", "set-url", "origin", "http://127.0.0.1:1/NextKde.git")
        started = time.monotonic()
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertLess(time.monotonic() - started, 60, "the probe should fail fast")
        status = self.read_status()
        self.assertEqual(status["state"], "blocked")
        self.assertIn("No network access", status["error"])

    def test_local_changes_block_update(self):
        self.advance(1)
        (self.root / "VERSION").write_text("0.1.0\n# personal note\n")
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "blocked")
        self.assertTrue(status["dirty"])
        self.assertIn("local changes", status["error"])
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.head)

    def test_untracked_file_blocks_update(self):
        self.advance(1)
        (self.root / "personal.qml").write_text("keep this\n")
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read_status()["state"], "blocked")
        self.assertEqual((self.root / "personal.qml").read_text(), "keep this\n")

    def test_local_commits_do_not_block_a_channel_update(self):
        target = self.advance(1)
        (self.root / "VERSION").write_text("0.1.9\n")
        self.git(self.root, "commit", "-am", "local work")
        mine = self.git(self.root, "rev-parse", "HEAD")
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "available")
        self.assertEqual(status["behind"], 1)
        self.assertEqual(status["ahead"], 1)
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root)
        self.assertEqual(result.returncode, 0, result.stderr)
        # The channel is checked out; the old commit stays reachable on its branch.
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), target)
        self.assertEqual(self.git(self.root, "rev-parse", "main"), mine)

    def test_detached_head_checks_and_updates(self):
        self.git(self.root, "checkout", "--detach")
        target = self.advance(1)
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "available")
        self.assertEqual(status["branch"], "detached")
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), target)

    def test_missing_branch_upstream_uses_origin_main(self):
        self.git(self.root, "branch", "--unset-upstream")
        self.advance(1)
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "available")
        self.assertEqual(status["upstream"], "origin/main")

    def test_channel_defaults_from_record_tag(self):
        self.record.write_text(json.dumps({
            "version": "0.1.0", "revision": self.head, "tag": "v0.1.0",
            "dirty": False, "sourceRoot": str(self.root),
        }))
        # A tag install follows stable; a local path origin cannot resolve one.
        result = self.agent("--check")
        self.assertEqual(result.returncode, 1)
        status = self.read_status()
        self.assertEqual(status["channel"], "stable")
        self.assertEqual(status["state"], "failed")
        # An explicit channel overrides the record.
        result = self.agent("--check", "--channel", "main")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read_status()["channel"], "main")

    def test_run_selects_channel_and_installs(self):
        target = self.advance(1)
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root, FAKE_STATUS=self.status_path())
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "updated")
        self.assertTrue(status["needsRestart"])
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), target)
        self.assertEqual(status["sourceVersion"], "0.1.1")
        self.assertEqual(status["installedVersion"], "0.1.1")
        self.assertEqual(status["installedRevision"], "installed-after-update")
        calls = self.kosctl_calls()
        self.assertEqual(calls["args"], "install")
        self.assertEqual(calls["askpass"], "1")
        self.assertEqual(calls["sudoaskpass"], str(self.bin / "askpass"))
        self.assertEqual(Path(calls["cwd"]).resolve(), self.root.resolve())
        # The install phase is never observed as terminal.
        self.assertEqual(calls["status"], "updating/install")

    def test_run_copies_checkout_askpass_before_switching_source(self):
        helper = self.root / "tools/update/kos-askpass.sh"
        helper.parent.mkdir(parents=True)
        self.write_script(helper, "#!/bin/sh\nexit 0\n")
        self.git(self.root, "add", "tools/update/kos-askpass.sh")
        self.git(self.root, "commit", "-m", "local askpass helper")
        self.advance(1)
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root, FAKE_STATUS=self.status_path(),
                            SUDO_ASKPASS=str(helper))
        self.assertEqual(result.returncode, 0, result.stderr)
        copied = Path(self.kosctl_calls()["sudoaskpass"])
        self.assertNotEqual(copied, helper)
        self.assertTrue(copied.is_relative_to(self.state_home))
        self.assertTrue(copied.is_file())
        self.assertFalse(helper.exists())
        self.assertEqual(copied.read_text(), "#!/bin/sh\nexit 0\n")

    def test_kdialog_helper_ignores_ksshaskpass(self):
        self.write_script(self.bin / "kdialog", "#!/bin/sh\nexit 0\n")
        ksshaskpass = self.bin / "ksshaskpass"
        self.write_script(ksshaskpass, "#!/bin/sh\nexit 0\n")
        helper = self.state_home / "kos/update/kos-askpass.sh"
        helper.parent.mkdir(parents=True)
        self.write_script(helper, "#!/bin/sh\necho stale\n")
        self.advance(1)
        result = self.agent("--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
                            FAKE_SOURCE_ROOT=self.root, SUDO_ASKPASS=str(ksshaskpass))
        self.assertEqual(result.returncode, 0, result.stderr)
        chosen = Path(self.kosctl_calls()["sudoaskpass"])
        self.assertEqual(chosen, helper)
        self.assertIn("kosctl install", chosen.read_text())

    def test_askpass_does_not_fall_back_to_ksshaskpass(self):
        module = load_agent()
        directory = self.state_home / "kos/update"
        directory.mkdir(parents=True)
        ksshaskpass = self.bin / "ksshaskpass"
        self.write_script(ksshaskpass, "#!/bin/sh\nexit 0\n")
        agent = object.__new__(module.Agent)
        agent.directory = directory
        agent.root = self.root
        with mock.patch.object(
            module.shutil,
            "which",
            side_effect=lambda name: str(ksshaskpass) if name == "ksshaskpass" else None,
        ):
            for candidate in ("", str(ksshaskpass)):
                with mock.patch.dict(os.environ, {"SUDO_ASKPASS": candidate}):
                    self.assertEqual(agent.askpass(), "")
                    self.assertNotEqual(
                        os.environ.get("SUDO_ASKPASS"), str(ksshaskpass)
                    )
        self.assertFalse((directory / "kos-askpass.sh").exists())

    def test_terminal_run_prints_progress(self):
        self.advance(1)
        code, text = self.run_in_terminal(
            "--run", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
            FAKE_SOURCE_ROOT=self.root, FAKE_STATUS=self.status_path())
        self.assertEqual(code, 0)
        self.assertIn("kosctl-output-marker", text)
        self.assertIn("state=updated", text)
        self.assertEqual(self.kosctl_calls()["askpass"], "")

    def test_askpass_flag_uses_graphical_helper_inside_terminal(self):
        self.advance(1)
        code, text = self.run_in_terminal(
            "--run", "--askpass", FAKE_RECORD=self.record, FAKE_VERSION="0.1.1",
            FAKE_SOURCE_ROOT=self.root, FAKE_STATUS=self.status_path())
        self.assertEqual(code, 0)
        self.assertIn("kosctl-output-marker", text)
        calls = self.kosctl_calls()
        self.assertEqual(calls["askpass"], "1")
        self.assertEqual(calls["sudoaskpass"], str(self.bin / "askpass"))

    def test_source_ahead_offers_reinstall(self):
        # A select that never got installed: the channel has nothing new, HEAD is
        # already the channel commit, only the deployed revision is older.
        self.write_record("0.1.0", "stale-install")
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "available")
        self.assertEqual(status["behind"], 0)
        self.assertTrue(status["sourceAhead"])
        self.assertEqual(status["installedRevision"], "stale-install")
        self.assertEqual(status["sourceRevision"], self.head)

        result = self.agent("--run")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "updated")
        self.assertTrue(status["needsRestart"])
        self.assertEqual(self.git(self.root, "rev-parse", "HEAD"), self.head)
        self.assertEqual(self.kosctl_calls()["args"], "install")

    def test_missing_source_root_is_blocked_with_fresh_start(self):
        self.record.write_text(json.dumps({"version": "0.1.0", "revision": "abc"}))
        result = self.agent("--check")
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "blocked")
        self.assertEqual(status["sourceRoot"], "")
        self.assertIn("kosctl install", status["error"])
        self.assert_utc(status["startedAt"])
        self.assert_utc(status["finishedAt"])

    def test_install_failure_is_reported(self):
        self.advance(1)
        result = self.agent("--run", FAKE_EXIT=7)
        self.assertEqual(result.returncode, 2)
        status = self.read_status()
        self.assertEqual(status["state"], "failed")
        self.assertEqual(status["stage"], "install")
        self.assertIn("exit 7", status["error"])

    def test_install_log_error_terminates_child(self):
        module = load_agent()
        agent = object.__new__(module.Agent)
        agent.log_path = self.logs_dir() / "run.log"
        agent.log_path.parent.mkdir(parents=True)
        agent.log_path.write_text("marker\n")
        agent.kosctl = self.fake_kosctl
        agent.root = self.root
        agent.terminal = False
        agent.interactive = False
        errors = []
        agent.set_state = lambda state, stage=None, error=None, **fields: errors.append(
            (state, stage, error)
        )

        child_output = self.root / "child-output.txt"
        child_output.write_text("kosctl output\n")

        class FakeProcess:
            def __init__(self, stream):
                self.stdout = stream
                self.killed = False
                self.waited = False

            def poll(self):
                return -9 if self.waited else None

            def kill(self):
                self.killed = True

            def wait(self, timeout=None):
                self.waited = True
                return -9

        calls = 0
        real_append = module.append_log

        def fail_on_child_output(path, data):
            nonlocal calls
            calls += 1
            if calls == 1:
                return real_append(path, data)
            raise OSError("disk full")

        with child_output.open("rb") as stream:
            fake = FakeProcess(stream)
            with mock.patch.object(module, "append_log", side_effect=fail_on_child_output), \
                    mock.patch.object(module.subprocess, "Popen", return_value=fake):
                code = agent.install()
        self.assertEqual(code, 2)
        self.assertTrue(fake.killed)
        self.assertTrue(fake.waited)
        self.assertEqual(errors[0][0], "failed")
        self.assertEqual(errors[0][1], "install")
        self.assertIn("disk full", errors[0][2])

    def test_lock_conflict_exits_three_and_keeps_running_status(self):
        directory = self.state_home / "kos/update"
        directory.mkdir(parents=True)
        running = {
            "schemaVersion": 1, "state": "updating", "stage": "install",
            "startedAt": "2026-01-01T00:00:00+00:00",
        }
        self.status_path().write_text(json.dumps(running))
        before = self.status_path().read_bytes()
        lock = (directory / "agent.lock").open("a")
        self.addCleanup(lock.close)
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        result = self.agent("--check")
        self.assertEqual(result.returncode, 3)
        self.assertEqual(self.status_path().read_bytes(), before)
        lock_logs = sorted(self.logs_dir().glob("lock-*.log"))
        self.assertTrue(lock_logs)
        self.assertIn("already running", lock_logs[-1].read_text())

    def test_lock_conflict_does_not_prune_active_log(self):
        logs = self.logs_dir()
        logs.mkdir(parents=True)
        active = logs / "run-active.log"
        payload = b"x" * (5 * 1024 * 1024)
        active.write_bytes(payload)
        os.utime(active, (1, 1))
        directory = self.state_home / "kos/update"
        directory.mkdir(parents=True, exist_ok=True)
        lock = (directory / "agent.lock").open("a")
        self.addCleanup(lock.close)
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        for _ in range(2):
            result = self.agent("--check")
            self.assertEqual(result.returncode, 3)
        self.assertTrue(active.exists())
        self.assertEqual(active.read_bytes(), payload)

    def test_root_override_wins_over_release_record(self):
        self.write_record("9.9.9", self.head, source_root=self.home / "missing")
        result = self.agent("--check", "--root", self.root)
        self.assertEqual(result.returncode, 0, result.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "up-to-date")
        self.assertEqual(status["sourceRoot"], str(self.root.resolve()))


if __name__ == "__main__":
    unittest.main()
