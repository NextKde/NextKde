#!/usr/bin/env python3
"""Drive the shared context menu with real keys in a private KWin."""
import importlib.util
import os
from pathlib import Path
import shutil
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tests/support'))
from fake_input import allow_fake_input, drive  # noqa: E402

spec = importlib.util.spec_from_file_location('fixture', REPO / 'tests/widget-experience/run.py')
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


def run(base_env=None):
    env = dict(os.environ if base_env is None else base_env)
    with tempfile.TemporaryDirectory(prefix='kos-menu-keyboard-') as directory:
        root = Path(directory)
        for name in ['desktop', 'Kos', 'shared']:
            (root / name).symlink_to(REPO / 'shell' / name, target_is_directory=True)
        shutil.copy(Path(__file__).with_name('shell.qml'), root / 'shell.qml')
        env.update(KOS_PLATFORM_SOCKET=str(root / 'absent-platform.sock'),
                   KOS_DATA_SOCKET=str(root / 'absent-data.sock'), QT_QPA_PLATFORM='wayland')
        status, output = drive(['quickshell', '--path', str(root), '--no-color'], env, timeout=45)
        assert status == 0 and 'MENU_KEYBOARD_PASS' in output, output
        assert not any(error in output for error in
                       ['ReferenceError', 'TypeError', 'Cannot assign', 'Binding loop']), output
        print('PASS: Escape, arrows, wrap-around, submenus, live replacement and outside dismissal with real input')


fixture.run = run
fixture.__file__ = __file__
if __name__ == '__main__':
    if '--private-compositor' not in sys.argv:
        raise SystemExit("This test requires --private-compositor; never send input to a user's desktop")
    allow_fake_input()
    fixture.main()
