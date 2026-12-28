#!/usr/bin/env python3
"""A pinned clipboard entry is told apart from others with the same preview.

cliphist describes every picture by size and dimensions only, so two
screenshots can look the same in the list. clipboard.pinned.id names the pin an
entry's content belongs to.
"""
import json
import os
import pathlib
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

# `cliphist decode` gets the record on stdin; the content is that of its id.
FAKE_CLIPHIST = """#!/bin/sh
[ "$1" = decode ] || exit 0
read -r id rest
cat "$(dirname "$0")/content-$id"
"""


def main(binary):
    # A long TMPDIR would exceed the limit for socket paths.
    with tempfile.TemporaryDirectory(prefix="kos-pins-", dir="/tmp") as directory:
        root = pathlib.Path(directory)
        (root / "cliphist").write_text(FAKE_CLIPHIST, encoding="utf-8")
        (root / "cliphist").chmod(0o755)
        for number, content in ((9, "one"), (8, "two"), (7, "two")):
            (root / f"content-{number}").write_text(content)
        runtime = root / "runtime"
        runtime.mkdir(mode=0o700)
        env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", HOME=str(root),
                   XDG_RUNTIME_DIR=str(runtime), XDG_STATE_HOME=str(root / "state"),
                   QT_QPA_PLATFORM="offscreen")
        env.pop("KOS_PLATFORM_SOCKET", None)
        with open(root / "daemon.log", "w+", encoding="utf-8") as log:
            daemon = subprocess.Popen(
                [shutil.which("dbus-run-session"), "--", binary, "daemon"],
                env=env, stdout=log, stderr=log, start_new_session=True)
            try:
                path = runtime / "kos-platform.sock"
                deadline = time.monotonic() + 15
                while not path.exists():
                    if daemon.poll() is not None or time.monotonic() > deadline:
                        log.seek(0)
                        raise AssertionError("the daemon did not start\n" + log.read())
                    time.sleep(0.05)
                with socket.socket(socket.AF_UNIX) as client:
                    client.settimeout(10)
                    client.connect(str(path))
                    stream = client.makefile(encoding="utf-8")

                    def ask(operation, **payload):
                        ask.count += 1
                        client.sendall(json.dumps({
                            "version": 1, "requestId": str(ask.count),
                            "operation": operation, "payload": payload}).encode() + b"\n")
                        while (reply := json.loads(stream.readline())).get(
                                "requestId") != str(ask.count):
                            pass
                        return reply
                    ask.count = 0

                    pin = ask("clipboard.pinned.add", record="8\tsame", preview="same")
                    assert pin["ok"], pin
                    pin = pin["result"]["pinId"]
                    # The same content under another id is the pinned one, other
                    # content with the same preview is not.
                    for number, expected in ((8, True), (7, True), (9, False)):
                        reply = ask("clipboard.pinned.id", record=f"{number}\tsame")
                        assert reply["ok"], reply
                        assert (reply["result"]["pinId"] == pin) == expected, (number, reply)
                    # Asking pins nothing.
                    items = ask("clipboard.pinned.list")["result"]["items"]
                    assert [item["pinId"] for item in items] == [pin], items
                    for record, code in (("", "invalid-clipboard-entry"),
                                         ("5\tgone", "clipboard-decode-failed")):
                        reply = ask("clipboard.pinned.id", record=record)
                        assert reply.get("error", {}).get("code") == code, reply
            finally:
                os.killpg(daemon.pid, signal.SIGTERM)
                daemon.wait(timeout=10)
    print("clipboard pins: entries are matched by content")


if __name__ == "__main__":
    main(str(pathlib.Path(sys.argv[1]).resolve()))
