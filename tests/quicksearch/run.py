#!/usr/bin/env python3
"""Drive the real QuickSearch window without opening files or using the user's clipboard."""
import importlib.util
import json
from pathlib import Path
import re
import shutil
import socketserver
import sys
import tempfile
import threading

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "tests/support"))
from fake_input import allow_fake_input, drive

# Share the same private KWin, D-Bus and XDG lifecycle as desktop-overview.
spec = importlib.util.spec_from_file_location("widget_fixture", REPO / "tests/widget-experience/run.py")
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)

QUERY = "青岚数据01"
PATH = "/fixture/工作 #1/" + QUERY + ".pdf"


class Platform(socketserver.StreamRequestHandler):
    def reply(self, request, result):
        data = dict(version=1, requestId=request["requestId"], ok=True, result=result)
        self.wfile.write((json.dumps(data) + "\n").encode())

    def handle(self):
        delayed = None
        try:
            for line in self.rfile:
                request = json.loads(line)
                op = request["operation"]
                payload = request.get("payload", {})
                result = {}
                if op == "platform.ping":
                    result = {"capabilities": [] if getattr(self.server, "legacy", False)
                              else ["file.search", "file.reveal", "file.properties"]}
                elif op == "state.read":
                    result = {"exists": False}
                elif op == "clipboard.history.list":
                    result = {"stdout": "1\tprivate-clip-fixture\n"}
                elif op == "inputmethod.select-candidate":
                    self.server.selections.append(payload["index"])
                    event = dict(version=1, event="inputmethod.state", payload={"visible": False})
                    self.wfile.write((json.dumps(event) + "\n").encode())
                elif op == "file.search":
                    query = payload["query"]
                    self.server.queries.append(query)
                    path = PATH if query == QUERY else "/fixture/old.txt"
                    result = {"items": [dict(path=path, name=Path(path).name, directory=False,
                                             size=4096, modified=1730000000, score=840,
                                             icon="text-x-generic")]}
                    if query == "scope-fixture":
                        result.update(incomplete=True, watching=False)
                    if query == "old-fixture":
                        delayed = (request, result)
                        continue
                elif op == "test.pending":
                    result = {"pending": delayed is not None}
                elif op == "test.release" and delayed:
                    # The new result has rendered. Send the old one first,
                    # then acknowledge the barrier over the same JSONL stream.
                    self.reply(*delayed)
                    delayed = None
                    result = {"released": True}
                elif op == "test.legacy":
                    self.server.legacy = True
                    self.server.queries_before_legacy = len(self.server.queries)
                elif op == "test.fail-action":
                    self.server.fail_action = True
                elif op in ("file.open", "file.reveal", "file.properties"):
                    if getattr(self.server, "fail_action", False):
                        self.server.fail_action = False
                        self.wfile.write((json.dumps(dict(version=1, requestId=request["requestId"],
                            ok=False, error={"code": "open-failed"})) + "\n").encode())
                        continue
                    self.server.actions.append((op, payload.get("paths", [payload.get("path")])))
                self.reply(request, result)
        except (ConnectionResetError, BrokenPipeError):
            pass


def run(base_env):
    with tempfile.TemporaryDirectory(prefix="kos-search-") as directory:
        root = Path(directory)
        for name in ("desktop", "Kos", "shared"):
            (root / name).symlink_to(REPO / "shell" / name, target_is_directory=True)
        shutil.copy(Path(__file__).with_name("shell.qml"), root / "shell.qml")
        with fixture.Server(str(root / "platform.sock"), Platform) as server:
            server.actions, server.queries, server.selections = [], [], []
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                env = dict(base_env, KOS_PLATFORM_SOCKET=server.server_address,
                           KOS_DATA_SOCKET=str(root / "absent-data.sock"), QT_QPA_PLATFORM="wayland",
                           QT_QUICK_BACKEND="software", SEARCH_TEST_PATH=PATH, SEARCH_TEST_QUERY=QUERY)
                status, output = drive(["quickshell", "--path", str(root), "--no-color"], env, timeout=45)
            finally:
                server.shutdown()
            assert status == 0 and "QUICKSEARCH_PASS" in output, (output, server.queries)
            assert not re.search(r"QUICKSEARCH_FAIL|ReferenceError|TypeError|Binding loop|Cannot assign|Unable to assign|is not a type", output), output
            assert "private-clip-fixture" not in server.queries, server.queries
            assert len(server.queries) == server.queries_before_legacy, server.queries
            expected = [(op, [PATH]) for op in ("file.open", "file.reveal", "file.properties")]
            assert server.actions == expected, server.actions
            assert server.selections == [0], server.selections
            print("PASS: file results, stale replies, mode switch, keyboard actions and clipboard isolation")
            print("PASS: fullscreen overlay, keyboard handoff, outside click and repeated shortcut")
            print("PASS: input method candidate receives the click above search without stealing focus")


if __name__ == "__main__":
    if "--private-compositor" not in sys.argv:
        raise SystemExit("Use --private-compositor to run on an isolated desktop")
    fixture.run = run
    fixture.__file__ = __file__
    allow_fake_input()
    fixture.main()
