"""Exercise Qt's RHI glyph path, including a control that must populate the atlas."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SWITCH = "QML_DISABLE_DISTANCEFIELD"


def render(directory, scale, setting):
    # Qt reads the switch when constructing the scene graph. A fresh process
    # also makes it impossible to reuse a cache populated by the control.
    env = dict(os.environ, QT_QPA_PLATFORM="xcb", QT_SCALE_FACTOR=str(scale),
               LIBGL_ALWAYS_SOFTWARE="1", QSG_RHI_BACKEND="opengl",
               QT_LOGGING_RULES="qt.scenegraph.time.glyph.debug=true",
               QT_FORCE_STDERR_LOGGING="1")
    for key in (SWITCH, "QT_QUICK_BACKEND", "QMLSCENE_DEVICE"):
        env.pop(key, None)
    if setting is not None:
        env[SWITCH] = setting
    result = subprocess.run(
        [sys.argv[1], "-input", str(directory / "tst_glyphs.qml")],
        env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, timeout=25)
    log = result.stdout
    if result.returncode or "CJK_FRAME_SEQUENCE_COMPLETE" not in log:
        raise AssertionError(log)
    # qt.scenegraph.time.glyph is emitted as actual glyphs are prepared
    # for upload. QML's renderType alone still says QtRendering in both runs.
    count = sum(map(int, re.findall(r"distancefield: (\d+) (?:pre-generated )?glyphs", log)))
    print(f"DPR {scale}, {SWITCH}={setting}: {count} distance-field glyphs", flush=True)
    if setting is None and count < 128:
        raise AssertionError("Control did not exercise the CJK atlas\n" + log)
    if setting is not None and count:
        raise AssertionError("Shell repopulated the distance-field atlas\n" + log)


def main():
    unit = (ROOT / "packaging/systemd/kos-shell.service.in").read_text()
    service = unit.split("[Service]", 1)[1].split("\n[", 1)[0]
    values = re.findall(rf"^Environment={SWITCH}=(.*)$", service, re.MULTILINE)
    if values != ["1"]:
        raise AssertionError(f"Expected one enabled {SWITCH} in kos-shell.service, got {values}")
    # The Nix check tests the evaluated service environment separately.
    with tempfile.TemporaryDirectory(prefix="kos-cjk-") as tmp:
        directory = Path(tmp)
        shutil.copy(ROOT / "shell/desktop/modules/common/ShellText.qml", directory)
        shutil.copy(HERE / "tst_glyphs.qml", directory)
        render(directory, 1.5, None)
        for scale in (1.5, 2):
            render(directory, scale, values[0])


if __name__ == "__main__":
    main()
