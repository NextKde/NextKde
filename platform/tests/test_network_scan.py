#!/usr/bin/env python3
"""What network.scan makes of nmcli's list. Uses a stand-in nmcli and a private bus."""
import json, os, pathlib, shutil, socket, subprocess, sys, tempfile, time

binary = str(pathlib.Path(sys.argv[1]).resolve())
ROWS = [
    r" :Plain:70:",
    r" :Cafe:80:OWE",
    r" :Cafe old:60:OWE-TM",
    r"*:Home:90:WPA2 WPA3",
    r" :Office:50:WPA2 802.1X",
    r" :With\: colon:40:WPA3",
    r" ::30:WPA2",
]
with tempfile.TemporaryDirectory(prefix='kos-scan-', dir='/tmp') as directory:
    root = pathlib.Path(directory)
    nmcli = root / 'nmcli'
    nmcli.write_text('#!/bin/sh\ncase "$*" in\n'
                     '*"connection show"*) echo "uuid-home:802-11-wireless:Home";;\n'
                     '*"wifi list"*) cat "%s";;\nesac\n' % (root / 'rows'))
    nmcli.chmod(0o755)
    (root / 'rows').write_text('\n'.join(ROWS) + '\n')
    runtime = root / 'runtime'
    runtime.mkdir(mode=0o700)
    env = dict(os.environ, PATH=directory + ':' + os.environ['PATH'],
               XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM='offscreen')
    bus = subprocess.Popen([shutil.which('dbus-daemon'), '--session', '--nofork', '--nopidfile',
                            '--print-address=1'], stdout=subprocess.PIPE, text=True)
    env['DBUS_SYSTEM_BUS_ADDRESS'] = bus.stdout.readline().strip()
    log = open(root / 'daemon.log', 'w+')
    daemon = subprocess.Popen(['dbus-run-session', '--', binary, 'daemon'], env=env,
                              stdout=log, stderr=log)
    try:
        path = runtime / 'kos-platform.sock'
        deadline = time.monotonic() + 15
        while not path.exists() and time.monotonic() < deadline:
            assert daemon.poll() is None, (root / 'daemon.log').read_text()
            time.sleep(.05)
        client = socket.socket(socket.AF_UNIX)
        client.settimeout(15)
        client.connect(str(path))
        client.sendall(b'{"version":1,"requestId":"1","operation":"network.scan",'
                       b'"payload":{"device":"wlan0"}}\n')
        stream = client.makefile('r')
        while True:
            reply = json.loads(stream.readline())
            if reply.get('requestId') == '1':
                break
        assert reply['ok'], reply
        networks = {item['ssid']: item for item in reply['result']['networks']}
        assert set(networks) == {'Plain', 'Cafe', 'Cafe old', 'Home', 'Office', 'With: colon'}, networks
        assert reply['result']['networks'][0]['ssid'] == 'Home', 'the connected network comes first'

        def row(ssid):
            item = networks[ssid]
            return item['secured'], item['enterprise'], item['security'], item['keyManagement']

        assert row('Plain') == (False, False, '', ''), networks
        # Enhanced Open has no password to ask for. Only the encrypted half
        # needs a key management of its own.
        assert row('Cafe') == (False, False, '', 'owe'), networks
        assert row('Cafe old') == (False, False, '', ''), networks
        assert row('Home') == (True, False, 'WPA2 WPA3', ''), networks
        assert networks['Home']['savedProfileUuid'] == 'uuid-home'
        assert row('Office') == (True, True, 'WPA2 802.1X', ''), networks
        assert row('With: colon') == (True, False, 'WPA3', ''), networks
        print('network scan: passed')
    finally:
        daemon.terminate()
        daemon.wait(10)
        bus.terminate()
        bus.wait(10)
