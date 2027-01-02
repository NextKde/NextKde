#!/usr/bin/env python3
"""Check for and apply KOS source updates (Python 3 standard library only).

--check compares the checkout with a release channel and reports; --run selects
that channel, then runs tools/kosctl install. Channels: stable (latest official
GitHub release tag) and main (origin/main, development). Progress goes to
status.json, child output to a private log per operation.

Exit codes: 0 done (--run: updated), 1 failed or blocked, 2 install failed,
3 another agent already holds the lock.
"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import traceback
from datetime import datetime, timezone

SCHEMA_VERSION = 1
CHECK_TIMEOUT = 120
MERGE_TIMEOUT = 120
INSTALL_TIMEOUT = 3600
NETWORK_TIMEOUT = 20
LOG_LIMIT_BYTES = 4 * 1024 * 1024
LOG_KEEP_FILES = 20
RETRY_DELAY = 3
TERMINAL_STATES = ("up-to-date", "available", "blocked", "updated", "failed")
GIT_MARKERS = (
    "MERGE_HEAD",
    "CHERRY_PICK_HEAD",
    "REVERT_HEAD",
    "rebase-merge",
    "rebase-apply",
    "sequencer",
)
RECORD_HINT = "Run ./tools/kosctl install once from the checkout so it records the path."
RELEASE_TOOL = Path(__file__).resolve().parents[2] / "tools/release/source-release.py"


def now():
    # Milliseconds: coarse enough for Qt::ISODate, fine enough that a stamp
    # written after launch is never truncated below the controller's launch time.
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def state_dir():
    override = os.environ.get("KOS_UPDATE_AGENT_STATE_DIR")
    if override:
        return Path(override)
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(base) / "kos/update"


TRANSIENT_NETWORK = (
    "could not resolve host",
    "temporary failure in name resolution",
    "failed to connect",
    "connection timed out",
    "connection reset",
    "operation timed out",
    "network is unreachable",
    "no route to host",
    "ssl",
    "tls",
    "early eof",
    "unexpected eof",
)


def looks_like_network_error(message):
    text = str(message or "").lower()
    return any(marker in text for marker in TRANSIENT_NETWORK)


def remote_name(root):
    """The remote the release tool prefers: origin, then upstream, then any."""
    result = git(root, "remote")
    if result.returncode != 0:
        return ""
    names = [name.strip() for name in result.stdout.split() if name.strip()]
    for preferred in ("origin", "upstream"):
        if preferred in names:
            return preferred
    return names[0] if names else ""


def release_record():
    override = os.environ.get("KOS_RELEASE_RECORD")
    if override:
        return Path(override)
    prefix = os.environ.get("KOS_PREFIX") or str(Path.home() / ".local")
    return Path(prefix) / "share/kos/release.json"


def read_json(path):
    try:
        data = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def interactive_terminal():
    if not sys.stdout.isatty() or not sys.stdin.isatty():
        return False
    try:
        with open("/dev/tty", "rb", buffering=0) as tty:
            return os.tcgetpgrp(tty.fileno()) == os.tcgetpgrp(sys.stdin.fileno()) == os.getpgrp()
    except OSError:
        return False


def git(root, *args, timeout=CHECK_TIMEOUT):
    try:
        return subprocess.run(
            ["git", "-C", str(root), *args],
            text=True,
            capture_output=True,
            timeout=timeout,
            env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
        )
    except (OSError, subprocess.SubprocessError) as error:
        return subprocess.CompletedProcess(args, 1, "", str(error))


def tail(text, limit=400):
    return " ".join((text or "").split())[-limit:]


def read_version(root):
    try:
        return (Path(root) / "VERSION").read_text().strip()
    except OSError:
        return ""


def read_revision(root):
    result = git(root, "rev-parse", "HEAD")
    return result.stdout.strip() if result.returncode == 0 else ""


def current_branch(root):
    result = git(root, "symbolic-ref", "--short", "HEAD")
    return result.stdout.strip() if result.returncode == 0 else "detached"


def new_status():
    return {
        "schemaVersion": SCHEMA_VERSION,
        "state": "idle",
        "stage": "",
        "checkedAt": "",
        "startedAt": "",
        "finishedAt": "",
        "sourceRoot": "",
        "channel": "",
        "branch": "",
        "upstream": "",
        "dirty": False,
        "ahead": 0,
        "behind": 0,
        "canFastForward": False,
        "sourceAhead": False,
        "installedVersion": "",
        "installedRevision": "",
        "sourceVersion": "",
        "sourceRevision": "",
        "logPath": "",
        "needsRestart": False,
        "error": "",
    }


class Agent:
    def __init__(self, root=None, channel=None, interactive=False):
        self.interactive = interactive
        self.directory = state_dir()
        self.directory.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(self.directory, 0o700)
        self.status_path = self.directory / "status.json"
        self.log_path = None
        self.helper = None
        self.lock_path = self.directory / "agent.lock"
        self.record_path = release_record()
        record = read_json(self.record_path)
        # A tagged install came from an official release; anything else follows main.
        self.channel = channel or ("stable" if str(record.get("tag") or "").strip() else "main")
        self.status = new_status()
        self.status["channel"] = self.channel
        self.status["installedVersion"] = str(record.get("version") or "")
        self.status["installedRevision"] = str(record.get("revision") or "")
        source = root or record.get("sourceRoot") or ""
        self.root = Path(str(source)).expanduser().resolve() if source else None
        self.kosctl = None
        if self.root:
            self.status["sourceRoot"] = str(self.root)
            self.status["sourceVersion"] = read_version(self.root)
            self.status["sourceRevision"] = read_revision(self.root)
            self.kosctl = Path(
                os.environ.get("KOS_UPDATE_AGENT_KOSCTL") or self.root / "tools/kosctl"
            )

    def output(self, data):
        # Retain the end of long builds. Compact in batches to avoid copying a
        # multi-megabyte file for each line once the cap has been reached.
        with self.log_path.open("r+b") as stream:
            size = stream.seek(0, os.SEEK_END)
            if size + len(data) > LOG_LIMIT_BYTES:
                stream.seek(max(0, size - LOG_LIMIT_BYTES // 2))
                recent = (stream.read() + data)[-LOG_LIMIT_BYTES // 2:]
                stream.seek(0)
                stream.write(b"[earlier output omitted]\n" + recent)
                stream.truncate()
            else:
                stream.write(data)
        if self.interactive:
            try:
                sys.stdout.buffer.write(data)
                sys.stdout.buffer.flush()
            except OSError:
                pass

    def log(self, message):
        self.output(f"[{now()}] {message}\n".encode())

    def start_log(self, action):
        logs = self.directory.absolute() / "logs"
        logs.mkdir(exist_ok=True, mode=0o700)
        if logs.is_symlink() or not logs.is_dir():
            raise OSError(f"Invalid update log directory: {logs}")
        logs.chmod(0o700)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
        fd, name = tempfile.mkstemp(prefix=f"{action}-{stamp}-", suffix=".log", dir=logs)
        os.close(fd)
        self.log_path = Path(name)
        self.status["logPath"] = name
        self.log(f"--- {action} channel={self.channel} ---")
        # Older Settings versions open agent.log directly. Only the lock
        # owner may replace this link or prune completed runs.
        latest = self.directory / "agent.log"
        if not latest.is_symlink() and latest.is_file():
            latest.replace(self.directory / "agent.log.1")
        link = logs / (self.log_path.name + ".link")
        link.symlink_to(self.log_path)
        link.replace(latest)
        history = sorted((p for p in logs.glob("*.log") if p != self.log_path
                          and p.name.startswith(("check-", "run-"))),
                         key=lambda p: p.stat().st_mtime_ns, reverse=True)
        for old in history[LOG_KEEP_FILES - 1:]:
            old.unlink(missing_ok=True)

    def write(self):
        payload = json.dumps(self.status, indent=2) + "\n"
        fd, temporary = tempfile.mkstemp(prefix=".status-", dir=self.directory)
        try:
            with os.fdopen(fd, "w") as stream:
                os.fchmod(stream.fileno(), 0o600)
                stream.write(payload)
            os.replace(temporary, self.status_path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    def set_state(self, state, stage=None, error=None, **fields):
        if stage is not None:
            self.status["stage"] = stage
        elif state in TERMINAL_STATES:
            self.status["stage"] = "done"
        if error is not None:
            self.status["error"] = error
        self.status["state"] = state
        self.status.update(fields)
        if state in TERMINAL_STATES:
            self.status["finishedAt"] = now()
        self.write()
        line = f"state={state} stage={self.status['stage']}"
        if self.status["error"]:
            line += f" error={self.status['error']}"
        self.log(line)

    def finish(self, state, **fields):
        self.status["checkedAt"] = now()
        self.set_state(state, **fields)

    def block(self, message):
        self.finish("blocked", error=message)
        return "blocked"

    def check_release(self, root):
        """Run the release check, retrying once when the failure is transient."""
        attempts = 0
        while True:
            attempts += 1
            result = subprocess.run(
                [sys.executable, str(RELEASE_TOOL), "--root", str(root), "check", self.channel],
                text=True,
                capture_output=True,
                timeout=CHECK_TIMEOUT,
                env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
            )
            if result.returncode == 0 or attempts >= 2:
                return result
            detail = result.stderr or result.stdout
            if not looks_like_network_error(detail):
                return result
            self.log(f"transient check failure, retrying in {RETRY_DELAY}s: {tail(detail, 200)}")
            time.sleep(RETRY_DELAY)

    def check(self):
        self.status["startedAt"] = now()
        self.status["error"] = ""
        self.status["dirty"] = False
        self.status["upstream"] = ""
        self.status["channel"] = self.channel
        # The constructor snapshot goes stale when another agent installs.
        record = read_json(self.record_path)
        if record.get("version"):
            self.status["installedVersion"] = str(record["version"])
        if record.get("revision"):
            self.status["installedRevision"] = str(record["revision"])
        self.set_state("checking")
        if not record.get("version") or not record.get("revision"):
            return self.block(
                "The install record is missing or incomplete; run ./tools/kosctl install once."
            )
        root = self.root
        if root is None:
            return self.block(f"No source checkout is recorded. {RECORD_HINT}")
        if not root.is_dir():
            return self.block(f"Recorded source checkout does not exist: {root}. {RECORD_HINT}")
        top = git(root, "rev-parse", "--show-toplevel")
        if top.returncode != 0:
            return self.block(f"Not a Git checkout: {root}. {RECORD_HINT}")
        if Path(top.stdout.strip()).resolve() != root:
            return self.block(
                f"Source path is not the root of a Git checkout: {root}. {RECORD_HINT}"
            )
        if git(root, "status", "--porcelain", "--untracked-files=normal").stdout.strip():
            self.status["dirty"] = True
            return self.block(
                "Working tree has local changes or untracked files; save them first."
            )
        for marker in GIT_MARKERS:
            location = git(root, "rev-parse", "--git-path", marker)
            if location.returncode != 0:
                continue
            path = Path(location.stdout.strip())
            if not path.is_absolute():
                path = root / path
            if path.exists():
                return self.block("Finish the in-progress Git operation first.")
        self.status["branch"] = current_branch(root)
        self.set_state("checking", "fetch")
        # Reachability first: an offline machine should say so in seconds instead
        # of sitting in a git fetch until the full check timeout expires.
        remote = remote_name(root)
        if remote:
            probe = git(root, "ls-remote", "--exit-code", remote, "HEAD",
                        timeout=NETWORK_TIMEOUT)
            if probe.returncode != 0:
                detail = tail(probe.stderr or probe.stdout)
                if looks_like_network_error(detail):
                    self.log(f"network probe to {remote} failed: {detail}")
                    return self.block(
                        f"No network access to {remote}. Check the connection and try again."
                    )
        try:
            result = self.check_release(root)
        except (OSError, subprocess.SubprocessError) as error:
            self.finish("failed", stage="fetch", error=f"Cannot check for updates: {error}")
            return "failed"
        if result.returncode != 0:
            self.finish(
                "failed",
                stage="fetch",
                error="Update check failed: " + tail(result.stderr or result.stdout),
            )
            return "failed"
        try:
            info = json.loads(result.stdout)
            behind, ahead = int(info["behind"]), int(info["ahead"])
        except (KeyError, TypeError, ValueError):
            self.finish("failed", stage="fetch", error="Update check returned no revision.")
            return "failed"
        revision = read_revision(root)
        # The checkout can already match the channel while the deployed files are
        # older: an install did not finish. Offer the install again.
        source_ahead = bool(self.status["installedRevision"]) and (
            self.status["installedRevision"] != revision
        )
        self.status.update(
            channel=str(info.get("channel") or self.channel),
            upstream=str(info.get("target") or ""),
            behind=behind,
            ahead=ahead,
            canFastForward=ahead == 0,
            sourceAhead=source_ahead,
            sourceVersion=read_version(root),
            sourceRevision=revision,
        )
        if behind == 0 and not source_ahead:
            self.finish("up-to-date")
            return "up-to-date"
        self.finish("available")
        return "available"

    def stable_askpass(self, source, name):
        # The selected revision may replace the helper. Never write through
        # an existing symlink or reuse a custom helper as the KDialog script.
        destination = self.directory / name
        fd, temporary = tempfile.mkstemp(dir=self.directory)
        try:
            with os.fdopen(fd, "wb") as stream, open(source, "rb") as original:
                shutil.copyfileobj(original, stream)
                os.fchmod(stream.fileno(), 0o700)
            os.replace(temporary, destination)
        finally:
            Path(temporary).unlink(missing_ok=True)
        return str(destination)

    def askpass(self):
        candidate = os.environ.get("SUDO_ASKPASS", "")
        if candidate and Path(candidate).is_file() and os.access(candidate, os.X_OK):
            helper = Path(candidate).resolve()
            if self.root and helper.is_relative_to(self.root):
                return self.stable_askpass(helper, "custom-askpass")
            return str(helper)
        if shutil.which("kdialog"):
            source = Path(__file__).with_name("kos-askpass.sh")
            if source.is_file():
                return self.stable_askpass(source, "kdialog-askpass.sh")
            helper = self.directory / "kdialog-askpass.sh"
            if helper.is_file() and os.access(helper, os.X_OK):
                return str(helper)
        return shutil.which("ksshaskpass")

    def source_switched_hint(self):
        revision = read_revision(self.root)[:7]
        return (f"Source revision: {revision or 'unknown'}. Installation may be incomplete. "
                "Check the log and retry ./tools/kosctl install before logging out.")

    def collect_install(self, process):
        deadline = time.monotonic() + INSTALL_TIMEOUT
        timed_out = False
        fd = process.stdout.fileno()
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0 and not timed_out:
                # The publisher shields its critical section from TERM. Keep
                # draining and wait for it to finish before releasing the lock.
                self.stop_install(process)
                timed_out = True
            if not select.select([fd], [], [], 1 if timed_out else remaining)[0]:
                if timed_out and process.poll() is not None:
                    break  # an orphan may still hold a duplicate of the pipe
                continue
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            self.output(chunk)
        try:
            code = process.wait(timeout=None if timed_out else max(0, deadline - time.monotonic()))
        except subprocess.TimeoutExpired:
            self.stop_install(process)
            code = process.wait()
            timed_out = True
        return None if timed_out and code else code

    @staticmethod
    def stop_install(process):
        try:
            os.killpg(process.pid, signal.SIGTERM)
            os.killpg(process.pid, signal.SIGCONT)
        except ProcessLookupError:
            pass

    def install(self):
        self.log("--- kosctl install ---")
        env = os.environ.copy()
        env.pop("KOS_SUDO_ASKPASS", None)
        if not self.interactive:
            env["KOS_SUDO_ASKPASS"] = "1"
            env.pop("SUDO_ASKPASS", None)
            if self.helper:
                env["SUDO_ASKPASS"] = self.helper
        try:
            with subprocess.Popen(
                [str(self.kosctl), "install"], cwd=str(self.root), env=env,
                stdin=None if self.interactive else subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                start_new_session=not self.interactive,
                preexec_fn=os.setpgrp if self.interactive else None,
            ) as process:
                # sudo reads /dev/tty. Give only this install group the foreground
                # and take it back even if the installer exits on Ctrl-C.
                try:
                    if self.interactive:
                        os.tcsetpgrp(sys.stdin.fileno(), process.pid)
                        os.killpg(process.pid, signal.SIGCONT)
                    code = self.collect_install(process)
                except BaseException:
                    self.stop_install(process)
                    raise
                finally:
                    if self.interactive:
                        previous = signal.signal(signal.SIGTTOU, signal.SIG_IGN)
                        try:
                            os.tcsetpgrp(sys.stdin.fileno(), os.getpgrp())
                        finally:
                            signal.signal(signal.SIGTTOU, previous)
        except OSError as error:
            self.set_state("failed", "install", error=f"Installation error: {error}. {self.source_switched_hint()}")
            return 2
        if code is None:
            self.set_state(
                "failed", "install",
                error=(f"kosctl install timed out after {INSTALL_TIMEOUT}s. {self.source_switched_hint()}"),
            )
            return 2
        if code != 0:
            self.set_state(
                "failed", "install",
                error=f"kosctl install failed (exit {code}). {self.source_switched_hint()}",
            )
            return 2
        return 0

    def select(self):
        self.log(f"--- source-release.py select {self.channel} ---")
        try:
            result = subprocess.run(
                [sys.executable, str(RELEASE_TOOL), "--root", str(self.root), "select", self.channel],
                text=True,
                capture_output=True,
                timeout=MERGE_TIMEOUT,
                env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
            )
        except (OSError, subprocess.SubprocessError) as error:
            self.set_state("failed", "merge", error=f"Cannot select {self.channel}: {error}")
            return 1
        if result.returncode != 0:
            self.set_state(
                "failed",
                "merge",
                error=f"Selecting the {self.channel} channel failed: "
                + tail(result.stderr or result.stdout),
            )
            return 1
        return 0

    def run(self):
        state = self.check()
        if state != "available":
            self.log(f"not updating: {state}")
            return 1
        # kosctl authorizes only when the system plugin copy is actually needed;
        # exporting the helper here lets it prompt without a terminal.
        self.helper = None if self.interactive else self.askpass()
        self.set_state("updating", "merge")
        code = self.select()
        if code != 0:
            return code
        self.status["branch"] = current_branch(self.root)
        self.status["sourceVersion"] = read_version(self.root)
        self.status["sourceRevision"] = read_revision(self.root)
        self.status["sourceAhead"] = self.status["installedRevision"] != self.status["sourceRevision"]
        self.set_state("updating", "install")
        code = self.install()
        if code != 0:
            return code
        record = read_json(self.record_path)
        if record.get("version"):
            self.status["installedVersion"] = str(record["version"])
        if record.get("revision"):
            self.status["installedRevision"] = str(record["revision"])
        self.status["sourceVersion"] = read_version(self.root)
        self.status["sourceRevision"] = read_revision(self.root)
        self.status["sourceAhead"] = bool(self.status["installedRevision"]) and (
            self.status["installedRevision"] != self.status["sourceRevision"]
        )
        self.set_state("updated", needsRestart=True)
        return 0

    def crash(self):
        self.log(traceback.format_exc())
        try:
            self.set_state("failed", error="The update agent crashed; see the log.")
        except OSError:
            pass


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--check", action="store_true", help="fetch and report only")
    action.add_argument("--run", action="store_true", help="select the channel and install")
    parser.add_argument("--root", help="source checkout override")
    parser.add_argument("--channel", choices=("stable", "main"), help="release channel to follow")
    parser.add_argument("--askpass", action="store_true", help="use graphical sudo authorization")
    args = parser.parse_args(argv)
    interactive = args.run and not args.askpass and interactive_terminal()
    if not interactive:
        try:
            os.setsid()  # allow the Settings window to close
        except OSError:
            pass
    agent = Agent(args.root, args.channel, interactive)
    lock = os.open(str(agent.lock_path), os.O_RDWR | os.O_CREAT, 0o600)
    os.fchmod(lock, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        message = "another update agent is already running; not starting"
        print(message, file=sys.stderr)
        # A legacy instance may hold the lock before it has a log. Never
        # append to the winning operation or replace its current-log link.
        try:
            fd = os.open(agent.directory / "agent.log", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w") as stream:
                print(message, file=stream)
        except OSError:
            pass
        os.close(lock)
        return 3
    agent.start_log("run" if args.run else "check")
    try:
        if args.run:
            return agent.run()
        return 1 if agent.check() == "failed" else 0
    except Exception:
        agent.crash()
        return 1


if __name__ == "__main__":
    sys.exit(main())
