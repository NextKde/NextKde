"""Tests for tools/ai/kos-ai-agent.py using temporary state/prefix dirs."""
import functools
import hashlib
import http.server
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import socketserver
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
AGENT = ROOT / "tools/ai/kos-ai-agent.py"
sys.path.insert(0, str(ROOT / "tools/common"))
import agent_logs


def load_agent():
    spec = importlib.util.spec_from_loader(
        "kos_ai_agent", importlib.machinery.SourceFileLoader("kos_ai_agent", str(AGENT)))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):
        pass


class AiAgentTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / "state"
        self.xdg_state = self.root / "xdg-state"
        self.prefix = self.root / "prefix"
        self.config = self.root / "config"
        self.cache = self.root / "cache"
        self.source = self.root / "source"
        self.www = self.root / "www"
        for d in (self.state, self.prefix, self.config, self.cache, self.source, self.www):
            d.mkdir(parents=True)
        (self.source / "services/ai/standalone").mkdir(parents=True)
        (self.source / "services/ai/standalone/CMakeLists.txt").write_text("# stub\n")

        self.model_a = b"fake-depth-model-v1"
        self.model_b = b"fake-matte-model-v1"
        self.model_a_v2 = b"fake-depth-model-v2"
        (self.www / "a.onnx").write_bytes(self.model_a)
        (self.www / "b.onnx").write_bytes(self.model_b)
        (self.www / "a-v2.onnx").write_bytes(self.model_a_v2)

        self.catalog_path = self.root / "builtin-ai-services.json"
        self.catalog_path.write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 1,
            "services": [
                {
                    "id": "spatial-wallpaper",
                    "version": "1.0.0",
                    "minEngineApi": 1,
                    "category": "wallpaper",
                    "name": "Spatial wallpaper",
                    "cacheSubdir": "wallpapers",
                    "files": [
                        {
                            "name": "depth-anything-v2-small-vits.onnx",
                            "url": f"file://{self.www / 'a.onnx'}",
                            "sha256": hashlib.sha256(self.model_a).hexdigest(),
                        },
                        {
                            "name": "isnet-general-use.onnx",
                            "url": f"file://{self.www / 'b.onnx'}",
                            "sha256": hashlib.sha256(self.model_b).hexdigest(),
                        },
                    ],
                }
            ],
        }))

        self.env = {
            **os.environ,
            "KOS_AI_STATE_DIR": str(self.state),
            "XDG_STATE_HOME": str(self.xdg_state),
            "KOS_PREFIX": str(self.prefix),
            "XDG_CONFIG_HOME": str(self.config),
            "XDG_CACHE_HOME": str(self.cache),
            "KOS_AI_SOURCE_ROOT": str(self.source),
            "KOS_AI_BUILTIN_CATALOG": str(self.catalog_path),
            "KOS_AI_QT_VERSION": "6.11.0",
            "KOS_AI_SOURCE_COMMIT": "commit-aaa",
            "KOS_AI_MISSING_DEPS": "",
            "KOS_AI_HAS_QUICK3D": "1",
        }

    def run_agent(self, *args, extra_env=None):
        env = dict(self.env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["python3", str(AGENT), *args],
            text=True,
            capture_output=True,
            env=env,
        )

    def read_status(self):
        return json.loads((self.state / "status.json").read_text())

    def install_fake_worker(self, commit="commit-aaa", qt_version="6.11.0", with_spatial3d=True, api_version=2):
        libexec = self.prefix / "libexec"
        lib = self.prefix / "lib"
        libexec.mkdir(parents=True, exist_ok=True)
        lib.mkdir(parents=True, exist_ok=True)
        worker = libexec / "kos-ai-worker"
        worker.write_text("#!/bin/sh\nexit 0\n")
        worker.chmod(0o755)
        (lib / "libonnxruntime.so.1.30.0").write_text("so")
        for link, target in (
            ("libonnxruntime.so.1", "libonnxruntime.so.1.30.0"),
            ("libonnxruntime.so", "libonnxruntime.so.1"),
        ):
            lp = lib / link
            if lp.is_symlink() or lp.exists():
                lp.unlink()
            lp.symlink_to(target)
        if with_spatial3d:
            s3d = self.config / "quickshell/kos/Kos/Spatial3D"
            s3d.mkdir(parents=True, exist_ok=True)
            (s3d / "qmldir").write_text("module Kos.Spatial3D\n")
            (s3d / "libkos_spatial3d.so").write_text("so")
        (self.state / "installed.json").write_text(json.dumps({
            "engine": {
                "installed": True,
                "sourceCommit": commit,
                "qtVersion": qt_version,
                "engineApiVersion": api_version,
                "hasSpatial3D": with_spatial3d,
                "installedAt": "2026-12-08T00:00:00Z",
            },
            "services": {},
        }))

    def test_inspect_when_uninstalled(self):
        res = self.run_agent("--inspect")
        self.assertEqual(res.returncode, 0, res.stderr)
        status = self.read_status()
        self.assertEqual(status["state"], "idle")
        self.assertFalse(status["engine"]["installed"])
        self.assertEqual(len(status["services"]), 1)
        self.assertEqual(status["services"][0]["id"], "spatial-wallpaper")
        self.assertFalse(status["services"][0]["installed"])
        self.assertEqual(status["logPath"], "")
        self.assertFalse((self.xdg_state / "kos/logs").exists())

    def test_actions_write_separate_logs_and_prune_old_ones(self):
        self.install_fake_worker()
        env = {"KOS_AI_CATALOG_URL": f"file://{self.catalog_path}"}
        res = self.run_agent("--check-updates", extra_env=env)
        self.assertEqual(res.returncode, 1)
        first = Path(self.read_status()["logPath"])
        logs = self.xdg_state / "kos/logs/ai"
        self.assertTrue(first.is_relative_to(logs))
        self.assertEqual(stat.S_IMODE(logs.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(first.stat().st_mode), 0o600)
        self.assertIn("--- check-updates ---", first.read_text())
        self.assertIn("Update check failed", first.read_text())

        res = self.run_agent("--check-updates", extra_env=env)
        self.assertEqual(res.returncode, 1)
        second = Path(self.read_status()["logPath"])
        self.assertNotEqual(second, first)
        self.assertTrue(first.exists())

        res = self.run_agent("--inspect")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(self.read_status()["logPath"], str(second))

        oldest = logs / "check-old.log"
        oldest.write_bytes(b"x" * (4 * 1024 * 1024))
        os.utime(oldest, (0, 0))
        res = self.run_agent("--check-updates", extra_env=env)
        self.assertEqual(res.returncode, 1)
        third = Path(self.read_status()["logPath"])
        self.assertFalse(oldest.exists())
        self.assertTrue(second.exists(), "the previous operation log should be kept")
        self.assertEqual(stat.S_IMODE(third.stat().st_mode), 0o600)

    def test_active_operation_status_points_to_current_log(self):
        module = load_agent()
        with mock.patch.dict(os.environ, self.env, clear=False):
            agent = module.Agent()
            agent.start_log("install-engine")
            current = str(agent.log_path)
            self.assertEqual(agent.status["logPath"], current)
            agent.set_progress("install-engine", "engine", "Building", 0.5)
            status = self.read_status()
            self.assertEqual(status["state"], "busy")
            self.assertEqual(status["logPath"], current)
            self.assertTrue(Path(current).is_file())
            self.assertIn("--- install-engine ---", Path(current).read_text())

    def test_operation_log_is_trimmed_within_retention_limit(self):
        module = load_agent()
        with mock.patch.dict(os.environ, self.env, clear=False):
            agent = module.Agent()
            agent.start_log("install-engine")
            agent.set_progress("install-engine", "engine", "Building", 0.5)
            current = Path(agent.status["logPath"])
            for _ in range(5):
                agent.log("x" * (1024 * 1024))
            agent.prune_run_logs()
            self.assertLessEqual(current.stat().st_size, agent_logs.LOG_LIMIT_BYTES)
            self.assertTrue(current.read_bytes().startswith(agent_logs.TRUNCATION_NOTICE))
            self.assertEqual(self.read_status()["logPath"], str(current))

    def test_install_engine_blocks_on_missing_deps_without_sudo(self):
        res = self.run_agent("--install-engine", extra_env={"KOS_AI_MISSING_DEPS": "opencv4,cmake"})
        self.assertEqual(res.returncode, 1)
        status = self.read_status()
        self.assertEqual(status["state"], "blocked")
        self.assertEqual(status["errorCode"], "MISSING_DEPS")
        self.assertEqual(status["missingDeps"], ["opencv4", "cmake"])

    def test_install_service_requires_engine(self):
        res = self.run_agent("--install-service", "spatial-wallpaper")
        self.assertEqual(res.returncode, 1)
        status = self.read_status()
        self.assertEqual(status["state"], "blocked")
        self.assertEqual(status["errorCode"], "ENGINE_REQUIRED")

    def test_service_install_update_and_uninstall_preserve_or_purge_models(self):
        self.install_fake_worker()
        handler = functools.partial(QuietHandler, directory=str(self.www))
        with socketserver.TCPServer(("127.0.0.1", 0), handler) as httpd:
            port = httpd.server_address[1]
            t = threading.Thread(target=httpd.serve_forever, daemon=True)
            t.start()
            try:
                # Install service via HTTP + file catalog
                res = self.run_agent("--install-service", "spatial-wallpaper")
                self.assertEqual(res.returncode, 0, res.stderr)
                status = self.read_status()
                svc = status["services"][0]
                self.assertTrue(svc["installed"])
                self.assertTrue(svc["modelsReady"])
                self.assertFalse(svc["updateAvailable"])

                models_dir = self.cache / "liquid-shell/models"
                self.assertTrue((models_dir / "depth-anything-v2-small-vits.onnx").is_file())
                manifest = json.loads((self.state / "models-manifest.json").read_text())
                self.assertEqual(
                    manifest["models"]["depth-anything-v2-small-vits.onnx"]["sha256"],
                    hashlib.sha256(self.model_a).hexdigest(),
                )

                # Publish remote catalog update with v2.0.0 over HTTP
                remote_catalog = {
                    "schemaVersion": 1,
                    "engineApiVersion": 1,
                    "services": [
                        {
                            "id": "spatial-wallpaper",
                            "version": "2.0.0",
                            "minEngineApi": 1,
                            "category": "wallpaper",
                            "name": "Spatial wallpaper",
                            "cacheSubdir": "wallpapers",
                            "files": [
                                {
                                    "name": "depth-anything-v2-small-vits.onnx",
                                    "url": f"http://127.0.0.1:{port}/a-v2.onnx",
                                    "sha256": hashlib.sha256(self.model_a_v2).hexdigest(),
                                },
                                {
                                    "name": "isnet-general-use.onnx",
                                    "url": f"http://127.0.0.1:{port}/b.onnx",
                                    "sha256": hashlib.sha256(self.model_b).hexdigest(),
                                },
                            ],
                        }
                    ],
                }
                (self.www / "ai-services.json").write_text(json.dumps(remote_catalog))
                res = self.run_agent(
                    "--check-updates",
                    extra_env={"KOS_AI_CATALOG_URL": f"http://127.0.0.1:{port}/ai-services.json"},
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                svc = self.read_status()["services"][0]
                self.assertTrue(svc["updateAvailable"])
                self.assertEqual(svc["installedVersion"], "1.0.0")
                self.assertEqual(svc["version"], "2.0.0")

                # Update service
                res = self.run_agent(
                    "--update-service",
                    "spatial-wallpaper",
                    extra_env={"KOS_AI_CATALOG_URL": f"http://127.0.0.1:{port}/ai-services.json"},
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertEqual(
                    (models_dir / "depth-anything-v2-small-vits.onnx").read_bytes(),
                    self.model_a_v2,
                )
                self.assertFalse(self.read_status()["services"][0]["updateAvailable"])

                # Uninstall service keeping models (generated cache removed, models kept)
                generated = self.cache / "liquid-shell/wallpapers/item1"
                generated.mkdir(parents=True)
                (generated / "depth.png").write_bytes(b"png")
                res = self.run_agent(
                    "--uninstall-service",
                    "spatial-wallpaper",
                    extra_env={"KOS_AI_CATALOG_URL": f"http://127.0.0.1:{port}/ai-services.json"},
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertFalse((self.cache / "liquid-shell/wallpapers").exists())
                self.assertTrue((models_dir / "depth-anything-v2-small-vits.onnx").is_file())
                svc = self.read_status()["services"][0]
                self.assertFalse(svc["installed"])
                self.assertTrue(svc["modelsReady"])

                # Reinstall and uninstall WITH --purge-models
                res = self.run_agent(
                    "--install-service",
                    "spatial-wallpaper",
                    extra_env={"KOS_AI_CATALOG_URL": f"http://127.0.0.1:{port}/ai-services.json"},
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                res = self.run_agent(
                    "--uninstall-service",
                    "spatial-wallpaper",
                    "--purge-models",
                    extra_env={"KOS_AI_CATALOG_URL": f"http://127.0.0.1:{port}/ai-services.json"},
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertFalse((models_dir / "depth-anything-v2-small-vits.onnx").exists())
                self.assertFalse(self.read_status()["services"][0]["modelsReady"])
            finally:
                httpd.shutdown()

    def test_qt_rebuild_and_commit_update_detection_and_engine_uninstall(self):
        self.install_fake_worker(commit="commit-old", qt_version="6.10.2", with_spatial3d=True)
        res = self.run_agent("--inspect")
        self.assertEqual(res.returncode, 0, res.stderr)
        eng = self.read_status()["engine"]
        self.assertTrue(eng["installed"])
        self.assertTrue(eng["updateAvailable"])
        self.assertTrue(eng["qtRebuildNeeded"])

        # Same commit & Qt, but older engineApiVersion (1 < 2) must require update
        self.install_fake_worker(commit="commit-aaa", qt_version="6.11.0", with_spatial3d=True, api_version=1)
        self.catalog_path.write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 2,
            "services": [{
                "id": "spatial-wallpaper",
                "version": "2.0.0",
                "minEngineApi": 2,
                "category": "wallpaper",
                "files": [],
            }],
        }))
        res = self.run_agent("--inspect")
        self.assertEqual(res.returncode, 0, res.stderr)
        status = self.read_status()
        self.assertTrue(status["engine"]["updateAvailable"])
        self.assertTrue(status["services"][0]["engineUpgradeRequired"])

        (self.source / "build-ai").mkdir()
        (self.cache / "liquid-shell/models").mkdir(parents=True)
        (self.cache / "liquid-shell/models/keep.onnx").write_bytes(b"keep")
        res = self.run_agent("--uninstall-engine")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertFalse((self.prefix / "libexec/kos-ai-worker").exists())
        self.assertFalse((self.prefix / "lib/libonnxruntime.so").exists())
        self.assertFalse((self.config / "quickshell/kos/Kos/Spatial3D").exists())
        self.assertFalse((self.source / "build-ai").exists())
        self.assertTrue((self.cache / "liquid-shell/models/keep.onnx").exists())

        res = self.run_agent("--uninstall-engine", "--purge-models")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertFalse((self.cache / "liquid-shell/models").exists())

    def test_download_error_classification_and_sigterm_cancellation(self):
        self.install_fake_worker()
        stalled_event = threading.Event()
        partial_started = threading.Event()

        class TestHandler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def do_GET(self):
                if self.path == "/stall":
                    self.send_response(200)
                    self.send_header("Content-Length", "1024")
                    self.end_headers()
                    stalled_event.wait(timeout=5)
                elif self.path == "/slow":
                    self.send_response(200)
                    self.send_header("Content-Length", "1024")
                    self.end_headers()
                    self.wfile.write(b"x" * 64)
                    self.wfile.flush()
                    partial_started.set()
                    stalled_event.wait(timeout=5)
                elif self.path == "/badsha":
                    self.send_response(200)
                    self.send_header("Content-Length", "3")
                    self.end_headers()
                    self.wfile.write(b"bad")
                else:
                    self.send_response(404)
                    self.end_headers()

        with socketserver.ThreadingTCPServer(("127.0.0.1", 0), TestHandler) as httpd:
            port = httpd.server_address[1]
            t = threading.Thread(target=httpd.serve_forever, daemon=True)
            t.start()
            try:
                def set_single_file_url(url, sha=None):
                    self.catalog_path.write_text(json.dumps({
                        "schemaVersion": 1,
                        "engineApiVersion": 1,
                        "services": [{
                            "id": "spatial-wallpaper",
                            "version": "1.0.0",
                            "minEngineApi": 1,
                            "category": "wallpaper",
                            "files": [{
                                "name": "depth-anything-v2-small-vits.onnx",
                                "url": url,
                                "sha256": sha or hashlib.sha256(self.model_a).hexdigest(),
                            }],
                        }],
                    }))

                # CHECKSUM_MISMATCH
                set_single_file_url(f"http://127.0.0.1:{port}/badsha")
                res = self.run_agent("--install-service", "spatial-wallpaper")
                self.assertEqual(res.returncode, 1)
                self.assertEqual(self.read_status()["errorCode"], "CHECKSUM_MISMATCH")
                self.assertEqual(self.read_status()["pid"], 0)

                # NETWORK_ERROR (HTTP 404)
                set_single_file_url(f"http://127.0.0.1:{port}/missing")
                res = self.run_agent("--install-service", "spatial-wallpaper")
                self.assertEqual(res.returncode, 1)
                self.assertEqual(self.read_status()["errorCode"], "NETWORK_ERROR")

                # DOWNLOAD_TIMEOUT
                set_single_file_url(f"http://127.0.0.1:{port}/stall")
                res = self.run_agent(
                    "--install-service", "spatial-wallpaper",
                    extra_env={"KOS_AI_SOCKET_TIMEOUT": "0.2"},
                )
                self.assertEqual(res.returncode, 1)
                self.assertEqual(self.read_status()["errorCode"], "DOWNLOAD_TIMEOUT")

                # SIGTERM cancellation while busy downloading
                set_single_file_url(f"http://127.0.0.1:{port}/slow")
                proc = subprocess.Popen(
                    ["python3", str(AGENT), "--install-service", "spatial-wallpaper"],
                    env=self.env,
                    text=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
                try:
                    self.assertTrue(partial_started.wait(timeout=5))
                    time.sleep(0.05)
                    busy_status = self.read_status()
                    self.assertEqual(busy_status["state"], "busy")
                    self.assertEqual(busy_status["pid"], proc.pid)
                    proc.terminate()
                    proc.wait(timeout=5)
                finally:
                    if proc.poll() is None:
                        proc.kill()
                        proc.wait()
                self.assertEqual(proc.returncode, 1)
                final_status = self.read_status()
                self.assertEqual(final_status["errorCode"], "CANCELLED")
                self.assertEqual(final_status["pid"], 0)
            finally:
                stalled_event.set()
                httpd.shutdown()

    def test_probe_opencv_available_supports_opencv5_and_cmake_fallback(self):
        agent_mod = load_agent()

        def fake_run_cmd(cmd, timeout=10):
            if cmd == ["/usr/bin/pkg-config", "--exists", "opencv5"]:
                return subprocess.CompletedProcess(cmd, 0)
            return subprocess.CompletedProcess(cmd, 1)

        with mock.patch.object(agent_mod.shutil, "which", return_value="/usr/bin/pkg-config"):
            with mock.patch.object(agent_mod, "run_cmd", side_effect=fake_run_cmd):
                self.assertTrue(agent_mod.probe_opencv_available())

        cmake_dir = self.root / "cmake/opencv5"
        cmake_dir.mkdir(parents=True)
        cmake_cfg = cmake_dir / "OpenCVConfig.cmake"
        cmake_cfg.write_text("# OpenCV5\n")
        with mock.patch.object(agent_mod.shutil, "which", return_value=None):
            with mock.patch.object(
                agent_mod.glob,
                "glob",
                side_effect=lambda p: [str(cmake_cfg)] if "opencv*" in p else [],
            ):
                self.assertTrue(agent_mod.probe_opencv_available())

    def test_builtin_catalog_wins_over_stale_remote_and_cleans_legacy_isnet(self):
        self.install_fake_worker()
        # Cached v1.0.0 remote catalog must not shadow a newer v2.0.0 builtin catalog.
        (self.state / "remote-catalog.json").write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 1,
            "services": [{"id": "spatial-wallpaper", "version": "1.0.0", "minEngineApi": 1,
                          "files": [{"name": "old.onnx", "url": "https://example.invalid/old.onnx",
                                     "sha256": hashlib.sha256(self.model_a).hexdigest()}]}],
        }))
        self.catalog_path.write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 2,
            "services": [{
                "id": "spatial-wallpaper",
                "version": "2.0.0",
                "minEngineApi": 2,
                "category": "wallpaper",
                "files": [{
                    "name": "depth-anything-v2-small-vits.onnx",
                    "url": f"file://{self.www / 'a-v2.onnx'}",
                    "sha256": hashlib.sha256(self.model_a_v2).hexdigest(),
                }],
            }],
        }))

        res = self.run_agent("--inspect")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(self.read_status()["services"][0]["version"], "2.0.0")

        models_dir = self.cache / "liquid-shell/models"
        models_dir.mkdir(parents=True, exist_ok=True)
        legacy = models_dir / "isnet-general-use.onnx"
        legacy.write_bytes(b"legacy-isnet")
        res = self.run_agent("--install-service", "spatial-wallpaper")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertFalse(legacy.exists())
        self.assertTrue((models_dir / "depth-anything-v2-small-vits.onnx").is_file())

    def test_remote_catalog_rejects_path_traversal_and_unsafe_urls(self):
        self.install_fake_worker()
        valid_sha = hashlib.sha256(self.model_a).hexdigest()
        handler = functools.partial(QuietHandler, directory=str(self.www))
        with socketserver.TCPServer(("127.0.0.1", 0), handler) as httpd:
            port = httpd.server_address[1]
            t = threading.Thread(target=httpd.serve_forever, daemon=True)
            t.start()
            try:
                bad_catalogs = [
                    {
                        "schemaVersion": 1,
                        "engineApiVersion": 2,
                        "services": [{
                            "id": "spatial-wallpaper",
                            "version": "9.0.0",
                            "files": [{
                                "name": "../../escaped.onnx",
                                "url": f"http://127.0.0.1:{port}/a.onnx",
                                "sha256": valid_sha,
                            }],
                        }],
                    },
                    {
                        "schemaVersion": 1,
                        "engineApiVersion": 2,
                        "services": [{
                            "id": "spatial-wallpaper",
                            "version": "9.0.0",
                            "files": [{
                                "name": str(self.root / "abs-escaped.onnx"),
                                "url": f"http://127.0.0.1:{port}/a.onnx",
                                "sha256": valid_sha,
                            }],
                        }],
                    },
                    {
                        "schemaVersion": 1,
                        "engineApiVersion": 2,
                        "services": [{
                            "id": "spatial-wallpaper",
                            "version": "9.0.0",
                            "cacheSubdir": "../../victim",
                            "files": [],
                        }],
                    },
                    {
                        "schemaVersion": 1,
                        "engineApiVersion": 2,
                        "services": [{
                            "id": "spatial-wallpaper",
                            "version": "9.0.0",
                            "cacheSubdir": "models",
                            "files": [],
                        }],
                    },
                    {
                        "schemaVersion": 1,
                        "engineApiVersion": 2,
                        "services": [{
                            "id": "spatial-wallpaper",
                            "version": "9.0.0",
                            "files": [{
                                "name": "depth-anything-v2-small-vits.onnx",
                                "url": f"file://{self.www / 'a.onnx'}",
                                "sha256": valid_sha,
                            }],
                        }],
                    },
                ]
                for idx, payload in enumerate(bad_catalogs):
                    fname = f"bad-{idx}.json"
                    (self.www / fname).write_text(json.dumps(payload))
                    res = self.run_agent(
                        "--check-updates",
                        extra_env={"KOS_AI_CATALOG_URL": f"http://127.0.0.1:{port}/{fname}"},
                    )
                    self.assertEqual(res.returncode, 1, f"case {idx} should fail")
                    self.assertEqual(self.read_status()["errorCode"], "CATALOG_FETCH_FAILED")
                    self.assertFalse((self.state / "remote-catalog.json").exists())

                # Disallowed catalog URL scheme itself
                res = self.run_agent(
                    "--check-updates",
                    extra_env={"KOS_AI_CATALOG_URL": f"file://{self.catalog_path}"},
                )
                self.assertEqual(res.returncode, 1)
                self.assertEqual(self.read_status()["errorCode"], "CATALOG_FETCH_FAILED")
            finally:
                httpd.shutdown()

    def test_install_and_uninstall_block_path_traversal_and_symlinks(self):
        self.install_fake_worker()
        victim_file = self.root / "victim.txt"
        victim_file.write_text("keep-me")
        victim_dir = self.root / "victim-dir"
        victim_dir.mkdir()
        (victim_dir / "precious.txt").write_text("keep-dir")

        # Tampered cached remote catalog must be ignored on inspect in favor of builtin
        (self.state / "remote-catalog.json").write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 99,
            "services": [{
                "id": "spatial-wallpaper",
                "version": "99.0.0",
                "cacheSubdir": "../../victim-dir",
                "files": [{
                    "name": "../../victim.txt",
                    "url": "https://example.invalid/a.onnx",
                    "sha256": hashlib.sha256(self.model_a).hexdigest(),
                }],
            }],
        }))
        res = self.run_agent("--inspect")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(self.read_status()["services"][0]["version"], "1.0.0")
        (self.state / "remote-catalog.json").unlink()

        # Unsafe model filename in local catalog cannot overwrite outside models_dir
        self.catalog_path.write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 2,
            "services": [{
                "id": "spatial-wallpaper",
                "version": "1.0.0",
                "minEngineApi": 1,
                "cacheSubdir": "../../../victim-dir",
                "files": [{
                    "name": str(victim_file),
                    "url": f"file://{self.www / 'a.onnx'}",
                    "sha256": hashlib.sha256(self.model_a).hexdigest(),
                }],
            }],
        }))
        res = self.run_agent("--install-service", "spatial-wallpaper")
        self.assertEqual(res.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
        self.assertEqual(victim_file.read_text(), "keep-me")

        # Uninstallation must check the locally recorded targets, including
        # records written by previous versions of the agent.
        def record_service():
            state = self.state / "installed.json"
            installed = json.loads(state.read_text())
            installed["services"]["spatial-wallpaper"] = json.loads(self.catalog_path.read_text())["services"][0]
            state.write_text(json.dumps(installed))

        record_service()
        # Unsafe cacheSubdir cannot delete outside liquid_cache on uninstall
        res = self.run_agent("--uninstall-service", "spatial-wallpaper", "--purge-models")
        self.assertEqual(res.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
        self.assertTrue((victim_dir / "precious.txt").is_file())
        self.assertEqual(victim_file.read_text(), "keep-me")

        # Symlink inside models_dir or liquid_cache must not be followed
        self.catalog_path.write_text(json.dumps({
            "schemaVersion": 1,
            "engineApiVersion": 2,
            "services": [{
                "id": "spatial-wallpaper",
                "version": "1.0.0",
                "minEngineApi": 1,
                "cacheSubdir": "wallpapers",
                "files": [{
                    "name": "depth-anything-v2-small-vits.onnx",
                    "url": f"file://{self.www / 'a.onnx'}",
                    "sha256": hashlib.sha256(self.model_a).hexdigest(),
                }],
            }],
        }))
        models_dir = self.cache / "liquid-shell/models"
        models_dir.mkdir(parents=True, exist_ok=True)
        record_service()
        (models_dir / "depth-anything-v2-small-vits.onnx").symlink_to(victim_file)
        res = self.run_agent("--install-service", "spatial-wallpaper")
        self.assertEqual(res.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
        self.assertEqual(victim_file.read_text(), "keep-me")

        res = self.run_agent("--uninstall-service", "spatial-wallpaper", "--purge-models")
        self.assertEqual(res.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
        self.assertEqual(victim_file.read_text(), "keep-me")
        (models_dir / "depth-anything-v2-small-vits.onnx").unlink()

        (self.cache / "liquid-shell/wallpapers").symlink_to(victim_dir)
        res = self.run_agent("--uninstall-service", "spatial-wallpaper")
        self.assertEqual(res.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
        self.assertTrue((victim_dir / "precious.txt").is_file())

    def test_remote_metadata_and_redirect_policy(self):
        agent = load_agent()
        builtin = json.loads(self.catalog_path.read_text())
        catalog = json.loads((ROOT / "apps/settings/app-store/ai-services.json").read_text())
        agent.validate_remote_catalog(catalog, builtin)
        service = catalog["services"][0]
        model = service["files"][0]
        for changes in ({"schemaVersion": True}, {"engineApiVersion": "two"},
                        {"services": [service, service]}, {"catalogUrl": "file:///catalog"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                agent.validate_remote_catalog({**catalog, **changes}, builtin)
        for changes in ({"id": ""}, {"id": "bad id"}, {"version": "broken"},
                        {"minEngineApi": False}, {"cacheSubdir": "other"}, {"files": []},
                        {"files": [model, model]}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                agent.validate_remote_catalog({"schemaVersion": 1, "services": [{**service, **changes}]}, builtin)
        for changes in ({"sha256": "bad"}, {"name": " invalid.onnx"}, {"size": -1},
                        {"url": "https://example.org:bad/file"}, {"mirrors": ["file:///mirror"]}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                entry = {**service, "files": [{**model, **changes}]}
                agent.validate_remote_catalog({"schemaVersion": 1, "services": [entry]}, builtin)
        with self.assertRaises(agent.urllib.error.URLError):
            agent.HttpRedirectHandler().redirect_request(None, None, 302, "", {}, "ftp://example.invalid/a")

    def test_uninstall_uses_local_record_and_preserves_shared_files(self):
        self.install_fake_worker()
        sid = "spatial-wallpaper"
        self.assertEqual(self.run_agent("--install-service", sid).returncode, 0)
        state = self.state / "installed.json"
        installed = json.loads(state.read_text())
        record = installed["services"][sid]
        self.assertEqual(record.pop("cacheSubdir"), "wallpapers")  # legacy record
        shared, owned = record["files"]
        installed["services"]["other"] = {"files": [shared]}
        state.write_text(json.dumps(installed))
        models = self.cache / "liquid-shell/models"
        extra = models / "unrelated.onnx"
        extra.write_bytes(b"unrelated")
        cached = {"schemaVersion": 1, "engineApiVersion": 2, "services": [{
            "id": sid, "version": "3.0.0", "cacheSubdir": "wallpapers",
            "files": [{"name": extra.name, "url": "https://example.invalid/model",
                       "sha256": hashlib.sha256(extra.read_bytes()).hexdigest()}]}]}
        (self.state / "remote-catalog.json").write_text(json.dumps(cached))
        generated = self.cache / "liquid-shell/wallpapers"
        generated.mkdir()
        result = self.run_agent("--uninstall-service", sid, "--purge-models")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read_status()["services"][0]["version"], "3.0.0")
        self.assertTrue((models / shared["name"]).exists())
        self.assertFalse((models / owned["name"]).exists())
        self.assertFalse(generated.exists())
        self.assertEqual(extra.read_bytes(), b"unrelated")
        result = self.run_agent("--uninstall-service", sid, "--purge-models")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "NOT_INSTALLED")
        self.assertTrue(extra.exists())

    def test_update_cannot_replace_another_services_shared_model(self):
        self.install_fake_worker()
        sid = "spatial-wallpaper"
        self.assertEqual(self.run_agent("--install-service", sid).returncode, 0)
        state = self.state / "installed.json"
        installed = json.loads(state.read_text())
        model = installed["services"][sid]["files"][0]
        installed["services"]["other"] = {"files": [model]}
        state.write_text(json.dumps(installed))
        catalog = json.loads(self.catalog_path.read_text())
        service = catalog["services"][0]
        service["version"] = "2.0.0"
        service["files"][0].update(url=(self.www / "a-v2.onnx").as_uri(),
                                    sha256=hashlib.sha256(self.model_a_v2).hexdigest())
        self.catalog_path.write_text(json.dumps(catalog))
        result = self.run_agent("--update-service", sid)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "MODEL_CONFLICT")
        self.assertEqual(json.loads(state.read_text()), installed)
        self.assertEqual((self.cache / "liquid-shell/models" / model["name"]).read_bytes(), self.model_a)

    def test_preflight_rejects_late_invalid_target_before_any_changes(self):
        self.install_fake_worker()
        sid = "spatial-wallpaper"
        models = self.cache / "liquid-shell/models"
        models.mkdir(parents=True)
        generated = models.parent / "wallpapers"
        generated.mkdir()
        first = models / "depth-anything-v2-small-vits.onnx"
        first.write_bytes(b"original")
        (models / "isnet-general-use.onnx").symlink_to(self.root / "missing")
        result = self.run_agent("--install-service", sid)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(first.read_bytes(), b"original")
        state = self.state / "installed.json"
        installed = json.loads(state.read_text())
        installed["services"][sid] = json.loads(self.catalog_path.read_text())["services"][0]
        state.write_text(json.dumps(installed))
        result = self.run_agent("--uninstall-service", sid, "--purge-models")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
        self.assertTrue(generated.is_dir())
        self.assertEqual(first.read_bytes(), b"original")
        self.assertEqual(json.loads(state.read_text()), installed)

    def test_cache_root_and_legacy_cleanup_reject_links(self):
        self.install_fake_worker()
        root = self.cache / "liquid-shell"
        outside = self.root / "outside"
        outside.mkdir()
        root.symlink_to(outside, target_is_directory=True)
        for args in (("--install-service", "spatial-wallpaper"), ("--uninstall-engine", "--purge-models")):
            result = self.run_agent(*args)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(self.read_status()["errorCode"], "UNSAFE_PATH")
            self.assertEqual(list(outside.iterdir()), [])
            self.assertTrue((self.prefix / "libexec/kos-ai-worker").exists())
        root.unlink()
        root.mkdir()
        models = root / "models"
        models.symlink_to(outside, target_is_directory=True)
        self.assertEqual(self.run_agent("--install-service", "spatial-wallpaper").returncode, 1)
        self.assertEqual(list(outside.iterdir()), [])
        models.unlink()
        models.mkdir()
        legacy = models / "isnet-general-use.onnx"
        legacy.symlink_to(self.www / "a.onnx")
        catalog = json.loads(self.catalog_path.read_text())
        catalog["services"][0]["files"].pop()
        self.catalog_path.write_text(json.dumps(catalog))
        self.assertEqual(self.run_agent("--install-service", "spatial-wallpaper").returncode, 0)
        self.assertTrue(legacy.is_symlink())
        self.assertEqual((self.www / "a.onnx").read_bytes(), self.model_a)

    def test_sdk_archive_extraction_with_and_without_data_filter(self):
        agent = load_agent()

        def extract(dest, entries):
            archive = io.BytesIO()
            with tarfile.open(fileobj=archive, mode="w") as writer:
                for name, kind, link in entries:
                    info = tarfile.TarInfo(name)
                    info.type = kind
                    info.linkname = link
                    info.size = 3 if info.isfile() else 0
                    writer.addfile(info, io.BytesIO(b"lib"))
            archive.seek(0)
            with tarfile.open(fileobj=archive) as reader:
                agent.extract_sdk_archive(reader, dest)

        for mode in (getattr(tarfile, "data_filter", None), None):
            with mock.patch.object(tarfile, "data_filter", mode, create=True):
                with tempfile.TemporaryDirectory(dir=self.root) as directory:
                    dest = Path(directory)
                    extract(dest, [("sdk/lib.so.1", tarfile.REGTYPE, ""),
                                   ("sdk/lib.so", tarfile.SYMTYPE, "lib.so.1")])
                    self.assertEqual((dest / "sdk/lib.so").read_bytes(), b"lib")
                    for member in (("../outside", tarfile.REGTYPE, ""),
                                   ("link", tarfile.SYMTYPE, "../outside"),
                                   ("pipe", tarfile.FIFOTYPE, "")):
                        with self.subTest(member=member), self.assertRaises((RuntimeError, tarfile.TarError)):
                            extract(dest, [member])
                    self.assertFalse((self.root / "outside").exists())


if __name__ == "__main__":
    unittest.main()
