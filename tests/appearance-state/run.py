#!/usr/bin/env python3
"""Use the production QML and JSONL transport with a private state daemon."""
import asyncio
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]


async def run(mode, original):
    print("Starting", mode, repr(original) if mode == "invalid" else "", flush=True)
    writes = []
    reads = 0
    strict = []
    effects = []

    async def handle(reader, writer):
        nonlocal reads
        late = None
        try:
            while line := await reader.readline():
                req = json.loads(line)
                payload = req["payload"]
                reply = dict(version=1, requestId=req["requestId"], ok=True, result={})
                op = req["operation"]
                if op in ("theme.sync-glass", "theme.sync-dock-animation"):
                    effects.append((op, reads))
                profile = (payload.get("dir", "").endswith("/appearance")
                           and payload.get("file") == "config.json")
                if op == "platform.ping":
                    reply["result"] = {"capabilities": ["state.read", "state.write"]}
                elif op == "state.read":
                    data = original if profile else None
                    reply["result"] = {"exists": data is not None, "data": data or ""}
                    if profile:
                        reads += 1
                        strict.append(payload.get("strictUtf8"))
                        if mode in ("early", "cold-start"):
                            await asyncio.sleep(0.85)
                        if mode == "reconnect" and reads <= 5:
                            # Exhaust the first connection. The new one is
                            # initially reachable but cannot serve state yet.
                            if reads == 4:
                                return
                            reply.update(ok=False, error={"code": "test", "message": "not ready"})
                        if mode == "incomplete" and reads == 1:
                            reply["result"] = {}
                elif op == "state.write" and profile:
                    writes.append(json.loads(payload["data"]))
                    if mode == "readonly" or (mode in ("retry", "late") and len(writes) == 1):
                        reply.update(ok=False, error={"code": "test", "message": "write failed"})
                        if mode == "late":
                            late = reply
                            continue
                writer.write((json.dumps(reply) + "\n").encode())
                if late and len(writes) == 2:
                    writer.write((json.dumps(late) + "\n").encode())
                    late = None
                await writer.drain()
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            writer.close()

    with tempfile.TemporaryDirectory(prefix="kos-appearance-") as directory:
        root = Path(directory)
        for name in ("config", "state", "cache", "runtime"):
            (root / name).mkdir(mode=0o700)
        for name in ("desktop", "Kos", "shared"):
            (root / name).symlink_to(REPO / "shell" / name, target_is_directory=True)
        shutil.copy(Path(__file__).with_name("shell.qml"), root / "shell.qml")
        env = dict(os.environ, APPEARANCE_TEST=mode, QT_QPA_PLATFORM="offscreen",
                   QT_QUICK_BACKEND="software", XDG_RUNTIME_DIR=str(root / "runtime"),
                   XDG_CONFIG_HOME=str(root / "config"), XDG_STATE_HOME=str(root / "state"),
                   XDG_CACHE_HOME=str(root / "cache"), KOS_DATA_SOCKET=str(root / "no-data"),
                   KOS_PLATFORM_SOCKET=str(root / "platform"))
        async with await asyncio.start_unix_server(handle, env["KOS_PLATFORM_SOCKET"]):
            proc = await asyncio.create_subprocess_exec(
                sys.argv[1], "--path", directory, "--no-color", env=env,
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT)
            try:
                output, _ = await asyncio.wait_for(proc.communicate(), 9)
            finally:
                if proc.returncode is None:
                    proc.kill()
                    await proc.wait()
        log = output.decode(errors="replace")
        assert proc.returncode == 0 and "APPEARANCE_DONE" in log and "APPEARANCE_FAIL" not in log, (mode, log)
        assert not re.search(r"Binding loop|ReferenceError|TypeError|callback error|Cannot assign", log), log
        expected = {"incomplete": 2, "reconnect": 6}.get(mode, 1)
        assert reads == expected, (mode, reads, log)
        assert all(flag is True for flag in strict), (mode, strict)
        if mode in ("early", "invalid"):
            assert not effects, (mode, effects, log)
        if mode == "reconnect":
            assert set(effects) == {("theme.sync-glass", 6), ("theme.sync-dock-animation", 6)}, effects
        print(mode, "writes", [data["textScale"] for data in writes], flush=True)
        return writes


async def main():
    group = sys.argv[2] if len(sys.argv) > 2 else "all"
    if group not in ("all", "invalid", "startup", "writes"):
        raise ValueError(group)
    if group in ("all", "invalid"):
        assert not await run("early", '{"version":38,"future":1}')
        for data in ("", '{"themeMode":"dark",', "null", "[]", '{"version":38,"future":1}',
                     '{"version":"v80"}', '{"version":null}', '{"version":1.5}'):
            assert not await run("invalid", data), data
        if group == "invalid":
            return
    # Seed each independent group with a real, fully migrated profile.
    first, = await run("first", None)
    assert first["version"] == 37 and first["textScale"] == 1.25
    profile = json.dumps(first)
    if group in ("all", "startup"):
        migrated, = await run("cold-start", None)
        assert migrated["version"] == 37 and migrated["widgetStyle"] in ("color", "glass")
        legacy, = await run("first", '{"version":"36","themeMode":"dark"}')
        assert legacy["version"] == 37 and legacy["themeMode"] == "dark"
        assert not await run("incomplete", profile)
        assert not await run("reconnect", profile)
        if group == "startup":
            return
    for mode, expected in (("burst", [1.1, 1.5]), ("late", [1.1, 1.5]),
                           ("presets", [1.1, 1.5]), ("same", [1.1]),
                           ("return", [1.1, 1.1]),
                           ("retry", [1.5] * 2), ("readonly", [1.5] * 4)):
        writes = await run(mode, profile)
        assert [data["textScale"] for data in writes] == expected, (mode, writes)


if __name__ == "__main__":
    asyncio.run(main())
