#!/usr/bin/env python3
"""file.open-with lists the same applications in every session language.

The daemon reads the text that `gio mime` prints, and gio translates it. The
Chinese text has no spaces, so its first line used to be taken for a desktop id.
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

# Prints what the real gio prints for each language.
FAKE_GIO = """#!/bin/sh
if [ "$1" = info ]; then
    echo '  standard::content-type: text/plain'
    exit
fi
if [ "$LC_ALL" = C.UTF-8 ] && [ -z "$LANGUAGE" ]; then
    echo 'Default application for “text/plain”: 编辑器.desktop'
    echo 'Registered applications:'
else
    echo '用于“text/plain”的默认应用程序：编辑器.desktop'
    echo '已注册的应用程序：'
fi
printf '\\torg.kos.Viewer.desktop\\n\\t编辑器.desktop\\n'
"""


def main(binary):
    # A long TMPDIR would exceed the limit for socket paths.
    with tempfile.TemporaryDirectory(prefix="kos-open-", dir="/tmp") as directory:
        root = pathlib.Path(directory)
        (root / "gio").write_text(FAKE_GIO, encoding="utf-8")
        (root / "gio").chmod(0o755)
        document = root / "note.txt"
        document.write_text("text")
        runtime = root / "runtime"
        runtime.mkdir(mode=0o700)
        env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", HOME=str(root),
                   XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM="offscreen",
                   LANG="zh_CN.UTF-8", LANGUAGE="zh_CN")
        env.pop("LC_ALL", None)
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
                    client.sendall(json.dumps({
                        "version": 1, "requestId": "1", "operation": "file.open-with",
                        "payload": {"path": str(document)}}).encode() + b"\n")
                    for line in client.makefile(encoding="utf-8"):
                        reply = json.loads(line)
                        if reply.get("requestId") == "1":
                            break
            finally:
                os.killpg(daemon.pid, signal.SIGTERM)
                daemon.wait(timeout=10)
    assert reply["ok"], reply
    assert reply["result"]["defaultId"] == "编辑器.desktop", reply
    assert reply["result"]["handlers"] == ["org.kos.Viewer.desktop", "编辑器.desktop"], reply
    print("open-with: the application list does not depend on the language")


if __name__ == "__main__":
    main(str(pathlib.Path(sys.argv[1]).resolve()))
