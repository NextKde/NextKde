#!/usr/bin/env python3
"""Real daemon search scope, validation and preference persistence on an isolated bus."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

if '--session' not in sys.argv:
    with tempfile.TemporaryDirectory(prefix='kos-search-bus-') as directory:
        config = Path(directory) / 'bus.conf'
        config.write_text('<busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen>'
                          '<policy context="default"><allow send_destination="*"/>'
                          '<allow receive_sender="*"/><allow own="*"/></policy></busconfig>')
        subprocess.run(['dbus-run-session', '--config-file=' + str(config), '--',
                        sys.executable, __file__, sys.argv[1], '--session'], check=True)
    raise SystemExit()

with tempfile.TemporaryDirectory(prefix='kos-search-protocol-') as directory:
    root = Path(directory)
    runtime = root / 'runtime'
    runtime.mkdir(mode=0o700)
    folders = [root / 'documents', root / 'relocated']
    for index, folder in enumerate(folders):
        folder.mkdir()
        (folder / f'fixture-{index}.txt').write_text('fixture')
    env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM='offscreen',
               QT_QUICK_BACKEND='software', KOS_PLATFORM_SOCKET=str(runtime / 'platform.sock'),
               DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
    for key in ('CONFIG', 'DATA', 'STATE', 'CACHE'):
        env['XDG_' + key + '_HOME'] = str(root / key.lower())
    with (root / 'daemon.log').open('w+') as log:
        for iteration in range(2):
            process = subprocess.Popen([sys.argv[1], 'daemon'], env=env, stdout=log, stderr=log)
            try:
                deadline = time.monotonic() + 10
                while not Path(env['KOS_PLATFORM_SOCKET']).exists():
                    assert process.poll() is None and time.monotonic() < deadline
                    time.sleep(.02)
                with socket.socket(socket.AF_UNIX) as client:
                    client.settimeout(5)
                    client.connect(env['KOS_PLATFORM_SOCKET'])
                    stream = client.makefile('r')
                    serial = 0
                    def call(operation, **payload):
                        global serial
                        serial += 1
                        request_id = str(serial)
                        client.sendall((json.dumps(dict(version=1, requestId=request_id,
                            operation=operation, payload=payload)) + '\n').encode())
                        for line in stream:
                            reply = json.loads(line)
                            if reply.get('requestId') == request_id:
                                return reply
                        raise AssertionError('daemon disconnected')
                    def names():
                        reply = call('file.search', query='type:file')
                        assert reply['ok'], reply
                        return [item['name'] for item in reply['result']['items']]
                    state = call('file.search.settings.get')
                    assert state['ok'], state
                    if iteration:
                        assert state['result']['folders'] == [str(folders[1])], state
                        assert names() == ['fixture-1.txt']
                        continue
                    assert state['result']['useDefaultRoots']
                    capabilities = call('platform.ping')['result']['capabilities']
                    assert {'file.search', 'file.search.settings.get', 'file.search.settings.set'}.issubset(capabilities)
                    for payload in ({}, {'query': 7}, {'query': 'a\0b'}, {'query': 'x' * 513},
                                    {'query': 'x', 'limit': 0}, {'query': 'x', 'limit': 65},
                                    {'query': 'x', 'limit': 1.5}):
                        reply = call('file.search', **payload)
                        assert not reply['ok'] and reply['error']['code'] == 'invalid-payload', reply
                    assert call('file.search.settings.set', useDefaultRoots=False,
                                folders=[str(folders[0])])['ok']
                    assert names() == ['fixture-0.txt'], call('file.search', query='type:file')
                    for bad in (['relative'], ['/'], [str(Path.home())], ['/.hidden'], [42],
                                [str(folders[0])] * 33):
                        reply = call('file.search.settings.set', useDefaultRoots=False, folders=bad)
                        assert not reply['ok'], reply
                        assert names() == ['fixture-0.txt'], call('file.search', query='type:file')
                    assert call('file.search.settings.set', useDefaultRoots=False, folders=[])['ok']
                    assert names() == [], 'disabling folders retained old results'
                    assert call('file.search.settings.set', useDefaultRoots=False,
                                folders=[str(folders[1]), str(folders[1])])['ok']
                    assert names() == ['fixture-1.txt']
                    settings = json.loads((root / 'config/NextKde/search.json').read_text())
                    assert settings == {'version': 1, 'useDefaultRoots': False,
                                        'folders': [str(folders[1])]}, settings
            except BaseException:
                log.seek(0)
                print(log.read(), file=sys.stderr)
                raise
            finally:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
                Path(env['KOS_PLATFORM_SOCKET']).unlink(missing_ok=True)
print('PASS: search protocol validation, live scope replacement, disabled search and persistence')
