"""Run a real-input QML fixture in an isolated KWin session."""
import importlib.util
import os
from pathlib import Path
import shutil
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
from fake_input import allow_fake_input, drive

spec = importlib.util.spec_from_file_location('fixture', REPO / 'tests/widget-experience/run.py')
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


def run(script, marker, base_env=None, platform=None):
    env = dict(os.environ if base_env is None else base_env)
    with tempfile.TemporaryDirectory(prefix=f'kos-{script.parent.name}-') as directory:
        root = Path(directory)
        for name in ['desktop', 'Kos', 'shared']:
            (root / name).symlink_to(REPO / 'shell' / name, target_is_directory=True)
        shutil.copy(script.with_name('shell.qml'), root / 'shell.qml')
        env.update(KOS_PLATFORM_SOCKET=str(root / 'absent-platform.sock'),
                   KOS_DATA_SOCKET=str(root / 'absent-data.sock'), QT_QPA_PLATFORM='wayland')
        if platform:
            env['KOS_PLATFORM_SOCKET'] = str(root / 'platform.sock')
            platform(env['KOS_PLATFORM_SOCKET'])
        status, output = drive(['quickshell', '--path', str(root), '--no-color'], env, timeout=45)
        assert status == 0 and marker in output, output
        assert not any(error in output for error in
                       ['ReferenceError', 'TypeError', 'Cannot assign', 'Binding loop']), output
        print(f'PASS: {script.parent.name}')


def main(filename, marker, platform=None):
    """`platform` starts a stand-in for the daemon on the socket path it is given."""
    if '--private-compositor' not in sys.argv:
        raise SystemExit("This test requires --private-compositor; never send input to a user's desktop")
    # The private bus re-executes the original fixture, which selects its own QML.
    fixture.__file__ = filename
    fixture.run = lambda env: run(Path(filename), marker, env, platform)
    allow_fake_input()
    fixture.main()
