#!/usr/bin/env python3
"""Manage on-device AI engine and manifest-driven AI model services.

Runs out of process on behalf of Settings (ServicesSettingsPage /
AiServicesController). Uses Python 3 standard library only, never invokes
sudo or distro package managers, and persists progress/state to
$XDG_STATE_HOME/kos/ai/status.json.

Exit codes: 0 ok, 1 failed or blocked, 3 lock already held.
"""
import argparse
import fcntl
import glob
import hashlib
import json
import os
import platform
import shutil
import signal
import socket
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

SCHEMA_VERSION = 1
ENGINE_API_VERSION = 2
LOG_LIMIT_BYTES = 4 * 1024 * 1024
NETWORK_TIMEOUT = 30
SOCKET_TIMEOUT = float(os.environ.get("KOS_AI_SOCKET_TIMEOUT") or 30)
DOWNLOAD_DEADLINE_SECONDS = float(os.environ.get("KOS_AI_DOWNLOAD_TIMEOUT") or 600)
MAX_MODEL_BYTES = 512 * 1024 * 1024
MAX_CATALOG_BYTES = 2 * 1024 * 1024


class AgentError(RuntimeError):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code

ORT_VERSION = "1.30.0"
ORT_URL = (
    f"https://github.com/microsoft/onnxruntime/releases/download/"
    f"v{ORT_VERSION}/onnxruntime-linux-x64-{ORT_VERSION}.tgz"
)
ORT_SHA256 = "a5ed5a3cac51fbb2e90da632ae43d19212faaa20e76484e62bcb7c23ddb3b3fd"


def now():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def prefix_dir():
    return Path(os.environ.get("KOS_PREFIX") or (Path.home() / ".local")).expanduser()


def atomic_install_file(src, dst, mode=0o755):
    """Copy a file to a temporary sibling and atomically replace dst."""
    dst = Path(dst)
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.parent / f".{dst.name}.new.{os.getpid()}"
    try:
        shutil.copy2(src, tmp)
        os.chmod(tmp, mode)
        os.replace(tmp, dst)
    except Exception:
        if tmp.exists():
            tmp.unlink()
        raise


def terminate_running_worker(worker_path):
    """Send SIGTERM to any existing user kos-ai-worker process so kos-platform respawns the new binary."""
    target = str(Path(worker_path))
    uid = os.getuid()
    self_pid = os.getpid()
    for entry in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            pid = int(entry.split("/")[2])
            if pid == self_pid:
                continue
            proc_dir = Path("/proc") / str(pid)
            if proc_dir.stat().st_uid != uid:
                continue
            raw = Path(entry).read_bytes()
            argv0 = raw.split(b"\x00", 1)[0].decode("utf-8", errors="ignore")
            if argv0 == target:
                os.kill(pid, signal.SIGTERM)
        except (OSError, ValueError):
            continue


def config_dir():
    return Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config")).expanduser()


def cache_dir():
    return Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")).expanduser()


def state_dir():
    override = os.environ.get("KOS_AI_STATE_DIR")
    if override:
        return Path(override).expanduser()
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(base).expanduser() / "kos/ai"


def release_record_path():
    override = os.environ.get("KOS_RELEASE_RECORD")
    if override:
        return Path(override).expanduser()
    return prefix_dir() / "share/kos/release.json"


def read_json(path):
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def write_json_atomic(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            os.fchmod(stream.fileno(), 0o600)
            stream.write(payload)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def append_text(path, text):
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.fchmod(fd, 0o600)
        os.write(fd, text.encode("utf-8", errors="replace"))
    finally:
        os.close(fd)


def run_cmd(args, cwd=None, timeout=60):
    try:
        return subprocess.run(
            list(args),
            cwd=str(cwd) if cwd else None,
            text=True,
            capture_output=True,
            timeout=timeout,
            env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(args, 1, "", str(exc))


def dir_bytes(path):
    total = 0
    root = Path(path)
    if not root.exists():
        return 0
    for item in root.rglob("*"):
        try:
            if item.is_file() and not item.is_symlink():
                total += item.stat().st_size
        except OSError:
            pass
    return total


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest().lower()


def parse_semver(value):
    parts = []
    for part in str(value or "0").strip().lstrip("v").split("."):
        num = ""
        for ch in part:
            if ch.isdigit():
                num += ch
            else:
                break
        parts.append(int(num) if num else 0)
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])


def is_valid_sha256(value):
    s = str(value or "").strip().lower()
    return len(s) == 64 and all(c in "0123456789abcdef" for c in s)


def is_safe_model_name(name):
    """Accept only a single plain filename inside models_dir (no paths or traversal)."""
    if not isinstance(name, str):
        return False
    cleaned = name.strip()
    if not cleaned or cleaned in (".", ".."):
        return False
    if "/" in cleaned or "\\" in cleaned or "\x00" in cleaned:
        return False
    path = Path(cleaned)
    return not path.is_absolute() and path.name == cleaned


def parse_safe_cache_subdir(raw):
    """Return validated relative path segments under liquid_cache, or None if empty."""
    if raw is None:
        return None
    if not isinstance(raw, str):
        raise ValueError("Invalid cacheSubdir type")
    cleaned = raw.strip()
    if not cleaned:
        return None
    if cleaned.startswith("/") or "\\" in cleaned or "\x00" in cleaned:
        raise ValueError(f"Unsafe cacheSubdir: {raw!r}")
    cleaned = cleaned.rstrip("/")
    if not cleaned:
        raise ValueError(f"Unsafe cacheSubdir: {raw!r}")
    parts = cleaned.split("/")
    if any(not part or part in (".", "..") for part in parts):
        raise ValueError(f"Unsafe cacheSubdir: {raw!r}")
    if parts[0] == "models":
        raise ValueError(f"cacheSubdir cannot overlap models directory: {raw!r}")
    return parts


def is_http_url(url):
    parsed = urllib.parse.urlsplit(str(url or "").strip())
    return parsed.scheme in ("http", "https") and bool(parsed.netloc)


def validate_remote_catalog(parsed):
    """Validate untrusted remote AI catalog entries before persisting or using them."""
    if (
        not isinstance(parsed, dict)
        or parsed.get("schemaVersion") != SCHEMA_VERSION
        or not isinstance(parsed.get("services"), list)
    ):
        raise ValueError("AI catalog schema is invalid")
    for entry in parsed["services"]:
        if not isinstance(entry, dict):
            raise ValueError("AI catalog service entry must be an object")
        if entry.get("cacheSubdir") is not None:
            parse_safe_cache_subdir(entry.get("cacheSubdir"))
        files = entry.get("files")
        if files is not None:
            if not isinstance(files, list):
                raise ValueError("AI catalog files entry must be a list")
            for file_entry in files:
                if not isinstance(file_entry, dict):
                    raise ValueError("AI catalog file entry must be an object")
                if not is_safe_model_name(file_entry.get("name")):
                    raise ValueError(f"Unsafe model filename in catalog: {file_entry.get('name')!r}")
                file_url = str(file_entry.get("url") or "").strip()
                if file_url and not is_http_url(file_url):
                    raise ValueError(f"Disallowed model URL scheme in remote catalog: {file_url!r}")
                mirrors = file_entry.get("mirrors")
                if mirrors is not None:
                    if not isinstance(mirrors, list):
                        raise ValueError("AI catalog mirrors entry must be a list")
                    for mirror in mirrors:
                        mirror_url = str(mirror or "").strip()
                        if mirror_url and not is_http_url(mirror_url):
                            raise ValueError(f"Disallowed mirror URL scheme in remote catalog: {mirror_url!r}")


def validate_tar_members(tf, dest_dir):
    """Reject path traversal, unsafe link targets, and special device files on Python < 3.12."""
    dest_root = Path(dest_dir).resolve()
    for member in tf.getmembers():
        if not (member.isfile() or member.isdir() or member.issym() or member.islnk()):
            raise RuntimeError(f"Unsafe archive member type: {member.name}")
        member_path = Path(member.name)
        if member_path.is_absolute() or ".." in member_path.parts or "\\" in member.name:
            raise RuntimeError(f"Unsafe archive member path: {member.name}")
        resolved = (dest_root / member_path).resolve()
        if resolved != dest_root and not resolved.is_relative_to(dest_root):
            raise RuntimeError(f"Archive member escapes destination: {member.name}")
        if member.issym() or member.islnk():
            link_path = Path(member.linkname)
            if link_path.is_absolute() or "\\" in member.linkname:
                raise RuntimeError(f"Unsafe archive link target: {member.name} -> {member.linkname}")
            link_base = resolved.parent if member.issym() else dest_root
            link_resolved = (link_base / link_path).resolve()
            if link_resolved != dest_root and not link_resolved.is_relative_to(dest_root):
                raise RuntimeError(f"Archive link escapes destination: {member.name} -> {member.linkname}")


def probe_qt_version():
    if os.environ.get("KOS_AI_QT_VERSION"):
        return os.environ["KOS_AI_QT_VERSION"].strip()
    for tool, args in (("qtpaths6", ("--qt-version",)), ("qmake6", ("-query", "QT_VERSION"))):
        exe = shutil.which(tool)
        if exe:
            res = run_cmd([exe, *args], timeout=10)
            if res.returncode == 0 and res.stdout.strip():
                return res.stdout.strip()
    if shutil.which("pkg-config"):
        res = run_cmd(["pkg-config", "--modversion", "Qt6Core"], timeout=10)
        if res.returncode == 0 and res.stdout.strip():
            return res.stdout.strip()
    return ""


def probe_qt_install_libs():
    for tool, args in (("qtpaths6", ("--query", "QT_INSTALL_LIBS")), ("qmake6", ("-query", "QT_INSTALL_LIBS"))):
        exe = shutil.which(tool)
        if exe:
            res = run_cmd([exe, *args], timeout=10)
            if res.returncode == 0 and res.stdout.strip():
                return Path(res.stdout.strip())
    return None


def probe_quick3d_available():
    override = os.environ.get("KOS_AI_HAS_QUICK3D")
    if override is not None:
        return override.strip().lower() in ("1", "true", "yes", "on")
    if shutil.which("pkg-config"):
        res = run_cmd(["pkg-config", "--exists", "Qt6Quick3D"], timeout=10)
        if res.returncode == 0:
            return True
    libs = probe_qt_install_libs()
    if libs and (libs / "cmake/Qt6Quick3D/Qt6Quick3DConfig.cmake").is_file():
        return True
    for pattern in (
        "/usr/lib/cmake/Qt6Quick3D/Qt6Quick3DConfig.cmake",
        "/usr/lib64/cmake/Qt6Quick3D/Qt6Quick3DConfig.cmake",
        "/usr/lib/*/cmake/Qt6Quick3D/Qt6Quick3DConfig.cmake",
    ):
        if glob.glob(pattern):
            return True
    return False


def find_non_x64_onnxruntime():
    ort_include = ""
    for d in ("/usr/include/onnxruntime", "/usr/local/include/onnxruntime"):
        if os.path.isfile(os.path.join(d, "onnxruntime_cxx_api.h")):
            ort_include = d
            break
    ort_library = ""
    for pattern in ("/usr/lib/*/libonnxruntime.so", "/usr/lib64/libonnxruntime.so", "/usr/lib/libonnxruntime.so"):
        matches = sorted(glob.glob(pattern))
        if matches:
            ort_library = matches[0]
            break
    return ort_include, ort_library


def probe_opencv_available():
    """Return True when OpenCV 4 or 5 headers/CMake config are installed."""
    pkg = shutil.which("pkg-config")
    if pkg:
        for name in ("opencv4", "opencv5", "opencv"):
            if run_cmd([pkg, "--exists", name], timeout=10).returncode == 0:
                return True
    for pattern in (
        "/usr/lib/cmake/opencv*/OpenCVConfig.cmake",
        "/usr/lib64/cmake/opencv*/OpenCVConfig.cmake",
        "/usr/lib/*/cmake/opencv*/OpenCVConfig.cmake",
        "/usr/local/lib/cmake/opencv*/OpenCVConfig.cmake",
        "/usr/local/lib64/cmake/opencv*/OpenCVConfig.cmake",
        "/usr/share/opencv*/OpenCVConfig.cmake",
    ):
        if glob.glob(pattern):
            return True
    return False


def probe_dependencies():
    override = os.environ.get("KOS_AI_MISSING_DEPS")
    if override is not None:
        items = [x.strip() for x in override.split(",") if x.strip()]
        req = [x for x in items if x != "qt6-quick3d"]
        opt = ["qt6-quick3d"] if "qt6-quick3d" in items else []
        return req, opt

    missing_required = []
    missing_optional = []
    if not shutil.which("cmake"):
        missing_required.append("cmake")
    if not (shutil.which("g++") or shutil.which("clang++")):
        missing_required.append("c++-compiler")
    if not probe_opencv_available():
        missing_required.append("opencv")
    if platform.machine() != "x86_64":
        inc, lib = find_non_x64_onnxruntime()
        if not inc or not lib:
            missing_required.append("onnxruntime-dev")
    if not probe_quick3d_available():
        missing_optional.append("qt6-quick3d")
    return missing_required, missing_optional


class Agent:
    def __init__(self):
        self.state_dir = state_dir()
        self.state_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(self.state_dir, 0o700)
        self.status_path = self.state_dir / "status.json"
        self.installed_path = self.state_dir / "installed.json"
        self.models_manifest_path = self.state_dir / "models-manifest.json"
        self.remote_catalog_path = self.state_dir / "remote-catalog.json"
        self.log_path = self.state_dir / "agent.log"
        self.lock_path = self.state_dir / "agent.lock"

        self.prefix = prefix_dir()
        self.config = config_dir()
        self.cache = cache_dir()
        self.liquid_cache = self.cache / "liquid-shell"
        self.models_dir = self.liquid_cache / "models"
        self.shell_config = self.config / "quickshell/kos"

        record = read_json(release_record_path())
        raw_root = str(os.environ.get("KOS_AI_SOURCE_ROOT") or record.get("sourceRoot") or "").strip()
        self.source_root = Path(raw_root).expanduser().resolve() if raw_root else None
        self.status = read_json(self.status_path)
        if self.status.get("schemaVersion") != SCHEMA_VERSION:
            self.status = {}
        self.cancelled = False
        self.writing_atomic = False

    def check_cancelled(self):
        if self.cancelled:
            raise AgentError("CANCELLED", "Operation cancelled")

    def run_cancellable_cmd(self, args, cwd=None, timeout=60):
        self.check_cancelled()
        proc = subprocess.Popen(
            list(args),
            cwd=str(cwd) if cwd else None,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
        )
        deadline = time.monotonic() + timeout
        while True:
            rc = proc.poll()
            if rc is not None:
                out, err = proc.communicate()
                return subprocess.CompletedProcess(args, rc, out or "", err or "")
            if self.cancelled:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
                raise AgentError("CANCELLED", "Operation cancelled")
            if time.monotonic() > deadline:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
                raise AgentError("DOWNLOAD_TIMEOUT", f"Command timed out: {args[0]}")
            time.sleep(0.25)

    def log(self, message):
        append_text(self.log_path, f"[{now()}] {message}\n")

    def start_log(self, action):
        try:
            if self.log_path.exists() and self.log_path.stat().st_size > LOG_LIMIT_BYTES:
                os.replace(self.log_path, self.log_path.with_name("agent.log.1"))
        except OSError:
            pass
        append_text(self.log_path, f"[{now()}] --- {action} ---\n")

    def write_status(self):
        self.writing_atomic = True
        try:
            write_json_atomic(self.status_path, self.status)
        finally:
            self.writing_atomic = False
        if self.cancelled:
            raise AgentError("CANCELLED", "Operation cancelled")

    def source_commit(self):
        if os.environ.get("KOS_AI_SOURCE_COMMIT"):
            return os.environ["KOS_AI_SOURCE_COMMIT"].strip()
        if not self.source_root or not self.source_root.is_dir():
            return ""
        res = run_cmd(["git", "-C", str(self.source_root), "rev-parse", "HEAD"], timeout=15)
        return res.stdout.strip() if res.returncode == 0 else ""

    def source_available(self):
        return bool(
            self.source_root
            and (self.source_root / "services/ai/standalone/CMakeLists.txt").is_file()
        )

    def builtin_catalog_path(self):
        candidates = []
        if os.environ.get("KOS_AI_BUILTIN_CATALOG"):
            candidates.append(Path(os.environ["KOS_AI_BUILTIN_CATALOG"]).expanduser())
        candidates.append(self.prefix / "share/kos/ai/ai-services.json")
        if self.source_root:
            candidates.append(self.source_root / "apps/settings/app-store/ai-services.json")
        candidates.append(Path(__file__).resolve().parents[2] / "apps/settings/app-store/ai-services.json")
        for c in candidates:
            if c.is_file():
                return c
        return None

    def resolved_catalog_url(self, builtin):
        env_url = os.environ.get("KOS_AI_CATALOG_URL", "").strip()
        if env_url:
            return env_url
        cfg = read_json(self.config / "kos/ai-services-source.json")
        cfg_url = str(cfg.get("catalogUrl") or "").strip()
        if cfg_url:
            return cfg_url
        return str(builtin.get("catalogUrl") or "").strip()

    @staticmethod
    def _catalog_version_key(catalog):
        if not isinstance(catalog, dict):
            return (0, (0, 0, 0))
        engine_api = int(catalog.get("engineApiVersion") or 1)
        services = catalog.get("services")
        max_ver = (0, 0, 0)
        if isinstance(services, list):
            for entry in services:
                if isinstance(entry, dict):
                    max_ver = max(max_ver, parse_semver(entry.get("version")))
        return (engine_api, max_ver)

    def load_catalog(self, fetch_remote=False):
        builtin_path = self.builtin_catalog_path()
        builtin = read_json(builtin_path) if builtin_path else {}
        url = self.resolved_catalog_url(builtin)
        if fetch_remote and url:
            self.fetch_remote_catalog(url)
        remote = read_json(self.remote_catalog_path)
        remote_valid = False
        if remote:
            try:
                validate_remote_catalog(remote)
                remote_valid = True
            except ValueError as exc:
                self.log(f"Ignoring invalid cached remote AI catalog: {exc}")
        if (
            remote_valid
            and (fetch_remote or self._catalog_version_key(remote) >= self._catalog_version_key(builtin))
        ):
            return remote, url
        return builtin, url

    def fetch_remote_catalog(self, url):
        if not is_http_url(url):
            raise RuntimeError(f"Disallowed AI catalog URL scheme: {url}")
        self.log(f"Fetching remote AI catalog from {url}")
        req = urllib.request.Request(url, headers={"User-Agent": "kos-ai-agent/1"})
        try:
            with urllib.request.urlopen(req, timeout=NETWORK_TIMEOUT) as resp:
                raw = resp.read(MAX_CATALOG_BYTES + 1)
        except (urllib.error.URLError, OSError, TimeoutError) as exc:
            raise RuntimeError(f"Failed to fetch AI catalog: {exc}") from exc
        if len(raw) > MAX_CATALOG_BYTES:
            raise RuntimeError("AI catalog exceeds maximum size")
        try:
            parsed = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError) as exc:
            raise RuntimeError(f"Invalid AI catalog JSON: {exc}") from exc
        try:
            validate_remote_catalog(parsed)
        except ValueError as exc:
            raise RuntimeError(str(exc)) from exc
        write_json_atomic(self.remote_catalog_path, parsed)

    def safe_model_path(self, name):
        if not is_safe_model_name(name):
            raise AgentError("UNSAFE_PATH", f"Unsafe model filename: {name!r}")
        cleaned = name.strip()
        if self.models_dir.is_symlink():
            raise AgentError("UNSAFE_PATH", "Models directory cannot be a symlink")
        candidate = self.models_dir / cleaned
        if candidate.is_symlink():
            raise AgentError("UNSAFE_PATH", f"Model target cannot be a symlink: {cleaned}")
        models_root = self.models_dir.resolve()
        resolved = candidate.resolve()
        if resolved.parent != models_root:
            raise AgentError("UNSAFE_PATH", f"Model path escapes models directory: {cleaned}")
        return candidate

    def safe_cache_subdir(self, raw):
        try:
            parts = parse_safe_cache_subdir(raw)
        except ValueError as exc:
            raise AgentError("UNSAFE_PATH", str(exc)) from exc
        if not parts:
            return None
        if self.liquid_cache.is_symlink():
            raise AgentError("UNSAFE_PATH", "Cache root cannot be a symlink")
        cur = self.liquid_cache
        for part in parts:
            cur = cur / part
            if cur.is_symlink():
                raise AgentError("UNSAFE_PATH", f"Cache subdirectory cannot traverse symlink: {raw!r}")
        cache_root = self.liquid_cache.resolve()
        resolved = cur.resolve()
        if resolved == cache_root or not resolved.is_relative_to(cache_root):
            raise AgentError("UNSAFE_PATH", f"Cache subdirectory escapes cache root: {raw!r}")
        return cur

    def worker_bin(self):
        return self.prefix / "libexec/kos-ai-worker"

    def spatial3d_dir(self):
        return self.shell_config / "Kos/Spatial3D"

    def is_worker_installed(self):
        w = self.worker_bin()
        return w.is_file() and os.access(w, os.X_OK)

    def is_spatial3d_installed(self):
        d = self.spatial3d_dir()
        return (d / "qmldir").is_file() and any(d.glob("*.so"))

    def read_installed(self):
        data = read_json(self.installed_path)
        if not isinstance(data.get("engine"), dict):
            data["engine"] = {}
        if not isinstance(data.get("services"), dict):
            data["services"] = {}
        return data

    def write_installed(self, data):
        write_json_atomic(self.installed_path, data)

    def rebuild_models_manifest(self, installed):
        models = {}
        for svc in installed.get("services", {}).values():
            if not isinstance(svc, dict):
                continue
            for f in svc.get("files", []):
                if not isinstance(f, dict):
                    continue
                name = str(f.get("name") or "").strip()
                sha = str(f.get("sha256") or "").strip().lower()
                url = str(f.get("url") or "").strip()
                if is_safe_model_name(name) and is_valid_sha256(sha):
                    models[name] = {"sha256": sha, "url": url}
        write_json_atomic(self.models_manifest_path, {"schemaVersion": 1, "models": models})

    def service_files_verified(self, service_entry):
        files = service_entry.get("files") or []
        if not files:
            return False
        for f in files:
            name = str(f.get("name") or "").strip()
            expected_sha = str(f.get("sha256") or "").strip().lower()
            if not is_valid_sha256(expected_sha):
                return False
            try:
                target = self.safe_model_path(name)
            except AgentError:
                return False
            if not target.is_file():
                return False
            if sha256_file(target) != expected_sha:
                return False
        return True

    def build_snapshot(self, catalog, catalog_url, extra=None):
        installed = self.read_installed()
        eng_rec = installed["engine"]
        worker_ok = self.is_worker_installed()
        spatial3d_ok = self.is_spatial3d_installed()
        cur_commit = self.source_commit()
        cur_qt = probe_qt_version()
        missing_req, missing_opt = probe_dependencies()
        installed_commit = str(eng_rec.get("sourceCommit") or "")
        installed_qt = str(eng_rec.get("qtVersion") or "")
        qt_rebuild_needed = bool(
            worker_ok
            and spatial3d_ok
            and cur_qt
            and installed_qt
            and cur_qt != installed_qt
        )
        installed_api = int(eng_rec.get("engineApiVersion") or (1 if worker_ok else 0))
        engine_update = bool(
            worker_ok
            and (
                (cur_commit and installed_commit and cur_commit != installed_commit)
                or installed_api < ENGINE_API_VERSION
            )
        )

        engine_info = {
            "installed": worker_ok,
            "workerInstalled": worker_ok,
            "hasSpatial3D": spatial3d_ok,
            "sourceRootAvailable": self.source_available(),
            "sourceCommit": cur_commit,
            "installedCommit": installed_commit,
            "qtVersion": cur_qt,
            "installedQtVersion": installed_qt,
            "engineApiVersion": ENGINE_API_VERSION,
            "installedApiVersion": installed_api,
            "updateAvailable": engine_update,
            "qtRebuildNeeded": qt_rebuild_needed,
            "missingRequiredDeps": missing_req,
            "missingOptionalDeps": missing_opt,
            "installedAt": str(eng_rec.get("installedAt") or ""),
        }

        services_list = []
        raw_services = catalog.get("services") if isinstance(catalog.get("services"), list) else []
        for entry in raw_services:
            if not isinstance(entry, dict) or not entry.get("id"):
                continue
            sid = str(entry["id"])
            svc_rec = installed["services"].get(sid) if isinstance(installed["services"].get(sid), dict) else {}
            models_ready = self.service_files_verified(entry)
            installed_ver = str(svc_rec.get("version") or "")
            svc_installed = bool(svc_rec)
            catalog_ver = str(entry.get("version") or "1.0.0")
            update_available = bool(
                svc_installed and parse_semver(catalog_ver) > parse_semver(installed_ver or "0")
            )
            min_api = int(entry.get("minEngineApi") or 1)
            engine_upgrade_req = bool(worker_ok and installed_api < min_api)
            try:
                sub_dir = self.safe_cache_subdir(entry.get("cacheSubdir"))
            except AgentError:
                sub_dir = None
            generated_bytes = dir_bytes(sub_dir) if sub_dir else 0
            model_bytes = 0
            for f in entry.get("files") or []:
                try:
                    p = self.safe_model_path(f.get("name"))
                except AgentError:
                    continue
                if p.is_file():
                    model_bytes += p.stat().st_size

            item = dict(entry)
            item.update(
                {
                    "installed": svc_installed,
                    "modelsReady": models_ready,
                    "installedVersion": installed_ver,
                    "updateAvailable": update_available,
                    "engineUpgradeRequired": engine_upgrade_req,
                    "modelBytes": model_bytes,
                    "generatedBytes": generated_bytes,
                }
            )
            services_list.append(item)

        snap = {
            "schemaVersion": SCHEMA_VERSION,
            "pid": 0,
            "state": self.status.get("state") or "idle",
            "action": self.status.get("action") or "",
            "activeTarget": self.status.get("activeTarget") or "",
            "stage": self.status.get("stage") or "",
            "progress": self.status.get("progress", -1.0),
            "startedAt": self.status.get("startedAt") or "",
            "finishedAt": self.status.get("finishedAt") or "",
            "checkedAt": now(),
            "error": self.status.get("error") or "",
            "errorCode": self.status.get("errorCode") or "",
            "missingDeps": self.status.get("missingDeps") or [],
            "logPath": str(self.log_path),
            "sourceRoot": str(self.source_root or ""),
            "catalogUrl": catalog_url,
            "shellRestartRecommended": bool(self.status.get("shellRestartRecommended", False)),
            "engine": engine_info,
            "services": services_list,
        }
        if extra:
            snap.update(extra)
        self.status = snap
        return snap

    def set_progress(self, action, target, stage, progress=-1.0):
        self.status["pid"] = os.getpid()
        self.status["state"] = "busy"
        self.status["action"] = action
        self.status["activeTarget"] = target
        self.status["stage"] = stage
        self.status["progress"] = progress
        self.status["error"] = ""
        self.status["errorCode"] = ""
        self.status["missingDeps"] = []
        self.write_status()

    def download_file(self, urls, destination, expected_sha256, action, target, stage_label):
        destination = Path(destination)
        if destination.is_symlink():
            raise AgentError("UNSAFE_PATH", f"Download target cannot be a symlink: {destination.name}")
        destination.parent.mkdir(parents=True, exist_ok=True)
        last_err = None
        last_code = "NETWORK_ERROR"
        for url in urls:
            if not url:
                continue
            self.check_cancelled()
            self.log(f"Downloading {url} -> {destination}")
            fd, tmp_name = tempfile.mkstemp(prefix=f".{destination.name}-", dir=destination.parent)
            os.close(fd)
            tmp_path = Path(tmp_name)
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "kos-ai-agent/1"})
                deadline = time.monotonic() + DOWNLOAD_DEADLINE_SECONDS
                with urllib.request.urlopen(req, timeout=SOCKET_TIMEOUT) as resp:
                    total_hdr = resp.headers.get("Content-Length")
                    total = int(total_hdr) if total_hdr and total_hdr.isdigit() else -1
                    received = 0
                    h = hashlib.sha256()
                    last_tick = 0.0
                    with open(tmp_path, "wb") as out:
                        while True:
                            self.check_cancelled()
                            if time.monotonic() > deadline:
                                raise AgentError("DOWNLOAD_TIMEOUT", f"Download timed out for {destination.name}")
                            chunk = resp.read(256 * 1024)
                            if not chunk:
                                break
                            received += len(chunk)
                            if received > MAX_MODEL_BYTES:
                                raise AgentError("FILE_TOO_LARGE", "Downloaded file exceeds size limit")
                            h.update(chunk)
                            out.write(chunk)
                            now_t = time.monotonic()
                            if now_t - last_tick >= 0.25:
                                last_tick = now_t
                                prog = min(1.0, received / total) if total > 0 else -1.0
                                self.set_progress(action, target, stage_label, prog)
                digest = h.hexdigest().lower()
                if digest != expected_sha256.lower():
                    raise AgentError("CHECKSUM_MISMATCH", f"SHA256 mismatch: expected {expected_sha256}, got {digest}")
                os.chmod(tmp_path, 0o644)
                os.replace(tmp_path, destination)
                return
            except AgentError as exc:
                if tmp_path.exists():
                    tmp_path.unlink()
                if exc.code == "CANCELLED":
                    raise
                last_err = exc
                last_code = exc.code
                self.log(f"Download attempt failed ({url}): [{exc.code}] {exc}")
            except (TimeoutError, socket.timeout) as exc:
                if tmp_path.exists():
                    tmp_path.unlink()
                last_err = exc
                last_code = "DOWNLOAD_TIMEOUT"
                self.log(f"Download attempt timed out ({url}): {exc}")
            except urllib.error.URLError as exc:
                if tmp_path.exists():
                    tmp_path.unlink()
                last_err = exc
                if isinstance(getattr(exc, "reason", None), (TimeoutError, socket.timeout)):
                    last_code = "DOWNLOAD_TIMEOUT"
                else:
                    last_code = "NETWORK_ERROR"
                self.log(f"Download attempt failed ({url}): {exc}")
            except OSError as exc:
                if tmp_path.exists():
                    tmp_path.unlink()
                last_err = exc
                last_code = "NETWORK_ERROR"
                self.log(f"Download attempt OS error ({url}): {exc}")
        raise AgentError(last_code, f"Download failed for {destination.name}: {last_err}")

    def ensure_onnxruntime_sdk(self, build_dir, action):
        if platform.machine() != "x86_64":
            inc, lib = find_non_x64_onnxruntime()
            if not inc or not lib:
                raise RuntimeError("Missing system onnxruntime development package")
            return inc, lib, None
        deps_dir = build_dir / "deps"
        ort_root = deps_dir / f"onnxruntime-linux-x64-{ORT_VERSION}"
        archive = deps_dir / f"onnxruntime-linux-x64-{ORT_VERSION}.tgz"
        if (ort_root / "include/onnxruntime_cxx_api.h").is_file() and (ort_root / "lib/libonnxruntime.so").is_file():
            return str(ort_root / "include"), str(ort_root / "lib/libonnxruntime.so"), ort_root
        deps_dir.mkdir(parents=True, exist_ok=True)
        ort_url = os.environ.get("KOS_AI_ORT_URL") or ORT_URL
        if not archive.is_file() or sha256_file(archive) != ORT_SHA256:
            self.set_progress(action, "engine", "Downloading ONNX Runtime SDK", 0.0)
            self.download_file([ort_url], archive, ORT_SHA256, action, "engine", "Downloading ONNX Runtime SDK")
        self.set_progress(action, "engine", "Extracting ONNX Runtime SDK", -1.0)
        with tarfile.open(archive, "r:gz") as tf:
            if sys.version_info >= (3, 12):
                tf.extractall(deps_dir, filter="data")
            else:
                validate_tar_members(tf, deps_dir)
                tf.extractall(deps_dir)
        if not (ort_root / "include/onnxruntime_cxx_api.h").is_file() or not (ort_root / "lib/libonnxruntime.so").is_file():
            raise RuntimeError("ONNX Runtime SDK archive missing expected files")
        return str(ort_root / "include"), str(ort_root / "lib/libonnxruntime.so"), ort_root

    def run_inspect(self, fetch_remote=False):
        action = "check-updates" if fetch_remote else "inspect"
        fetch_error = ""
        try:
            catalog, url = self.load_catalog(fetch_remote=fetch_remote)
        except Exception as exc:
            fetch_error = str(exc)
            self.log(f"Update check failed: {fetch_error}")
            catalog, url = self.load_catalog(fetch_remote=False)

        self.build_snapshot(catalog, url, extra={
            "state": "failed" if fetch_error else ("ready" if self.is_worker_installed() else "idle"),
            "action": action,
            "activeTarget": "",
            "stage": "",
            "progress": -1.0,
            "error": fetch_error,
            "errorCode": "CATALOG_FETCH_FAILED" if fetch_error else "",
            "missingDeps": [],
        })
        self.write_status()
        return 1 if fetch_error else 0

    def run_install_engine(self, rebuild=False):
        action = "rebuild-engine" if rebuild else "install-engine"
        self.start_log(action)
        self.status["startedAt"] = now()
        self.status["shellRestartRecommended"] = False
        self.set_progress(action, "engine", "Checking system dependencies", -1.0)
        catalog, url = self.load_catalog(fetch_remote=False)

        missing_req, _ = probe_dependencies()
        if missing_req:
            self.log(f"Blocked: missing required dependencies: {', '.join(missing_req)}")
            self.build_snapshot(catalog, url, extra={
                "state": "blocked",
                "action": action,
                "activeTarget": "engine",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": "Missing required build dependencies: " + ", ".join(missing_req),
                "errorCode": "MISSING_DEPS",
                "missingDeps": missing_req,
            })
            self.write_status()
            return 1

        if not self.source_available():
            self.log("Failed: KOS source root is unavailable")
            self.build_snapshot(catalog, url, extra={
                "state": "failed",
                "action": action,
                "activeTarget": "engine",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": "KOS source directory is missing or incomplete",
                "errorCode": "MISSING_SOURCE",
            })
            self.write_status()
            return 1

        standalone_src = self.source_root / "services/ai/standalone"
        build_dir = self.source_root / "build-ai"
        try:
            ort_inc, ort_lib, ort_root = self.ensure_onnxruntime_sdk(build_dir, action)
            self.set_progress(action, "engine", "Configuring AI engine", -1.0)
            cmake_args = [
                "cmake",
                "-S", str(standalone_src),
                "-B", str(build_dir),
                "-DCMAKE_BUILD_TYPE=Release",
                f"-DONNXRUNTIME_INCLUDE_DIR={ort_inc}",
                f"-DONNXRUNTIME_LIBRARY={ort_lib}",
            ]
            if shutil.which("ninja"):
                cmake_args[3:3] = ["-G", "Ninja"]
            res = self.run_cancellable_cmd(cmake_args, timeout=300)
            self.log(res.stdout + res.stderr)
            if res.returncode != 0:
                raise AgentError("ENGINE_BUILD_FAILED", f"CMake configure failed: {(res.stderr or res.stdout).strip()[-300:]}")

            self.set_progress(action, "engine", "Building AI engine", -1.0)
            res = self.run_cancellable_cmd(["cmake", "--build", str(build_dir), "--parallel"], timeout=1800)
            self.log(res.stdout + res.stderr)
            if res.returncode != 0:
                raise AgentError("ENGINE_BUILD_FAILED", f"Build failed: {(res.stderr or res.stdout).strip()[-300:]}")

            self.set_progress(action, "engine", "Installing AI engine", -1.0)
            built_worker = build_dir / "bin/kos-ai-worker"
            if not built_worker.is_file():
                raise RuntimeError("Built kos-ai-worker binary not found")
            (self.prefix / "libexec").mkdir(parents=True, exist_ok=True)
            (self.prefix / "lib").mkdir(parents=True, exist_ok=True)
            tmp_worker = self.prefix / "libexec/.kos-ai-worker.new"
            shutil.copy2(built_worker, tmp_worker)
            tmp_worker.chmod(0o755)
            patchelf = shutil.which("patchelf")
            if patchelf:
                run_cmd([patchelf, "--set-rpath", "$ORIGIN/../lib", str(tmp_worker)], timeout=30)
            os.replace(tmp_worker, self.worker_bin())

            if ort_root is not None:
                ort_so = ort_root / "lib" / f"libonnxruntime.so.{ORT_VERSION}"
                if ort_so.is_file():
                    atomic_install_file(ort_so, self.prefix / "lib" / f"libonnxruntime.so.{ORT_VERSION}", 0o755)
                    for link, target in (
                        ("libonnxruntime.so.1", f"libonnxruntime.so.{ORT_VERSION}"),
                        ("libonnxruntime.so", "libonnxruntime.so.1"),
                    ):
                        lp = self.prefix / "lib" / link
                        if lp.is_symlink() or lp.exists():
                            lp.unlink()
                        lp.symlink_to(target)
                prov_so = ort_root / "lib/libonnxruntime_providers_shared.so"
                if prov_so.is_file():
                    atomic_install_file(prov_so, self.prefix / "lib/libonnxruntime_providers_shared.so", 0o755)

            terminate_running_worker(self.worker_bin())

            built_spatial3d = build_dir / "qml/Kos/Spatial3D"
            spatial3d_built_flag = (build_dir / "kos-spatial3d-built").read_text().strip() if (build_dir / "kos-spatial3d-built").is_file() else "OFF"
            had_spatial3d = self.is_spatial3d_installed()
            # DepthWallpaperLayer renders via the 2D layered shader + SpatialForegroundWindow,
            # so installing Kos.Spatial3D does not require restarting the desktop shell.
            restart_hint = False
            if spatial3d_built_flag == "ON" and built_spatial3d.is_dir():
                dest_spatial3d = self.spatial3d_dir()
                dest_spatial3d.parent.mkdir(parents=True, exist_ok=True)
                if dest_spatial3d.exists():
                    shutil.rmtree(dest_spatial3d)
                shutil.copytree(built_spatial3d, dest_spatial3d)
            elif had_spatial3d:
                shutil.rmtree(self.spatial3d_dir())

            installed = self.read_installed()
            installed["engine"] = {
                "installed": True,
                "sourceCommit": self.source_commit(),
                "qtVersion": probe_qt_version(),
                "engineApiVersion": ENGINE_API_VERSION,
                "hasSpatial3D": self.is_spatial3d_installed(),
                "installedAt": now(),
            }
            self.write_installed(installed)

            self.build_snapshot(catalog, url, extra={
                "pid": 0,
                "state": "ready",
                "action": action,
                "activeTarget": "",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": "",
                "errorCode": "",
                "shellRestartRecommended": restart_hint,
            })
            self.write_status()
            self.log("AI engine install finished successfully")
            return 0
        except AgentError as exc:
            cancelled = exc.code == "CANCELLED"
            self.log(f"Engine install {'cancelled' if cancelled else 'failed'}: [{exc.code}] {exc}")
            self.build_snapshot(catalog, url, extra={
                "pid": 0,
                "state": "idle" if cancelled else "failed",
                "action": action,
                "activeTarget": "engine",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": exc.code,
            })
            self.write_status()
            return 1
        except Exception as exc:
            self.log(f"Engine install failed: {exc}")
            self.build_snapshot(catalog, url, extra={
                "pid": 0,
                "state": "failed",
                "action": action,
                "activeTarget": "engine",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": "ENGINE_BUILD_FAILED",
            })
            self.write_status()
            return 1

    def run_uninstall_engine(self, purge_models=False):
        action = "uninstall-engine"
        self.start_log(action)
        self.status["startedAt"] = now()
        self.set_progress(action, "engine", "Removing AI engine", -1.0)
        catalog, url = self.load_catalog(fetch_remote=False)
        try:
            terminate_running_worker(self.worker_bin())
            for p in (
                self.worker_bin(),
                self.prefix / "lib/libonnxruntime.so",
                self.prefix / "lib/libonnxruntime.so.1",
                self.prefix / f"lib/libonnxruntime.so.{ORT_VERSION}",
                self.prefix / "lib/libonnxruntime_providers_shared.so",
            ):
                if p.is_symlink() or p.exists():
                    p.unlink()
            if self.spatial3d_dir().exists():
                shutil.rmtree(self.spatial3d_dir())
            if self.source_root and (self.source_root / "build-ai").exists():
                shutil.rmtree(self.source_root / "build-ai")
            wallpapers_cache = self.liquid_cache / "wallpapers"
            if wallpapers_cache.exists():
                shutil.rmtree(wallpapers_cache)

            installed = self.read_installed()
            installed["engine"] = {}
            if purge_models:
                if self.models_dir.exists():
                    shutil.rmtree(self.models_dir)
                if self.models_manifest_path.exists():
                    self.models_manifest_path.unlink()
                installed["services"] = {}
            self.write_installed(installed)

            self.build_snapshot(catalog, url, extra={
                "state": "idle",
                "action": action,
                "activeTarget": "",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": "",
                "errorCode": "",
                "shellRestartRecommended": False,
            })
            self.write_status()
            self.log(f"AI engine uninstalled (purge_models={purge_models})")
            return 0
        except Exception as exc:
            self.log(f"Engine uninstall failed: {exc}")
            self.build_snapshot(catalog, url, extra={
                "state": "failed",
                "action": action,
                "activeTarget": "engine",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": "UNINSTALL_FAILED",
            })
            self.write_status()
            return 1

    def find_service(self, catalog, service_id):
        for s in catalog.get("services") or []:
            if isinstance(s, dict) and s.get("id") == service_id:
                return s
        return None

    def run_install_service(self, service_id, updating=False):
        action = "update-service" if updating else "install-service"
        self.start_log(f"{action}:{service_id}")
        self.status["startedAt"] = now()
        self.set_progress(action, service_id, "Preparing AI service", -1.0)
        catalog, url = self.load_catalog(fetch_remote=False)
        entry = self.find_service(catalog, service_id)
        if not entry:
            self.build_snapshot(catalog, url, extra={
                "state": "failed",
                "action": action,
                "activeTarget": service_id,
                "finishedAt": now(),
                "error": f"Unknown AI service: {service_id}",
                "errorCode": "UNKNOWN_SERVICE",
            })
            self.write_status()
            return 1
        if not self.is_worker_installed():
            self.build_snapshot(catalog, url, extra={
                "state": "blocked",
                "action": action,
                "activeTarget": service_id,
                "finishedAt": now(),
                "error": "Install On-device AI Engine before installing AI services",
                "errorCode": "ENGINE_REQUIRED",
            })
            self.write_status()
            return 1
        installed = self.read_installed()
        installed_api = int(installed["engine"].get("engineApiVersion") or ENGINE_API_VERSION)
        min_api = int(entry.get("minEngineApi") or 1)
        if installed_api < min_api:
            self.build_snapshot(catalog, url, extra={
                "state": "blocked",
                "action": action,
                "activeTarget": service_id,
                "finishedAt": now(),
                "error": "Update On-device AI Engine to satisfy this service version",
                "errorCode": "ENGINE_UPGRADE_REQUIRED",
            })
            self.write_status()
            return 1

        try:
            files = entry.get("files") or []
            for idx, f in enumerate(files):
                name = str(f.get("name") or "").strip()
                sha = str(f.get("sha256") or "").strip().lower()
                if not name or not is_valid_sha256(sha):
                    raise RuntimeError(f"Invalid manifest entry for {name or service_id}")
                target = self.safe_model_path(name)
                if target.is_file() and sha256_file(target) == sha:
                    continue
                urls = [str(f.get("url") or "").strip()] + [
                    str(m).strip() for m in (f.get("mirrors") or []) if str(m).strip()
                ]
                stage_label = f"Downloading model ({idx + 1}/{len(files)})"
                self.set_progress(action, service_id, stage_label, 0.0)
                self.download_file(urls, target, sha, action, service_id, stage_label)

            installed["services"][service_id] = {
                "version": str(entry.get("version") or "1.0.0"),
                "files": files,
                "installedAt": now(),
            }
            self.write_installed(installed)
            self.rebuild_models_manifest(installed)

            referenced_models = set()
            for svc in installed["services"].values():
                if isinstance(svc, dict):
                    for mf in svc.get("files") or []:
                        if isinstance(mf, dict) and mf.get("name"):
                            referenced_models.add(str(mf["name"]).strip())
            for legacy_name in ("isnet-general-use.onnx",):
                if legacy_name not in referenced_models:
                    legacy_path = self.models_dir / legacy_name
                    if legacy_path.is_file():
                        try:
                            legacy_path.unlink()
                            self.log(f"Removed orphaned legacy model {legacy_name}")
                        except OSError as exc:
                            self.log(f"Warning: failed to remove legacy model {legacy_name}: {exc}")

            self.build_snapshot(catalog, url, extra={
                "pid": 0,
                "state": "ready",
                "action": action,
                "activeTarget": "",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": "",
                "errorCode": "",
            })
            self.write_status()
            self.log(f"Service {service_id} installed/updated successfully")
            return 0
        except AgentError as exc:
            cancelled = exc.code == "CANCELLED"
            self.log(f"Service {service_id} {'cancelled' if cancelled else 'failed'}: [{exc.code}] {exc}")
            self.build_snapshot(catalog, url, extra={
                "pid": 0,
                "state": ("ready" if self.is_worker_installed() else "idle") if cancelled else "failed",
                "action": action,
                "activeTarget": service_id,
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": exc.code,
            })
            self.write_status()
            return 1
        except Exception as exc:
            self.log(f"Service {service_id} failed: {exc}")
            self.build_snapshot(catalog, url, extra={
                "pid": 0,
                "state": "failed",
                "action": action,
                "activeTarget": service_id,
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": "SERVICE_INSTALL_FAILED",
            })
            self.write_status()
            return 1

    def run_uninstall_service(self, service_id, purge_models=False):
        action = "uninstall-service"
        self.start_log(f"{action}:{service_id}")
        self.status["startedAt"] = now()
        self.set_progress(action, service_id, "Removing AI service", -1.0)
        catalog, url = self.load_catalog(fetch_remote=False)
        entry = self.find_service(catalog, service_id) or {}
        try:
            sub_dir = self.safe_cache_subdir(entry.get("cacheSubdir"))
            if sub_dir and sub_dir.exists():
                shutil.rmtree(sub_dir)

            installed = self.read_installed()
            removed_rec = installed["services"].pop(service_id, {}) or {}
            referenced = set()
            for svc in installed["services"].values():
                for f in svc.get("files") or []:
                    if f.get("name"):
                        referenced.add(str(f["name"]))
            if purge_models:
                files = entry.get("files") or removed_rec.get("files") or []
                for f in files:
                    name = str(f.get("name") or "").strip()
                    if name and name not in referenced:
                        target = self.safe_model_path(name)
                        if target.exists():
                            target.unlink()

            self.write_installed(installed)
            self.rebuild_models_manifest(installed)

            self.build_snapshot(catalog, url, extra={
                "state": "ready" if self.is_worker_installed() else "idle",
                "action": action,
                "activeTarget": "",
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": "",
                "errorCode": "",
            })
            self.write_status()
            self.log(f"Service {service_id} uninstalled (purge_models={purge_models})")
            return 0
        except AgentError as exc:
            self.log(f"Service uninstall failed: [{exc.code}] {exc}")
            self.build_snapshot(catalog, url, extra={
                "state": "failed",
                "action": action,
                "activeTarget": service_id,
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": exc.code,
            })
            self.write_status()
            return 1
        except Exception as exc:
            self.log(f"Service uninstall failed: {exc}")
            self.build_snapshot(catalog, url, extra={
                "state": "failed",
                "action": action,
                "activeTarget": service_id,
                "stage": "",
                "progress": -1.0,
                "finishedAt": now(),
                "error": str(exc),
                "errorCode": "UNINSTALL_FAILED",
            })
            self.write_status()
            return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--inspect", action="store_true")
    group.add_argument("--check-updates", action="store_true")
    group.add_argument("--install-engine", action="store_true")
    group.add_argument("--rebuild-engine", action="store_true")
    group.add_argument("--uninstall-engine", action="store_true")
    group.add_argument("--install-service", metavar="ID")
    group.add_argument("--update-service", metavar="ID")
    group.add_argument("--uninstall-service", metavar="ID")
    parser.add_argument("--purge-models", action="store_true")
    args = parser.parse_args()

    agent = Agent()
    def handle_signal(signum, frame):
        agent.cancelled = True
        if not agent.writing_atomic:
            raise AgentError("CANCELLED", "Operation cancelled")

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)
    lock_fd = os.open(str(agent.lock_path), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 3

    try:
        if args.inspect:
            return agent.run_inspect(fetch_remote=False)
        if args.check_updates:
            return agent.run_inspect(fetch_remote=True)
        if args.install_engine:
            return agent.run_install_engine(rebuild=False)
        if args.rebuild_engine:
            return agent.run_install_engine(rebuild=True)
        if args.uninstall_engine:
            return agent.run_uninstall_engine(purge_models=args.purge_models)
        if args.install_service:
            return agent.run_install_service(args.install_service, updating=False)
        if args.update_service:
            return agent.run_install_service(args.update_service, updating=True)
        if args.uninstall_service:
            return agent.run_uninstall_service(args.uninstall_service, purge_models=args.purge_models)
        return 1
    finally:
        os.close(lock_fd)


if __name__ == "__main__":
    sys.exit(main())
