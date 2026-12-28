#!/usr/bin/env python3
"""Shortcuts as the Settings app records them must fire in KWin.

Registers them through the real daemon and presses the keys in a private virtual
KWin, because KWin decides what a key with Shift is called.
"""
import json
import os
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tests/support'))
from fake_input import FakeInput  # noqa: E402

META, SHIFT, ONE, EQUAL, TAB, LETTER_F, COMMA = 125, 42, 2, 13, 15, 33, 51


def wait_for(condition, what, timeout=10):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if condition():
            return True
        time.sleep(.02)
    if what is None:
        return False
    raise AssertionError('timed out: ' + what)


def main():
    if not shutil.which('kwin_wayland'):
        print('SKIP: kwin_wayland is not installed')
        return 77
    children = []
    with tempfile.TemporaryDirectory(prefix='kos-keys-', dir='/tmp') as directory:
        root = Path(directory)
        fired = root / 'fired'
        for name in ('runtime', 'bin'):
            (root / name).mkdir(mode=0o700)
        shell = root / 'bin/qs'
        shell.write_text(f'#!/bin/sh\necho "$3" >>{fired}\n')
        shell.chmod(0o755)
        env = dict(os.environ, HOME=str(root), PATH=f'{root / "bin"}:{os.environ["PATH"]}', DISPLAY='',
                   XDG_RUNTIME_DIR=str(root / 'runtime'), XDG_CONFIG_HOME=str(root / 'config'),
                   XDG_DATA_HOME=str(root / 'data'), XDG_STATE_HOME=str(root / 'state'),
                   XDG_CACHE_HOME=str(root / 'cache'), WAYLAND_DISPLAY='keys-test', QT_QPA_PLATFORM='wayland',
                   KWIN_WAYLAND_NO_PERMISSION_CHECKS='1')
        env.pop('KOS_PLATFORM_SOCKET', None)
        with (root / 'log').open('w+') as log:
            def start(command, **extra):
                children.append(subprocess.Popen(command, env=dict(env, **extra), stdout=log, stderr=log))
            try:
                start(['kwin_wayland', '--virtual', '--width', '800', '--height', '600', '--no-lockscreen',
                       '--no-kactivities', '--socket', 'keys-test'], QT_QPA_PLATFORM='offscreen', KWIN_COMPOSE='O2')
                wait_for((root / 'runtime/keys-test').exists, 'KWin socket')
                start([str(Path(sys.argv[1]).resolve()), 'daemon'])
                endpoint = root / 'runtime/kos-platform.sock'
                wait_for(endpoint.exists, 'daemon socket')
                keyboard = FakeInput(env)

                def register(*combos):
                    with socket.socket(socket.AF_UNIX) as client:
                        client.settimeout(10)
                        client.connect(str(endpoint))
                        client.sendall((json.dumps({'version': 1, 'requestId': '1', 'operation': 'shortcuts.apply',
                            'payload': {'shortcuts': [{'id': f'test{n}', 'description': combo, 'combo': combo,
                                                       'exec': f'qs ipc call test{n} go'}
                                                      for n, combo in enumerate(combos)]}}) + '\n').encode())
                        reply = json.loads(client.makefile().readline())
                    assert reply['ok'], reply

                def press(*codes):
                    for state, order in ((1, codes), (0, codes[::-1])):
                        for code in order:
                            keyboard._send(keyboard._input, 10, struct.pack('=II', code, state))
                            keyboard._roundtrip()
                            time.sleep(.02)

                cases = [('Meta+F', (META, LETTER_F)), ('Meta+Shift+F', (META, SHIFT, LETTER_F)),
                         ('Meta+!', (META, SHIFT, ONE)), ('Meta++', (META, SHIFT, EQUAL)),
                         ('Meta+,', (META, COMMA)), ('Meta+Shift+Tab', (META, SHIFT, TAB))]
                register(*(combo for combo, _ in cases))
                for index, (combo, codes) in enumerate(cases):
                    # KWin takes the keys over a moment after the reply.
                    for _ in range(5):
                        fired.write_text('')
                        press(*codes)
                        if wait_for(lambda: fired.read_text(), None, 1):
                            break
                    assert fired.read_text().split() == [f'test{index}'], (combo, fired.read_text())
                print('shortcut keys: letters, symbols, comma, plus and Shift+Tab fire')
                return 0
            except BaseException:
                log.flush()
                print((root / 'log').read_text()[-3000:])
                raise
            finally:
                for child in reversed(children):
                    child.kill()
                    child.wait()


if __name__ == '__main__':
    sys.exit(main())
