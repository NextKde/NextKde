"""Bounded per-operation log files shared by the KOS update and AI agents."""
import os
import re
import tempfile
from datetime import datetime, timezone
from pathlib import Path

LOG_LIMIT_BYTES = 4 * 1024 * 1024
LOG_KEEP_FILES = 20
TRUNCATION_NOTICE = b"[... earlier log content dropped ...]\n"


def logs_root():
    """Root directory for all KOS agent logs."""
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(base).expanduser() / "kos/logs"


def new_log_path(logs_dir, action):
    logs_dir = Path(logs_dir)
    logs_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(logs_dir, 0o700)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    safe = re.sub(r"[^A-Za-z0-9._-]+", "-", action).strip("-") or "action"
    path = logs_dir / f"{safe}-{stamp}.log"
    suffix = 1
    while path.exists():
        path = logs_dir / f"{safe}-{stamp}-{suffix}.log"
        suffix += 1
    return path


def append_log(path, data):
    """Append to a private log, keeping one oversized block within the byte limit."""
    path = Path(path)
    if isinstance(data, str):
        data = data.encode("utf-8", errors="replace")
    elif not isinstance(data, (bytes, bytearray, memoryview)):
        data = str(data).encode("utf-8", errors="replace")
    data = bytes(data)
    if not data:
        return
    budget = max(1, LOG_LIMIT_BYTES - len(TRUNCATION_NOTICE))
    if len(data) > budget:
        data = TRUNCATION_NOTICE + data[-budget:]
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.fchmod(fd, 0o600)
        view = memoryview(data)
        while view:
            written = os.write(fd, view)
            view = view[written:]
    finally:
        os.close(fd)


def prune_logs(logs_dir, keep):
    """Keep the current log and the newest others within the count and byte budget."""
    logs_dir = Path(logs_dir)
    keep = Path(keep) if keep is not None else None
    if keep is not None:
        _trim_log_tail(keep)
    try:
        files = sorted(
            (path for path in logs_dir.glob("*.log") if path.is_file() and path != keep),
            key=lambda path: (path.stat().st_mtime, path.name),
            reverse=True,
        )
    except OSError:
        return
    total = 0
    kept = 0
    if keep is not None and keep.is_file():
        try:
            total = keep.stat().st_size
        except OSError:
            pass
        else:
            kept = 1
    selected = set()
    for path in files:
        try:
            size = path.stat().st_size
        except OSError:
            continue
        if kept >= LOG_KEEP_FILES or total + size > LOG_LIMIT_BYTES:
            continue
        selected.add(path)
        kept += 1
        total += size
    for path in files:
        if path in selected:
            continue
        try:
            path.unlink(missing_ok=True)
        except OSError:
            pass


def _trim_log_tail(path):
    try:
        size = path.stat().st_size
    except OSError:
        return
    if size <= LOG_LIMIT_BYTES:
        return
    budget = max(1, LOG_LIMIT_BYTES - len(TRUNCATION_NOTICE))
    try:
        with path.open("rb") as stream:
            stream.seek(size - budget)
            tail = stream.read(budget)
    except OSError:
        return
    temp_name = None
    try:
        fd, temp_name = tempfile.mkstemp(prefix=f".{path.name}-", dir=path.parent)
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), 0o600)
            stream.write(TRUNCATION_NOTICE)
            stream.write(tail)
        os.replace(temp_name, path)
    except OSError:
        if temp_name:
            try:
                os.unlink(temp_name)
            except OSError:
                pass
