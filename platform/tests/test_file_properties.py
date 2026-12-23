#!/usr/bin/env python3
"""Exercise the real daemon against a modal FileManager1 on a private bus."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

if '--serve' in sys.argv:
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    name = dbus.service.BusName('org.freedesktop.FileManager1', bus)
    pending = []
    class Manager(dbus.service.Object):
        @dbus.service.method('org.freedesktop.FileManager1', in_signature='ass',
                             out_signature='', async_callbacks=('reply', 'error'))
        def ShowItemProperties(self, uris, startup, reply, error):
            with open(os.environ['KOS_PROPERTIES_TRACE'], 'a') as output:
                output.write(json.dumps({'uris': list(uris), 'startupId': str(startup)}) + '\n')
            pending.append((reply, error))  # Keep the native dialog open indefinitely.
        @dbus.service.method('org.freedesktop.FileManager1', in_signature='ass', out_signature='')
        def ShowItems(self, uris, startup):
            with open(os.environ['KOS_PROPERTIES_TRACE'], 'a') as output:
                output.write(json.dumps({'revealed': list(uris)}) + '\n')
    manager = Manager(bus, '/org/freedesktop/FileManager1')
    Path(os.environ['KOS_PROPERTIES_READY']).touch()
    GLib.MainLoop().run()
    raise SystemExit()

if '--session' not in sys.argv:
    with tempfile.TemporaryDirectory(prefix='kos-properties-bus-', dir='/tmp') as directory:
        config = Path(directory) / 'bus.conf'
        config.write_text('<busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen>'
                          '<policy context="default"><allow send_destination="*"/>'
                          '<allow receive_sender="*"/><allow own="*"/></policy></busconfig>')
        subprocess.run(['dbus-run-session', '--config-file=' + str(config), '--',
                        sys.executable, __file__, sys.argv[1], '--session'], check=True)
    raise SystemExit()

with tempfile.TemporaryDirectory(prefix='kos-properties-', dir='/tmp') as directory:
    root = Path(directory)
    runtime = root / 'runtime'
    runtime.mkdir(mode=0o700)
    first = root / '中文 space #1.txt'
    first.write_text('properties')
    folder = root / 'folder'
    folder.mkdir()
    launcher = root / 'app.desktop'
    launcher.write_text('[Desktop Entry]\nType=Application\nName=Properties test\nExec=false\n')
    link = root / 'shortcut.desktop'
    link.symlink_to(launcher.name)
    broken = root / 'broken-link'
    broken.symlink_to('missing')
    trace, ready = root / 'trace', root / 'ready'
    env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM='offscreen',
               QT_QUICK_BACKEND='software', KOS_PLATFORM_SOCKET=str(runtime / 'kos-platform.sock'),
               DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'],
               KOS_PROPERTIES_TRACE=str(trace), KOS_PROPERTIES_READY=str(ready))
    for key in ('CONFIG', 'DATA', 'STATE', 'CACHE'):
        env['XDG_' + key + '_HOME'] = str(root / key.lower())
    processes = []
    with (root / 'log').open('w+') as log:
        def wait_for(predicate):
            deadline = time.monotonic() + 15
            while not predicate():
                if time.monotonic() >= deadline or any(p.poll() is not None for p in processes):
                    log.seek(0)
                    raise AssertionError(log.read())
                time.sleep(.02)
        try:
            processes.append(subprocess.Popen([sys.argv[1], 'daemon'], env=env, stdout=log, stderr=log))
            wait_for(lambda: (runtime / 'kos-platform.sock').exists())
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(3)
                client.connect(str(runtime / 'kos-platform.sock'))
                stream = client.makefile('r')
                def request(op='file.properties', **payload):
                    client.sendall((json.dumps({'version': 1, 'requestId': 'properties-test',
                                                'operation': op, 'payload': payload}) + '\n').encode())
                    for line in stream:
                        result = json.loads(line)
                        if result.get('requestId') == 'properties-test':
                            return result
                    raise AssertionError('daemon disconnected')
                capabilities = request('platform.ping')['result']['capabilities']
                assert {'file.properties', 'file.search', 'file.reveal'}.issubset(capabilities)
                for payload in ({}, {'query': None}, {'query': 'a', 'limit': 0},
                                {'query': 'x' * 513}, {'query': 'x', 'limit': 65}):
                    result = request('file.search', **payload)
                    assert not result['ok'] and result['error']['code'] == 'invalid-payload', result
                assert not request('file.reveal', path='relative')['ok']
                for value in (None, [], 'path', [str(first)] * 257):
                    result = request(paths=value)
                    assert not result['ok'] and result['error']['code'] == 'invalid-payload', result
                for value in (['relative'], [first.as_uri()], [str(root / 'missing')],
                              [str(first), 42], [str(first) + '\0suffix']):
                    result = request(paths=value)
                    assert not result['ok'] and result['error']['code'] == 'invalid-path', result
                result = request(paths=[str(first)])
                assert not result['ok'] and result['error']['code'] == 'properties-unavailable', result
                processes.append(subprocess.Popen([sys.executable, __file__, '--serve'],
                                                  env=env, stdout=log, stderr=log))
                wait_for(ready.exists)
                for index, paths in enumerate(([first], [folder], [launcher], [link], [broken],
                                                [first, folder, first])):
                    result = request(paths=[str(p) for p in paths], startupId='activation-token')
                    assert result['ok'] and result['result']['queued'], result
                    wait_for(lambda: trace.exists() and len(trace.read_text().splitlines()) == index + 1)
                    received = json.loads(trace.read_text().splitlines()[-1])
                    assert received == {'uris': list(dict.fromkeys(p.as_uri() for p in paths)),
                                        'startupId': 'activation-token'}, received
                    assert request('platform.ping')['ok'], 'native dialog blocked the daemon'
                result = request('file.reveal', path=str(first))
                assert result['ok'] and result['result']['queued'], result
                wait_for(lambda: len(trace.read_text().splitlines()) == index + 2)
                assert json.loads(trace.read_text().splitlines()[-1]) == {'revealed': [first.as_uri()]}
                print('File properties: validation, missing provider, escaped URIs, links, selection and nonblocking dispatch passed')
        finally:
            for process in reversed(processes):
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
