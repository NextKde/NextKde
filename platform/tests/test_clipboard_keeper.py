#!/usr/bin/env python3
"""A copy must stay pasteable after the application that made it closes.

Runs the real daemon and real clipboard clients on a private virtual KWin, so
nothing here reads or changes the clipboard of the user's session.
"""
from contextlib import ExitStack, contextmanager
import json
import os
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

SECRET_HINT = "x-kde-passwordManagerHint"


def png(width, height):
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data)))
    rows = b"".join(b"\0" + os.urandom(width * 3) for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Session:
    def __init__(self, root, platform, source):
        self.root = root
        self.source = source
        self.children = []
        for name in ("runtime", "bin"):
            (root / name).mkdir(mode=0o700)
        # The history is not under test: a stand-in keeps cliphist optional.
        cliphist = root / "bin/cliphist"
        cliphist.write_text("#!/bin/sh\n[ \"$1\" != store ] || exec cat >/dev/null\n")
        cliphist.chmod(0o755)
        self.env = dict(os.environ, HOME=str(root), DISPLAY="",
                        PATH=f"{root / 'bin'}:{os.environ['PATH']}",
                        XDG_RUNTIME_DIR=str(root / "runtime"),
                        XDG_CONFIG_HOME=str(root / "config"),
                        XDG_DATA_HOME=str(root / "data"),
                        XDG_STATE_HOME=str(root / "state"),
                        XDG_CACHE_HOME=str(root / "cache"),
                        WAYLAND_DISPLAY="clipboard-test",
                        QT_QPA_PLATFORM="wayland")
        self.env.pop("KOS_PLATFORM_SOCKET", None)
        self.log = (root / "log").open("w+")
        self.start(["kwin_wayland", "--virtual", "--width", "800", "--height", "600",
                    "--no-lockscreen", "--no-global-shortcuts", "--no-kactivities",
                    "--socket", "clipboard-test"],
                   dict(self.env, QT_QPA_PLATFORM="offscreen", KWIN_COMPOSE="O2"))
        self.wait_for(lambda: (root / "runtime/clipboard-test").exists(), "KWin socket")
        self.start([platform, "daemon"], self.env)
        self.socket_path = root / "runtime/kos-platform.sock"
        self.wait_for(self.socket_path.exists, "daemon socket")

    def start(self, command, env, **options):
        child = subprocess.Popen(command, env=env, stdout=self.log, stderr=self.log, **options)
        self.children.append(child)
        return child

    def wait_for(self, condition, what, timeout=10):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if condition():
                return
            time.sleep(0.02)
        raise AssertionError(f"timed out: {what}")

    def types(self):
        result = subprocess.run(["wl-paste", "--list-types"], env=self.env,
                                capture_output=True, text=True, timeout=10)
        return result.stdout.split("\n")[:-1] if result.returncode == 0 else []

    def paste(self, kind):
        result = subprocess.run(["wl-paste", "--no-newline", "--type", kind], env=self.env,
                                capture_output=True, timeout=10)
        return result.stdout if result.returncode == 0 else None

    @contextmanager
    def streams(self, count=1):
        with ExitStack() as stack:
            parent, child = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
            stack.enter_context(parent)
            parent.settimeout(10)
            with child:
                app = self.start([self.source, "--stream" if count == 1 else "--two-streams"],
                                 self.env, stdin=child)
            writers = {}
            for _ in range(count):
                kind, fds, _, _ = socket.recv_fds(parent, 1, 1)
                assert len(fds) == 1, "daemon did not request the offered data"
                writers[kind] = stack.enter_context(os.fdopen(fds[0], "wb", buffering=0))
            assert app.wait(timeout=10) == 0
            yield writers

    def copy(self, *, settle=0.5, **contents):
        """Starts an application that offers the given types."""
        arguments = []
        for index, (kind, content) in enumerate(contents.items()):
            path = self.root / f"content-{index}"
            path.write_bytes(content)
            arguments.append(f"{kind}={path}")
        application = self.start([self.source, *arguments], self.env, stdin=subprocess.PIPE)
        kind, content = next(iter(contents.items()))
        self.wait_for(lambda: self.paste(kind) == content, f"copy of {kind}")
        # Leave time to read it, as between a copy and closing the window.
        time.sleep(settle)
        return application

    def close(self, application):
        application.stdin.close()
        application.wait(timeout=10)
        time.sleep(1)

    def request(self, operation, payload=None):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(10)
            client.connect(str(self.socket_path))
            client.sendall((json.dumps({"version": 1, "requestId": "1",
                "operation": operation, "payload": payload or {}}) + "\n").encode())
            reply = json.loads(client.makefile().readline())
        assert reply["ok"], reply
        return reply["result"]

    def stop(self):
        for child in reversed(self.children):
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()


def copy_after_a_desktop_file_copy_is_kept(session):
    session.request("clipboard.set", {"mode": "copy", "paths": [str(session.root / "log")]})
    session.close(session.copy(**{"text/plain": b"after a file"}))
    assert session.paste("text/plain") == b"after a file", session.types()


def immediate_exit(session):
    # No read-back or sleep before the owner disconnects.
    with session.streams() as writers:
        writers[b"G"].write(b"copy\nfile:///tmp/quick")
    session.wait_for(lambda: session.paste("x-special/gnome-copied-files") == b"copy\nfile:///tmp/quick", "quick exit")


def late_transfer(session):
    with session.streams(2) as writers:
        writers[b"G"].write(b"cut\nfile:///tmp/first")
        writers[b"G"].close()
        session.wait_for(lambda: not session.types(), "source disconnect")
        time.sleep(0.4)  # Deliberately beyond the 200 ms restoration grace period.
        assert not session.types(), "restored a partial offer"
        writers[b"K"].write(b"1")
    session.wait_for(lambda: session.paste("application/x-kde-cutselection") == b"1", "last pipe")
    assert session.paste("x-special/gnome-copied-files") == b"cut\nfile:///tmp/first"


def aggregate_limit(session):
    # Both representations fit individually, their sum exceeds 64 MiB.
    with session.streams(2) as writers:
        block = b"x" * (1024 * 1024)
        for writer in writers.values():
            try:
                for _ in range(33):
                    pending = memoryview(block)
                    while pending:
                        pending = pending[writer.write(pending):]
            except BrokenPipeError:
                break
            writer.close()
    time.sleep(0.5)
    assert session.types() == [], "retained a partial oversized copy"


def clear_during_transfer(session):
    with session.streams() as writers:
        writers[b"G"].write(b"old")
        session.request("clipboard.history.clear")
    time.sleep(0.5)
    assert session.types() == [], "cleared data returned after EOF"


def replace_during_transfer(session):
    with session.streams() as writers:
        writers[b"G"].write(b"stale")
        app = session.copy(settle=0, **{"text/plain": b"latest"})
    session.close(app)
    assert session.paste("text/plain") == b"latest"
    assert "x-special/gnome-copied-files" not in session.types()


def text_keeps_every_type(session):
    contents = {"text/html": b"<b>bold</b> \xc3\xa9\n", "text/plain": b"bold \xc3\xa9\n",
                "text/plain;charset=utf-8": b"bold \xc3\xa9\n"}
    session.close(session.copy(**contents))
    for kind, content in contents.items():
        assert session.paste(kind) == content, (kind, session.types())


def picture_keeps_its_bytes(session):
    picture = png(3840, 2160)
    # An independent byte source also works with KF 6.26, where a QMimeData
    # containing encoded bytes alone cannot serve an image through KGuiAddons.
    path = session.root / "screenshot.png"
    path.write_bytes(picture)
    with path.open("rb") as image:
        app = session.start(["wl-copy", "--foreground", "--type", "image/png"],
                            session.env, stdin=image)
    session.wait_for(lambda: session.paste("image/png") == picture, "original 4K screenshot")
    app.terminate()
    app.wait(timeout=10)
    session.wait_for(lambda: "application/x-kde-onlyReplaceEmpty" in session.types(), "restored PNG")
    assert session.paste("image/png") == picture, session.types()
    # A cancelled paste must not terminate the daemon or discard the offer.
    reader = subprocess.Popen(["wl-paste", "--type", "image/png"], env=session.env,
                              stdout=subprocess.PIPE, stderr=session.log)
    assert reader.stdout.read(1) == picture[:1]
    reader.stdout.close()
    reader.wait(timeout=10)
    assert session.paste("image/png") == picture, session.types()


def a_link_is_pasted_as_a_link(session):
    """Not as the file or folder behind it, which a move would take away."""
    folder = session.root / "folder"
    folder.mkdir()
    for name, target in (("link", folder), ("dangling", session.root / "gone")):
        link = session.root / name
        link.symlink_to(target)
        application = session.copy(**{"text/uri-list": link.as_uri().encode() + b"\r\n",
                                      "application/x-kde-cutselection": b"1"})
        assert session.request("clipboard.read")["paths"] == [str(link)], ("open", name)
        session.close(application)
        assert session.request("clipboard.read")["paths"] == [str(link)], ("closed", name)


def file_list_stays_and_private_types_go(session):
    files = b"file:///tmp/a%20b.txt\r\nfile:///tmp/c.txt\r\n"
    session.close(session.copy(**{"text/uri-list": files,
                                  "application/vnd.portal.filetransfer": b"key"}))
    assert session.paste("text/uri-list") == files, session.types()
    assert "application/vnd.portal.filetransfer" not in session.types()


def file_operations(session):
    path = session.root / "log"
    uri = path.as_uri().encode()
    for mode in ("cut", "copy"):
        for kind, value in (("application/x-kde-cutselection", b"1" if mode == "cut" else b"0"),
                            ("x-special/gnome-copied-files", mode.encode() + b"\n" + uri)):
            session.close(session.copy(**{"text/uri-list": uri + b"\r\n", kind: value}))
            assert session.paste(kind) == value, (kind, session.types())
            result = session.request("clipboard.read")
            assert result["mode"] == mode and result["paths"] == [str(path)], result


def clear_restored_copy(session):
    session.close(session.copy(**{"text/plain": b"clear me"}))
    assert session.paste("text/plain") == b"clear me"
    subprocess.run(["wl-copy", "--clear"], env=session.env, check=True, timeout=10)
    time.sleep(0.5)
    assert session.types() == [], "user cleared the restored clipboard"


def secret_goes_with_its_application(session):
    session.close(session.copy(**{"text/plain": b"before the secret"}))
    session.close(session.copy(**{"text/plain": b"hunter2", SECRET_HINT: b"secret"}))
    assert session.types() == [], session.paste("text/plain")


def old_copy_never_replaces_a_new_one(session):
    application = session.copy(**{"text/plain": b"old"})
    for number in range(20):
        text = f"new {number}"
        application.stdin.write(f"{text}\n".encode())
        application.stdin.flush()
        time.sleep(0.15)
        assert session.paste("text/plain") == text.encode(), (text, session.paste("text/plain"))
    # Another application copies while the first one closes.
    for number in range(10):
        text = f"other {number}"
        application.stdin.close()
        subprocess.run(["wl-copy", text], env=session.env, check=True, timeout=10,
                       stdout=session.log, stderr=session.log)
        application.wait(timeout=10)
        time.sleep(0.5)
        assert session.paste("text/plain") == text.encode(), (text, session.paste("text/plain"))
        application = session.copy(**{"text/plain": b"old"})
    session.close(application)
    assert session.paste("text/plain") == b"old", session.types()


def clearing_the_history_forgets_the_copy(session):
    session.close(session.copy(**{"text/plain": b"to be cleared"}))
    assert session.paste("text/plain") == b"to be cleared", session.types()
    session.request("clipboard.history.clear")
    time.sleep(0.5)
    assert session.types() == [], session.paste("text/plain")
    application = session.copy(**{"text/plain": b"cleared while open"})
    session.request("clipboard.history.clear")
    session.close(application)
    assert session.types() == [], session.paste("text/plain")


def main():
    if not all(shutil.which(tool) for tool in ("kwin_wayland", "wl-paste", "wl-copy")):
        print("SKIP: needs kwin_wayland and wl-clipboard")
        return 77
    failed = 0
    with tempfile.TemporaryDirectory(prefix="kc-") as directory:
        session = Session(Path(directory), *map(os.path.abspath, sys.argv[1:3]))
        try:
            for test in (copy_after_a_desktop_file_copy_is_kept, immediate_exit, late_transfer,
                         aggregate_limit, clear_during_transfer, replace_during_transfer,
                         text_keeps_every_type, picture_keeps_its_bytes, file_operations, clear_restored_copy,
                         a_link_is_pasted_as_a_link, file_list_stays_and_private_types_go,
                         secret_goes_with_its_application,
                         old_copy_never_replaces_a_new_one,
                         clearing_the_history_forgets_the_copy):
                try:
                    test(session)
                    print(f"PASS: {test.__name__}")
                except (AssertionError, OSError, subprocess.SubprocessError) as error:
                    failed += 1
                    print(f"FAIL: {test.__name__}: {error}")
        finally:
            session.stop()
            if failed:
                session.log.seek(0)
                print(session.log.read()[-4000:])
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
