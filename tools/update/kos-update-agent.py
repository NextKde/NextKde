#!/usr/bin/env python3
"""Check for and apply KOS source updates (Python 3 standard library only).

--check compares the checkout with a release channel and reports; --run selects
that channel, then runs tools/kosctl install. Channels: stable (latest official
GitHub release tag) and main (origin/main, development). Progress goes to
status.json, and each operation's log (including child output) goes to its own
file under $XDG_STATE_HOME/kos/logs/update/.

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
import subprocess
import sys
import tempfile
import time
import traceback
from datetime import datetime, timezone

try:
    from agent_logs import append_log, logs_root, new_log_path, prune_logs
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "common"))
    from agent_logs import append_log, logs_root, new_log_path, prune_logs

SCHEMA_VERSION = 1
CHECK_TIMEOUT = 120
MERGE_TIMEOUT = 120
INSTALL_TIMEOUT = 3600
NETWORK_TIMEOUT = 20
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


def interactive_terminal():
    # sudo prompts on /dev/tty, so only a run attached to a terminal can own
    # the password prompt; detached runs have no controlling terminal.
    if not sys.stdout.isatty():
        return False
    try:
        tty = os.open("/dev/tty", os.O_RDWR)
    except OSError:
        return False
    os.close(tty)
    return True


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
    def __init__(self, root=None, channel=None, askpass=False):
        self.directory = state_dir()
        self.directory.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(self.directory, 0o700)
        self.status_path = self.directory / "status.json"
        self.logs_dir = logs_root() / "update"
        self.log_path = None
        self.terminal = sys.stdout.isatty()
        self.interactive = not askpass and interactive_terminal()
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

    def echo(self, text):
        if not self.terminal:
            return
        try:
            sys.stdout.write(text)
            sys.stdout.flush()
        except (OSError, ValueError):
            self.terminal = False

    def echo_bytes(self, data):
        if not self.terminal:
            return
        try:
            fd = sys.stdout.fileno()
            view = memoryview(data)
            while view:
                written = os.write(fd, view)
                view = view[written:]
        except (OSError, ValueError):
            self.terminal = False

    def log(self, message):
        if self.log_path is None:
            self.log_path = new_log_path(self.logs_dir, "agent")
            self.status["logPath"] = str(self.log_path)
        append_log(self.log_path, f"[{now()}] {message}\n")
        self.echo(message + "\n")

    def start_log(self, action, prune=True):
        """Each operation writes its own log; older logs are bounded."""
        path = new_log_path(self.logs_dir, action)
        self.log_path = path
        self.status["logPath"] = str(path)
        marker = f"--- {action} channel={self.channel} ---"
        append_log(path, f"[{now()}] {marker}\n")
        self.echo(marker + "\n")
        if prune:
            prune_logs(self.logs_dir, path)

    def prune_run_logs(self):
        if self.log_path is not None:
            prune_logs(self.logs_dir, self.log_path)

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

    def stable_askpass(self, source):
        destination = self.directory / "kos-askpass.sh"
        try:
            if Path(source).resolve() != destination.resolve():
                shutil.copy2(source, destination)
            destination.chmod(0o700)
        except OSError:
            return ""
        os.environ["SUDO_ASKPASS"] = str(destination)
        return str(destination)

    def askpass(self):
        candidate = os.environ.get("SUDO_ASKPASS", "")
        if Path(candidate).name == "ksshaskpass":
            candidate = ""
            os.environ.pop("SUDO_ASKPASS", None)
        if candidate and os.access(candidate, os.X_OK):
            # Selection replaces the source checkout, so a helper inside it
            # would disappear before install runs sudo.
            if not self.root or not Path(candidate).resolve().is_relative_to(self.root):
                return candidate
            copied = self.stable_askpass(candidate)
            if copied:
                return copied
        if shutil.which("kdialog"):
            # Refresh the stable copy from this checkout; reuse an earlier copy
            # if the checkout no longer has the helper (for example after a
            # failed select).
            source = Path(__file__).with_name("kos-askpass.sh")
            if source.is_file() and os.access(source, os.X_OK):
                copied = self.stable_askpass(source)
                if copied:
                    return copied
            helper = self.directory / "kos-askpass.sh"
            if helper.is_file() and os.access(helper, os.X_OK):
                os.environ["SUDO_ASKPASS"] = str(helper)
                return str(helper)
        return ""

    def source_switched_hint(self):
        """The checkout already moved; the installed copy did not."""
        version = read_version(self.root) if self.root else ""
        revision = read_revision(self.root)[:7] if self.root else ""
        where = version or revision
        if not where:
            return "The source checkout is unchanged."
        return (f"The source checkout is now {where}, but the installed copy still runs the "
                "previous build. Rerun the update, or run ./tools/kosctl install from the "
                "checkout. See the log for details.")

    def install(self):
        self.log("--- kosctl install ---")
        code = None
        process = None
        try:
            env = {**os.environ}
            if self.interactive:
                # The terminal owns sudo's password prompt; askpass is only for
                # the detached fallback when no terminal is available.
                env.pop("KOS_SUDO_ASKPASS", None)
            else:
                env["KOS_SUDO_ASKPASS"] = "1"
            process = subprocess.Popen(
                [str(self.kosctl), "install"],
                cwd=str(self.root),
                env=env,
                stdin=None if self.interactive else subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
            )
            output_stream = process.stdout
            if output_stream is None:
                process.kill()
                raise OSError("kosctl install did not provide an output pipe")
            deadline = time.monotonic() + INSTALL_TIMEOUT
            try:
                output = output_stream.fileno()
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    ready, _, _ = select.select([output], [], [], min(remaining, 0.5))
                    if not ready:
                        continue
                    chunk = os.read(output, 65536)
                    if not chunk:
                        try:
                            code = process.wait(
                                timeout=max(0.1, deadline - time.monotonic())
                            )
                        except subprocess.TimeoutExpired:
                            code = None
                        break
                    append_log(self.log_path, chunk)
                    self.echo_bytes(chunk)
                if code is None:
                    process.kill()
                    process.wait()
            finally:
                output_stream.close()
        except OSError as error:
            if process is not None:
                if process.poll() is None:
                    try:
                        process.kill()
                    except OSError:
                        pass
                try:
                    process.wait()
                except OSError:
                    pass
            self.set_state("failed", "install", error=f"Cannot run {self.kosctl}: {error}")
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
        if not self.interactive:
            # kosctl authorizes only when the system plugin copy is actually needed;
            # exporting the helper here lets it prompt without a terminal.
            self.askpass()
        self.set_state("updating", "merge")
        code = self.select()
        if code != 0:
            return code
        self.status["branch"] = current_branch(self.root)
        self.status["sourceVersion"] = read_version(self.root)
        self.status["sourceRevision"] = read_revision(self.root)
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
    parser.add_argument("--askpass", action="store_true",
                        help="ask for the administrator password with a graphical helper")
    args = parser.parse_args(argv)
    if args.askpass or not interactive_terminal():
        try:
            os.setsid()  # keep running when the Settings window that started us closes
        except OSError:
            pass
    agent = Agent(args.root, args.channel, askpass=args.askpass)
    lock = os.open(str(agent.lock_path), os.O_RDWR | os.O_CREAT, 0o600)
    os.fchmod(lock, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        # Another agent owns the logs and is still writing; leave them untouched.
        agent.start_log("lock", prune=False)
        agent.log("another update agent is already running; not starting")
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
    finally:
        agent.prune_run_logs()


if __name__ == "__main__":
    sys.exit(main())
