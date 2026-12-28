#!/usr/bin/env python3
"""input.paste picks the shortcut of the target, on a private bus with a stand-in for the KWin effect."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

WINDOW = '{11111111-1111-1111-1111-111111111111}'

if '--serve' in sys.argv:
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    root = Path(os.environ['PASTE_FIXTURE'])

    def record(*args):
        with (root / 'trace').open('a') as trace:
            trace.write(json.dumps(args) + '\n')

    # The effect of the last release, which KWin keeps until the next login.
    class OldEffect(dbus.service.Object):
        @dbus.service.method('org.kos.KWin.ContextMenuInput', in_signature='s', out_signature='b')
        def paste(self, window):
            record('paste', str(window))
            return True

    class Effect(OldEffect):
        @dbus.service.method('org.kos.KWin.ContextMenuInput', in_signature='s', out_signature='b')
        def pasteIntoTerminal(self, window):
            record('pasteIntoTerminal', str(window))
            return True

    name = dbus.service.BusName('org.kde.KWin', bus)
    effect = (OldEffect if '--old' in sys.argv else Effect)(bus, '/KOSContextMenuInput')
    (root / 'ready').touch()
    GLib.MainLoop().run()
    sys.exit()

if '--session' not in sys.argv:
    for arguments in ([], ['--old']):
        subprocess.run(['dbus-run-session', '--', sys.executable, __file__, sys.argv[1],
                        '--session', *arguments], check=True)
    print('PASS: Ctrl+V for windows, Ctrl+Shift+V for terminals, nothing for an effect that does not know it')
    sys.exit()

with tempfile.TemporaryDirectory(prefix='kos-paste-', dir='/tmp') as directory:
    root = Path(directory)
    for name in ('runtime', 'config', 'state'):
        (root / name).mkdir(mode=0o700)
    (root / 'trace').touch()
    env = dict(os.environ, PASTE_FIXTURE=str(root), HOME=str(root),
               XDG_RUNTIME_DIR=str(root / 'runtime'), XDG_CONFIG_HOME=str(root / 'config'),
               XDG_STATE_HOME=str(root / 'state'), KOS_PLATFORM_SOCKET=str(root / 'runtime/socket'),
               QT_QPA_PLATFORM='offscreen', DISPLAY='', WAYLAND_DISPLAY='')
    old = ['--old'] if '--old' in sys.argv else []
    processes = []
    with (root / 'log').open('w+') as log:
        def start(command, path):
            processes.append(subprocess.Popen(command, env=env, stdout=log, stderr=log))
            deadline = time.monotonic() + 15
            while not path.exists():
                if time.monotonic() >= deadline or processes[-1].poll() is not None:
                    log.seek(0)
                    raise AssertionError(log.read())
                time.sleep(.01)

        try:
            start([sys.executable, __file__, '--serve', *old], root / 'ready')
            start([sys.argv[1], 'daemon'], root / 'runtime/socket')
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(10)
                client.connect(str(root / 'runtime/socket'))
                stream = client.makefile('r')

                def paste(**payload):
                    client.sendall((json.dumps({'version': 1, 'requestId': 'paste', 'operation': 'input.paste',
                                                'payload': {'expectedWindowId': WINDOW, **payload}}) + '\n').encode())
                    while True:
                        reply = json.loads(stream.readline())
                        if reply.get('requestId') == 'paste':
                            return reply

                assert paste()['ok'] and paste(terminal=False)['ok']
                terminal = paste(terminal=True)
                assert terminal['ok'] is not bool(old), terminal
                trace = [json.loads(line) for line in (root / 'trace').read_text().splitlines()]
                expected = [['paste', WINDOW]] * 2 + ([] if old else [['pasteIntoTerminal', WINDOW]])
                assert trace == expected, trace
        finally:
            for process in processes:
                process.terminate()
            for process in processes:
                process.wait(10)
