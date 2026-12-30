"""Exercise the real kos-apps CLI in a disposable user profile, without a network.

The installed binary never accepts this source or local asset transport. The
separate fixture target uses a test-only trust root and the production verifier.
"""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import zlib

APP = "org.example.NativeSample"
ARCH = platform.machine()
OTHER = {"x86_64": "aarch64", "aarch64": "x86_64"}[ARCH]
BUILD = Path(sys.argv[1]).resolve()
REPO = "Example/NativeSample"
ABI = "glibc-2.34-qt-6.8"
FIXTURE = BUILD / "fixture-cli"
PRODUCTION = BUILD / "kos-apps"


def raw(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()


def b64(blob):
    return base64.b64encode(blob).decode()


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def png():
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\0\0\0\0")) + chunk(b"IEND", b""))


def archive(items):
    data = io.BytesIO()
    total = 0
    with tarfile.open(fileobj=data, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name, content, kind, mode in items:
            h = tarfile.TarInfo(name)
            h.size = len(content)
            total += h.size
            h.type = kind
            h.mode = mode
            if kind in (tarfile.LNKTYPE, tarfile.SYMTYPE):
                h.linkname = "../../outside"
            tar.addfile(h, io.BytesIO(content))
    return data.getvalue(), total


class Identity:
    def __init__(self, folder):
        folder.mkdir(mode=0o700)
        self.key = folder / "secret"
        self.sq = os.environ.get("NATIVE_TEST_SQ")
        self.gpg = ["gpg", "--homedir", folder, "--no-options", "--batch",
                    "--pinentry-mode", "loopback", "--passphrase", ""]
        user = "Store Test <native-store@example.invalid>"
        if self.sq:
            self.sq = [self.sq, "--batch", "--home", "none"]
            self.run(self.sq + ["key", "generate", "--own-key", "--userid", user, "--without-password",
                                "--profile", "rfc4880", "--output", self.key, "--rev-cert", folder / "rev"])
            cert = self.run(self.sq + ["keyring", "filter", "--experimental", "--to-cert", self.key])
            key = self.run(self.sq + ["packet", "dearmor"], cert)
            fp = re.search(rb"Fingerprint:\s+([A-F0-9]{40})", self.run(self.sq + ["inspect"], cert)).group(1).decode()
        else:
            self.run(self.gpg + ["--quick-generate-key", user, "ed25519", "sign", "1d"])
            listing = self.run(self.gpg + ["--with-colons", "--list-keys"])
            fp = next(l.split(":")[9] for l in listing.decode().splitlines() if l.startswith("fpr:"))
            key = self.run(self.gpg + ["--export", fp])
        self.public = dict(fingerprint=fp, publicKey=b64(key))

    @staticmethod
    def run(args, data=b""):
        p = subprocess.run(args, input=data, capture_output=True, timeout=20)
        if p.returncode:
            raise RuntimeError(p.stderr.decode(errors="replace")[-500:])
        return p.stdout

    def sign(self, data):
        if self.sq:
            return self.run(self.sq + ["sign", "--binary", "--signer-file", self.key, "--signature-file", "-"], data)
        return self.run(self.gpg + ["--detach-sign", "--digest-algo", "SHA256", "--output", "-"], data)


class Store:
    def __init__(self, home):
        self.home = home
        self.assets = home / "test-assets"
        self.apps = home / ".local/share/applications"
        self.root = home / ".local/share/nextkde-apps" / APP
        self.desktop = self.apps / (APP + ".NextKdeNative.desktop")
        self.current = self.root / "current"
        self.config = home / ".config/kos-settings/app-sources-fixture.json"
        self.state = home / ".local/state/kos-settings/app-catalog"
        self.cache = self.state / "catalogs/nextkde.json"
        self.count = 0
        self.items = [("bin/app", (BUILD / "payload").read_bytes(), b"0", 0o755),
                      ("share/icon.png", png(), b"0", 0o644), ("licenses/LICENSE", b"v1", b"0", 0o644)]
        for d in [self.assets, self.apps, self.config.parent, self.cache.parent, home / "tmp", home / "runtime"]:
            d.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.environ.update(HOME=str(home), XDG_DATA_HOME=str(home / ".local/share"),
                          XDG_CONFIG_HOME=str(home / ".config"), XDG_CACHE_HOME=str(home / ".cache"),
                          XDG_STATE_HOME=str(home / ".local/state"), XDG_RUNTIME_DIR=str(home / "runtime"),
                          TMPDIR=str(home / "tmp"), QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                          QT_QPA_OFFSCREEN_NO_GLX="1")
        os.environ.pop("KOS_FLATPAK_DEVELOPMENT", None)
        self.identity = Identity(home / "test-catalog-key")
        self.publisher = Identity(home / "test-app-key")
        self.config.write_bytes(raw(dict(self.identity.public, id="nextkde", repository="Example/Catalog")))

    def publish(self, version="1.0.0", *, items=None, mutate=None, bad_signature=False,
                publisher=True, rewrite=None, status="active", corrupt_catalog=False, arch=ARCH):
        self.count += 1
        data, size = archive(self.items if items is None else items)
        if rewrite:
            data = rewrite(data)
        asset = f"{APP}-{version}-linux-{arch}.tar"
        self.payload = self.assets / asset
        self.payload.write_bytes(data)
        bundle = dict(os="linux", abi=ABI, asset=asset, entry="bin/app", size=len(data),
                      installedSize=size, sha256=digest(data))
        if publisher:
            bundle["signature"] = b64(self.publisher.sign(data))
        doc = dict(format="native-bundle", layoutVersion=1, schemaVersion=2, appId=APP, version=version,
                   revision="a" * 40, bundles={arch: bundle})
        if mutate:
            mutate(doc, bundle)
        manifest = raw(doc)
        release = dict(version=version, tag="v" + version, manifest=b64(manifest), signature="")
        entry = dict(key="sample", appId=APP, format="native-bundle", manifest="native-release.json",
                     repository=REPO, name={"en": "Store Fixture"}, description={"en": "Test app"},
                     release=release, status=status)
        if publisher:
            entry["publisher"] = self.publisher.public
            release["signature"] = b64(self.publisher.sign(b"wrong" if bad_signature else manifest))
        catalog = raw(dict(sourceId="nextkde", schemaVersion=2, sequence=self.count,
                           issuedAt="2021-01-01T00:00:00Z", expiresAt="2099-01-01T00:00:00Z", apps=[entry]))
        self.cache.write_bytes(raw(dict(catalog=b64(catalog),
                                        signature=b64(self.identity.sign(b"wrong" if corrupt_catalog else catalog)))))

    def run(self, action, code="", *, token=None, confirm=False, app=APP, program=FIXTURE, env=None):
        args = [program, action, "--app", app, "--backend", "native-bundle"]
        if token:
            args += ["--plan-id", token]
        if confirm or token:
            args.append("--yes")
        p = subprocess.run(args, env=env, capture_output=True, text=True, timeout=30)
        if code == "REJECTED":
            assert p.returncode == 2 and not p.stdout.lstrip().startswith("{"), (args, p.stdout[:300], p.stderr[-300:])
            return
        rows = [json.loads(line) for line in p.stdout.splitlines() if line.startswith("{")]
        assert rows and rows[-1]["code"] == code and p.returncode == (130 if code == "CANCELLED" else 2 if code else 0), (
            action, code, p.returncode, p.stdout[-640:], p.stderr[-480:])
        if code == "CONFIRMATION_REQUIRED":
            assert len(rows) == 2 and rows[0]["unsandboxed"] and rows[0]["operation"] == action
            assert rows[0]["format"] == "native-bundle" and rows[0]["appId"] == app
            assert re.fullmatch("[0-9a-f]{64}", rows[0]["planId"])
            return rows[0]
        return rows[-1]["state"]

    def plan(self, action):
        return self.run(action, "CONFIRMATION_REQUIRED")["planId"]

    def apply(self, action, expected=""):
        return self.run(action, expected, token=self.plan(action))

def transactions(store):
    s = store
    s.publish()
    for program in (FIXTURE, PRODUCTION):
        for args in ([], ["--backend", "flatpak"]):
            for action in ("install", "uninstall", "update"):
                result = subprocess.run([program, action, "--app", APP, *args, "--yes"],
                                        capture_output=True, text=True, timeout=10)
                assert result.returncode == 2 and not result.stdout.lstrip().startswith("{")
    assert not s.current.exists() and not s.desktop.is_symlink()
    print("PASS Stable rejects the retired Flatpak CLI and requires an explicit native backend")
    s.run("status", "REJECTED", program=PRODUCTION)
    status = s.run("status", app="sample")
    assert status["available"] and not status["installed"]
    s.run("install", "PLAN_REQUIRED", confirm=True)
    s.run("install", "PLAN_CHANGED", token="1" * 64)
    s.publish()
    original = json.loads(base64.b64decode(json.loads(s.cache.read_bytes())["catalog"]))
    legacy = raw(dict(original, schemaVersion=1))
    s.cache.write_bytes(raw(dict(catalog=b64(legacy), signature=b64(s.identity.sign(legacy)))))
    s.run("install", "REJECTED")
    s.publish(corrupt_catalog=True)
    s.run("install", "REJECTED")
    s.publish(bad_signature=True)
    s.run("install", "NATIVE_SIGNATURE")
    s.publish(arch=OTHER)
    s.run("install", "NATIVE_ARCH")
    for change in (dict(abi="unknown"), dict(os="android"), dict(entry="bin/other"), dict(asset="../bad"),
                   dict(size=2**30), dict(script="ignored"), dict(signature="!")):
        s.publish(mutate=lambda doc, b: b.update(change))
        s.run("install", "NATIVE_MANIFEST")
    s.publish(mutate=lambda doc, b: b.update(signature=b64(b"wrong")))
    s.apply("install", "NATIVE_SIGNATURE")
    s.publish()
    token = s.plan("install")
    data = s.payload.read_bytes()
    s.payload.write_bytes(data[:-1] + b"!")
    s.run("install", "NATIVE_HASH", token=token)
    assert not s.root.exists() and not s.desktop.is_symlink()
    print("PASS production trust separation, CLI approval, catalog/publisher signatures, hash, ABI and CPU selection")

    s.publish()
    outside = s.home / "outside"
    outside.write_text("untouched")
    s.desktop.symlink_to(outside)
    s.run("install", "NATIVE_CONFLICT")
    s.desktop.unlink()
    s.desktop.symlink_to(s.current / "launch.desktop")
    s.run("install", "NATIVE_CONFLICT")
    assert s.desktop.is_symlink()
    s.desktop.unlink()
    external = s.apps / (APP + ".desktop")
    external.write_text("system or flatpak")
    data_dir = s.home / ".var/app" / APP
    data_dir.mkdir(parents=True)
    user_data = data_dir / "private"
    user_data.write_text("keep")
    flatpak = s.state / ("installed-" + APP + ".json")
    flatpak.write_bytes(raw({"entry":dict(appId=APP, sourceId="nextkde", format="flatpak")}))
    plan = s.run("install", "CONFIRMATION_REQUIRED")
    assert plan["otherDesktop"]
    stopped = subprocess.run([BUILD / "interrupt", "initial-crash", APP, plan["planId"], plan["sha256"]], timeout=30)
    assert stopped.returncode == 94 and s.desktop.is_symlink() and not s.root.exists()
    print("PASS interrupted before first activation, only a transaction-owned inert launcher remains")
    result = s.run("install", token=plan["planId"])
    assert result["installed"] and result["version"] == "1.0.0" and result["managed"] and result["canOpen"]
    assert s.desktop.is_symlink() and "Exec=kos-apps open --backend native-bundle --app " + APP in s.desktop.read_text()
    original = s.apps / "saved-original"
    s.desktop.rename(original)
    s.desktop.symlink_to(s.current / "launch.desktop")
    s.run("uninstall", "NATIVE_CONFLICT")
    s.desktop.unlink()
    original.rename(s.desktop)
    before = os.readlink(s.current)
    assert not (s.home / "launched").exists(), "installer executed payload"
    s.run("open")
    for _ in range(100):
        if (s.home / "launched").is_file():
            break
        time.sleep(.02)
    assert (s.home / "launched").read_bytes() == b"opened\n"
    print("PASS verified install, coexisting external desktop and Flatpak, no install-time execution, explicit launch")

    def expect_intact():
        assert os.readlink(s.current) == before and s.desktop.is_symlink()
        assert s.current.joinpath("bin/app").read_bytes() == s.items[0][1]
        assert outside.read_text() == "untouched" and external.read_text() == "system or flatpak"

    s.publish("0.9.9")
    s.run("update", "NATIVE_DOWNGRADE")
    s.publish(publisher=False)
    s.run("update", "NATIVE_ORIGIN")
    s.items[-1] = ("licenses/LICENSE", b"v2", b"0", 0o644)
    s.publish()
    s.run("update", "NATIVE_REPLACEMENT")
    s.publish("1.1.0")
    token = s.plan("update")
    s.publish("1.2.0")
    s.run("update", "PLAN_CHANGED", token=token)
    expect_intact()
    print("PASS rollback prevention, version immutability, changed plan and publisher removal")

    for name, kind, content, mode in [
        ("../outside", b"0", b"no", 0o644), ("/bin/app", b"0", b"no", 0o644),
        ("libraries/other", b"0", b"no", 0o644), ("bin/app", b"0", b"no", 0o755),
        ("licenses/link", b"1", b"", 0o644), ("licenses/link", b"2", b"", 0o644),
        ("licenses/fifo", b"6", b"", 0o644), ("licenses/device", b"3", b"", 0o644),
        ("licenses/bad", b"0", b"no", 0o4644), ("licenses/path", b"x", b"pax", 0o644),
        ("licenses/large", b"0", bytes(1024 * 1024 + 1), 0o644),
    ]:
        s.publish("1.2.0", items=s.items + [(name, content, kind, mode)])
        s.apply("update", "NATIVE_ARCHIVE")
        expect_intact()
    for rewrite in (lambda b: b[:148] + b"!" + b[149:], lambda b: b[:-1] + b"!"):
        s.publish("1.2.0", rewrite=rewrite)
        s.apply("update", "NATIVE_ARCHIVE")
        expect_intact()
    s.publish("1.2.0", items=[s.items[0], ("share/icon.png", b"bad", b"0", 0o644), s.items[2]])
    s.apply("update", "NATIVE_ARCHIVE")
    binary = s.items[0][1]
    # A non-executable ELF entry, missing virtual mapping or shared library
    # must fail static validation before calling the trusted system loader.
    headers = struct.unpack_from("<Q", binary, 32)[0]
    count = struct.unpack_from("<H", binary, 56)[0]
    dynamic = next(headers + 56 * i for i in range(count)
                   if struct.unpack_from("<I", binary, headers + 56 * i)[0] == 2)
    unmapped = binary[:dynamic + 16] + bytes(8) + binary[dynamic + 24:]
    for bad in (binary[:24] + bytes(8) + binary[32:], unmapped, b"#!/bin/sh\nexit 0\n", binary[:18] + b"\0\0" + binary[20:],
                binary.replace(b"/lib", b"/tmp", 1), binary.replace(b"libQt6Core.so.6", b"libQt6Cors.so.6")):
        assert bad != binary
        s.publish("1.2.0", items=[("bin/app", bad, b"0", 0o755)] + s.items[1:])
        s.apply("update", "NATIVE_ELF")
        expect_intact()
    broken = re.sub(rb"GLIBC_2\.\d\d\x00", b"GLIBC_9.99\x00", binary)
    assert len(broken) == len(binary) and broken != binary
    s.publish("1.2.0", items=[("bin/app", broken, b"0", 0o755)] + s.items[1:])
    s.apply("update", "NATIVE_RUNTIME")
    expect_intact()
    print("PASS hostile tar records, paths, links, duplicate, devices, sizes, icon, ELF and missing runtime")

    s.publish("1.2.0")
    plan = s.run("update", "CONFIRMATION_REQUIRED")
    # Ubuntu 24.04 LTS ships Qt 6.4.2. The client itself is built on a
    # supported Qt. The test-only version input can only reduce compatibility.
    older = dict(os.environ, KOS_NATIVE_TEST_OLDER_QT="6.4.2")
    old_launcher = os.readlink(s.desktop), s.desktop.read_bytes()
    old_data = (user_data.read_bytes(), (s.home / "launched").read_bytes())
    prev_asset = s.payload.read_bytes()
    s.payload.unlink()
    for token in (None, plan["planId"]):
        blocked = s.run("update", "NATIVE_QT_VERSION", token=token, env=older)
        assert blocked["qtVersion"] == "6.4.2" and "Qt 6.4.2" in blocked["message"] and "Qt 6.8" in blocked["message"]
        assert not blocked["canOpen"] and blocked["version"] == "1.0.0"
    s.run("open", "NATIVE_QT_VERSION", env=older)
    assert not s.payload.exists()
    assert old_launcher == (os.readlink(s.desktop), s.desktop.read_bytes())
    assert old_data == (user_data.read_bytes(), (s.home / "launched").read_bytes())
    expect_intact()
    s.payload.write_bytes(prev_asset)
    print("PASS Qt 6.4.2 rejected, Qt 6.8 required, no package access or activation, old files preserved")
    no_probe = s.home / "no-probe"
    no_probe.write_bytes(FIXTURE.read_bytes())
    no_probe.chmod(0o700)
    s.run("update", "NATIVE_QML", token=plan["planId"], program=no_probe)
    expect_intact()
    # Keep every .so and the trusted probe. Remove only the real QtQuick.Effects
    # module from a disposable import tree. The desktop and current must survive.
    root = os.environ.get("NATIVE_TEST_QML_ROOT")
    if not root:
        qtpaths = shutil.which("qtpaths6") or "/usr/lib/qt6/bin/qtpaths"
        root = subprocess.check_output([qtpaths, "--query", "QT_INSTALL_QML"], text=True).strip()
    modules = Path(root)
    sandbox = s.home / "incomplete-qml"
    qml = sandbox / "qml"
    (qml / "QtQuick").mkdir(parents=True)
    for item in modules.iterdir():
        if item.name != "QtQuick":
            (qml / item.name).symlink_to(item)
    for item in (modules / "QtQuick").iterdir():
        (qml / "QtQuick" / item.name).symlink_to(item)
    for tool in (PRODUCTION, FIXTURE):
        shutil.copy(tool, sandbox / tool.name)
    (sandbox / "qt.conf").write_text("[Paths]\nQmlImports=" + str(qml) + "\nPlugins=" + str(modules.parent / "plugins") + "\n")
    alt = dict(os.environ, QML_IMPORT_PATH=str(qml), QML2_IMPORT_PATH=str(qml))
    probe = [sandbox / PRODUCTION.name, "--probe-native-qt-runtime"]
    assert subprocess.run(probe, env=alt, capture_output=True, timeout=15).returncode == 0
    # A host with QML and offscreen support but no desktop plugin is invalid.
    plugins = sandbox / "plugins"
    (plugins / "platforms").mkdir(parents=True)
    for item in (modules.parent / "plugins").iterdir():
        if item.name != "platforms":
            (plugins / item.name).symlink_to(item)
    offscreen = modules.parent / "plugins/platforms/libqoffscreen.so"
    (plugins / "platforms" / offscreen.name).symlink_to(offscreen)
    qt_conf = sandbox / "qt.conf"
    full = qt_conf.read_text()
    qt_conf.write_text(full.replace(str(modules.parent / "plugins"), str(plugins)))
    no_screen = dict(alt, QT_PLUGIN_PATH=str(plugins), QT_QPA_PLATFORM_PLUGIN_PATH=str(plugins / "platforms"))
    unavailable = subprocess.run(probe, env=no_screen, capture_output=True, timeout=15)
    assert unavailable.returncode == 2 and b"Missing Qt desktop" in unavailable.stderr, unavailable.stderr[-280:]
    s.run("update", "NATIVE_QML", token=plan["planId"], program=sandbox / FIXTURE.name, env=no_screen)
    expect_intact()
    print("PASS missing desktop platform plugin refused before activation")
    # libQt6Svg alone does not supply Qt's separate SVG image format handler.
    (plugins / "platforms" / offscreen.name).unlink()
    (plugins / "platforms").rmdir()
    (plugins / "platforms").symlink_to(modules.parent / "plugins/platforms")
    (plugins / "imageformats").unlink()
    (plugins / "imageformats").mkdir()
    for item in (modules.parent / "plugins/imageformats").iterdir():
        if not item.name.startswith("libqsvg"):
            (plugins / "imageformats" / item.name).symlink_to(item)
    missing_image = subprocess.run(probe, env=no_screen, capture_output=True, timeout=15)
    assert missing_image.returncode == 2 and b"SVG" in missing_image.stderr, missing_image.stderr[-280:]
    s.run("update", "NATIVE_QML", token=plan["planId"], program=sandbox / FIXTURE.name, env=no_screen)
    expect_intact()
    print("PASS missing SVG image plugin rejected with the otherwise complete Qt runtime")
    qt_conf.write_text(full)
    (qml / "QtQuick/Effects").unlink()
    missing = subprocess.run(probe, env=alt, capture_output=True, timeout=15)
    assert missing.returncode == 2 and b"QtQuick.Effects" in missing.stderr, missing.stderr[-300:]
    launcher = (os.readlink(s.desktop), s.desktop.read_bytes())
    s.run("update", "NATIVE_QML", token=plan["planId"], program=sandbox / FIXTURE.name, env=alt)
    assert launcher == (os.readlink(s.desktop), s.desktop.read_bytes())
    expect_intact()
    print("PASS removed only QtQuick.Effects, host ELF dependencies intact, old launch path and bytes unchanged")
    for fault, expected in (("space", 0), ("busy", 0), ("cancel", 0), ("crash", 95)):
        result = subprocess.run([BUILD / "interrupt", fault, APP, plan["planId"], plan["sha256"]], timeout=30)
        assert result.returncode == expected, (fault, result.returncode)
        expect_intact()
    assert s.run("status")["updateAvailable"]
    state = s.run("update", token=plan["planId"])
    assert state["installed"] and not state["updateAvailable"] and state["version"] == "1.2.0"
    assert os.readlink(s.current) != before and s.current.joinpath("licenses/LICENSE").read_bytes() == b"v2"
    assert (s.root / before / "licenses/LICENSE").read_bytes() == b"v1"
    print("PASS missing Qt probe, disk limit, lock contention, cancellation, process interruption and recovery")

    unexpected = s.root / before / "licenses/EXTERNAL"
    unexpected.write_text("keep")
    s.apply("uninstall", "NATIVE_CONFLICT")
    assert unexpected.read_text() == "keep"
    unexpected.unlink()
    victim = s.current / "bin/app"
    victim.chmod(0o700)
    victim.write_bytes(binary + b"tamper")
    victim.chmod(0o500)
    s.run("open", "NATIVE_CONFLICT")
    s.run("uninstall", "NATIVE_CONFLICT")
    victim.chmod(0o700)
    victim.write_bytes(binary)
    victim.chmod(0o500)
    s.publish("1.2.0", status="revoked")
    s.run("open", "NATIVE_UNAVAILABLE")
    assert not s.run("status")["canOpen"]
    s.cache.unlink()
    assert s.run("status")["installed"] and not s.run("status")["available"]
    s.apply("uninstall")
    assert not s.root.exists() and not s.desktop.is_symlink()
    assert user_data.read_text() == "keep" and flatpak.exists() and external.read_text() == "system or flatpak"
    assert outside.read_text() == "untouched"
    print("PASS modified contents refused, revocation, offline removal and preservation of external data")
    s.publish("1.3.0")
    s.run("install", "NATIVE_QML", token=s.plan("install"), program=sandbox / FIXTURE.name, env=alt)
    assert not s.root.exists() and not s.desktop.is_symlink()
    assert user_data.read_text() == "keep" and external.read_text() == "system or flatpak"
    print("PASS missing only QtQuick.Effects also blocks a new install without claiming other copies")

def noexec(s):
    assert os.statvfs(s.home).f_flag & os.ST_NOEXEC, "test requires a noexec mount"
    s.publish()
    s.apply("install", "NATIVE_NOEXEC")
    assert not s.root.exists() and not s.desktop.is_symlink() and not (s.home / "launched").exists()
    print("PASS noexec home rejected before first activation")


def agent(s):
    """Run the real daemon entry point using only a test user's signed local cache."""
    s.publish()
    assert s.apply("install")["version"] == "1.0.0"
    original = (os.readlink(s.current), s.desktop.read_bytes(), (s.current / "bin/app").read_bytes())
    s.items[-1] = ("licenses/LICENSE", b"v2", b"0", 0o644)
    s.publish("1.2.0")
    s.payload.unlink()
    (s.state / "preferences.json").write_bytes(raw(dict(automaticUpdates=False, updateNotifications=False)))
    env = dict(os.environ, DBUS_SESSION_BUS_ADDRESS="unix:path=" + str(s.home / "unused-session"))
    snapshot = s.state / "native-inventory.json"

    def await_status(expected):
        deadline = time.monotonic() + 18
        state = {}
        while time.monotonic() < deadline:
            assert child.poll() is None, "background agent exited"
            if snapshot.exists():
                state = json.loads(snapshot.read_bytes())["apps"].get(APP, {})
                if all(state.get(k) == v for k, v in expected.items()):
                    return
            time.sleep(.05)
        raise AssertionError((expected, state))

    with subprocess.Popen([BUILD / "fixture-agent"], env=env) as child:
        try:
            await_status(dict(version="1.0.0", latestVersion="1.2.0", canOpen=True, updateAvailable=True))
            assert not s.payload.exists()
            assert not (s.home / "launched").exists()
            s.publish("1.2.0", status="revoked")
            s.payload.unlink()
            request = s.state / "inventory-request.json"
            temp = request.with_suffix(".tmp")
            temp.write_bytes(raw(dict(timestamp=int(time.time() * 1000) + 1)))
            temp.replace(request)
            await_status(dict(version="1.0.0", canOpen=False, updateAvailable=False))
        finally:
            if child.poll() is None:
                child.terminate()
            child.wait(timeout=10)
    assert original == (os.readlink(s.current), s.desktop.read_bytes(), (s.current / "bin/app").read_bytes())
    assert not s.payload.exists() and not (s.home / "launched").exists()
    s.apply("uninstall")
    assert not s.root.exists() and not s.desktop.is_symlink()
    print("PASS background process reports an update without its archive, observes revocation and leaves files unchanged")


def gui(store):
    for action, version in (("install", "1.0.0"), ("update", "1.1.0"), ("uninstall", "1.1.0")):
        store.items[-1] = ("licenses/LICENSE", version.encode(), b"0", 0o644)
        # An invalid update must not hide or disable an owned uninstall.
        if action == "uninstall":
            store.publish(version, mutate=lambda doc, bundle: doc.update(revision="f" * 40))
        else:
            store.publish(version)
        env = dict(os.environ, STORE_GUI_ACTION=action)
        if "STORE_TEST_CAPTURES" in env:
            env["STORE_GUI_CAPTURE"] = str(Path(env["STORE_TEST_CAPTURES"]) / (action + ".png"))
        subprocess.run([BUILD / "market-gui"], env=env, check=True, timeout=55)
    assert not store.root.exists() and not store.desktop.is_symlink()
    print("PASS Settings app page, plan cancellation, install, update-only agent, open and uninstall")


def compatibility(store):
    # Existing public metadata fixtures only. Never contact the production catalog.
    store.publish("0.2.1", publisher=False)
    directory = Path(__file__).resolve().parent
    original = json.loads((directory.parents[4] / "platform/app-catalog/bootstrap.json").read_text())
    apps = original["apps"]
    for app in apps:
        app.pop("icon", None)
    catalog = json.loads(base64.b64decode(json.loads(store.cache.read_text())["catalog"]))
    native = catalog["apps"][0]
    native.update(key="nkmonitor", appId="org.nextkde.NkMonitor", repository="NextKde/NkMonitor")
    doc = json.loads(base64.b64decode(native["release"]["manifest"]))
    doc["appId"] = native["appId"]
    doc["bundles"][ARCH]["asset"] = f"{native['appId']}-0.2.1-linux-{ARCH}.tar"
    native["release"]["manifest"] = b64(raw(doc))
    old = (directory / "monitor-0.1.0.json").read_bytes()
    mail = (directory / "mail-0.1.3.json").read_bytes()
    assert digest(mail) == "5c176b4fa817a5abee0ab6fc0df298ea69ba9d672500da8b955e4109632cd5d9"
    assert digest(old) == "2ba6ced306837b5b2330e199addbe69baf77261b88cf8422bfe2dbf81dd7c693"
    previous = dict(native, format="flatpak", manifest="flatpak-release.json",
                    release=dict(version="0.1.0", tag="v0.1.0", manifest=b64(old), signature=""))
    first = raw(dict(catalog, sequence=10, apps=apps + [previous]))
    next(item for item in apps if item["appId"] == "org.nextkde.NkMail")["release"] = dict(
        version="0.1.3", tag="v0.1.3", manifest=b64(mail), signature="")
    second = raw(dict(catalog, sequence=11, apps=apps + [native]))
    for name, payload in (("previous", first), ("mixed", second)):
        (store.home / (name + ".json")).write_bytes(payload)
        (store.home / (name + ".sig")).write_bytes(store.identity.sign(payload))
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-subj", "/CN=api.github.com", "-addext", "subjectAltName=DNS:api.github.com,DNS:github.com",
                    "-keyout", store.home / "key.pem", "-out", store.home / "cert.pem"],
                   check=True, capture_output=True, timeout=10)
    for variant in ("legacy-catalog", "baseline-catalog", "current-catalog"):
        state = store.home / variant
        env = dict(os.environ, XDG_STATE_HOME=str(state))
        assert not state.exists()
        subprocess.run([BUILD / variant], check=True, env=env, timeout=25)
        if variant == "current-catalog":
            s = store.run("status", app=native["appId"], env=env)
            assert s["available"] and not s["installed"]
    print("PASS two HTTPS catalog refreshes on v0.2.0, original main and current, including Flatpak discovery")


if __name__ == "__main__":
    if os.geteuid() == 0:
        raise SystemExit("Run the native store tests as an unprivileged user.")
    mode = sys.argv[2] if len(sys.argv) == 3 else "cli"
    parent = os.environ["NATIVE_TEST_NOEXEC_DIR"] if mode == "noexec" else None
    with tempfile.TemporaryDirectory(prefix="store-", dir=parent) as folder:
        test = {"agent": agent, "noexec": noexec, "gui": gui, "compatibility": compatibility, "cli": transactions}[mode]
        test(Store(Path(folder).resolve()))
