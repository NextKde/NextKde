"""Tests for the shared bounded log storage used by the KOS agents."""
import os
from pathlib import Path
import stat
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/common"))
import agent_logs


class AgentLogsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.logs = Path(self.temp.name) / "logs"

    def test_logs_root_uses_xdg_state_home(self):
        state = Path(self.temp.name) / "state"
        with mock.patch.dict(os.environ, {"XDG_STATE_HOME": str(state)}):
            self.assertEqual(agent_logs.logs_root(), state / "kos/logs")

    def test_new_log_path_is_private_and_named_for_action(self):
        path = agent_logs.new_log_path(self.logs, "install service:spatial wallpaper")
        self.assertEqual(path.parent, self.logs)
        self.assertRegex(path.name, r"^install-service-spatial-wallpaper-.*\.log$")
        self.assertFalse(path.exists())
        self.assertEqual(stat.S_IMODE(self.logs.stat().st_mode), 0o700)

    def test_append_log_is_private_and_handles_text_and_bytes(self):
        self.logs.mkdir()
        path = self.logs / "run.log"
        agent_logs.append_log(path, "first\n")
        agent_logs.append_log(path, b"second\n")
        self.assertEqual(path.read_bytes(), b"first\nsecond\n")
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)

    def test_append_log_bounds_one_oversized_block(self):
        self.logs.mkdir()
        path = self.logs / "run.log"
        agent_logs.append_log(path, b"x" * (agent_logs.LOG_LIMIT_BYTES + 4096))
        body = path.read_bytes()
        self.assertLessEqual(len(body), agent_logs.LOG_LIMIT_BYTES)
        self.assertTrue(body.startswith(agent_logs.TRUNCATION_NOTICE))
        self.assertTrue(body.endswith(b"x" * 4096))

    def test_prune_keeps_newest_logs_within_count_and_byte_budget(self):
        self.logs.mkdir()
        keep = self.logs / "current.log"
        keep.write_bytes(b"current\n")
        os.utime(keep, (3000, 3000))
        for index in range(21):
            path = self.logs / f"old-{index:02d}.log"
            path.write_bytes(b"x" * 100)
            os.utime(path, (1000 + index, 1000 + index))
        huge = self.logs / "huge.log"
        huge.write_bytes(b"x" * (agent_logs.LOG_LIMIT_BYTES + 1))
        os.utime(huge, (2000, 2000))

        agent_logs.prune_logs(self.logs, keep)

        retained = list(self.logs.glob("*.log"))
        self.assertLessEqual(len(retained), agent_logs.LOG_KEEP_FILES)
        self.assertLessEqual(
            sum(path.stat().st_size for path in retained),
            agent_logs.LOG_LIMIT_BYTES,
        )
        self.assertTrue(keep.exists())
        self.assertFalse(huge.exists())
        self.assertFalse((self.logs / "old-00.log").exists())
        self.assertTrue((self.logs / "old-20.log").exists())

    def test_prune_trims_oversized_keep_to_its_tail(self):
        self.logs.mkdir()
        keep = self.logs / "current.log"
        keep.write_bytes(b"a" * (agent_logs.LOG_LIMIT_BYTES + 2048))
        old = self.logs / "old.log"
        old.write_bytes(b"old")

        agent_logs.prune_logs(self.logs, keep)

        self.assertLessEqual(keep.stat().st_size, agent_logs.LOG_LIMIT_BYTES)
        body = keep.read_bytes()
        self.assertTrue(body.startswith(agent_logs.TRUNCATION_NOTICE))
        self.assertTrue(body.endswith(b"a" * 2048))
        self.assertFalse(old.exists())


if __name__ == "__main__":
    unittest.main()
