#!/usr/bin/env python3
"""Wi-Fi that is connected next to a cable, with a fake NetworkManager on a private bus."""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time

NM = 'org.freedesktop.NetworkManager'
ROOT = '/org/freedesktop/NetworkManager'

if '--serve' in sys.argv:
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    name = dbus.service.BusName(NM, bus)
    state = Path(os.environ['NETWORK_FIXTURE'])

    class Node(dbus.service.Object):
        def __init__(self, path, properties):
            super().__init__(bus, path)
            self.properties = properties

        @dbus.service.method('org.freedesktop.DBus.Properties', in_signature='s', out_signature='a{sv}')
        def GetAll(self, interface):
            return self.properties(interface.rsplit('.', 1)[-1])

        @dbus.service.method(NM, out_signature='ao')
        def GetDevices(self):
            return [dbus.ObjectPath(f'{ROOT}/Devices/{n}') for n in (1, 2)]

    def path(suffix):
        return dbus.ObjectPath(ROOT + suffix)

    def device(number, kind, interface):
        def properties(asked):
            connected = kind == 1 or 'wifi' in state.read_text()
            if asked == 'Wireless':
                return {'ActiveAccessPoint': path('/AccessPoint/1') if connected else dbus.ObjectPath('/')}
            return {'DeviceType': dbus.UInt32(kind), 'Interface': interface,
                    'State': dbus.UInt32(100 if connected else 30),
                    'ActiveConnection': path(f'/Active/{number}') if connected else dbus.ObjectPath('/'),
                    'Ip4Config': path(f'/Ip/{number}') if connected else dbus.ObjectPath('/')}
        return properties

    def access_point(_):
        hidden = 'hidden' in state.read_text()
        return {'Ssid': dbus.ByteArray(b'' if hidden else 'Café'.encode()), 'Strength': dbus.Byte(63)}

    nodes = [Node(ROOT, lambda _: {'NetworkingEnabled': True, 'WirelessEnabled': True,
                                   'Connectivity': dbus.UInt32(4), 'PrimaryConnection': path('/Active/1')}),
             Node(f'{ROOT}/Devices/1', device(1, 1, 'enp1')), Node(f'{ROOT}/Devices/2', device(2, 2, 'wlan0')),
             Node(f'{ROOT}/AccessPoint/1', access_point)]
    for n, title in ((1, 'Cable'), (2, 'Hidden profile')):
        nodes.append(Node(f'{ROOT}/Active/{n}', lambda _, title=title: {'Id': title}))
        nodes.append(Node(f'{ROOT}/Ip/{n}', lambda _, n=n: {'AddressData': dbus.Array(
            [dbus.Dictionary({'address': f'192.0.2.{n}'}, signature='sv')], signature='a{sv}')}))
    print('ready', flush=True)
    GLib.MainLoop().run()
    sys.exit()

binary = str(Path(sys.argv[1]).resolve())
with tempfile.TemporaryDirectory(prefix='kos-net-', dir='/tmp') as directory:
    root = Path(directory)
    state = root / 'state'
    state.write_text('wifi')
    nmcli = root / 'nmcli'
    nmcli.write_text('#!/bin/sh\n[ "$*" = "device disconnect wlan0" ] && echo cable >"$NETWORK_FIXTURE"\nexit 0\n')
    nmcli.chmod(0o755)
    runtime = root / 'runtime'
    runtime.mkdir(mode=0o700)
    env = dict(os.environ, PATH=f'{root}:{os.environ["PATH"]}', NETWORK_FIXTURE=str(state),
               XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM='offscreen')
    children = []
    try:
        bus = subprocess.Popen([shutil.which('dbus-daemon'), '--session', '--nofork', '--nopidfile',
                                '--print-address=1'], stdout=subprocess.PIPE, text=True)
        children.append(bus)
        env['DBUS_SYSTEM_BUS_ADDRESS'] = bus.stdout.readline().strip()
        fake = subprocess.Popen([sys.executable, __file__, '--serve'], env=env, stdout=subprocess.PIPE, text=True)
        children.append(fake)
        assert fake.stdout.readline().strip() == 'ready'
        children.append(subprocess.Popen(['dbus-run-session', '--', binary, 'daemon'], env=env,
                                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        endpoint = runtime / 'kos-platform.sock'
        deadline = time.monotonic() + 15
        while not endpoint.exists():
            assert time.monotonic() < deadline, 'the daemon did not start'
            time.sleep(.05)
        client = socket.socket(socket.AF_UNIX)
        client.settimeout(10)
        client.connect(str(endpoint))
        stream = client.makefile('r')

        def call(operation, **payload):
            client.sendall((json.dumps({'version': 1, 'requestId': operation, 'operation': operation,
                                        'payload': payload}) + '\n').encode())
            while True:
                reply = json.loads(stream.readline())
                if reply.get('requestId') == operation:
                    assert reply['ok'], reply
                    return reply['result']

        def network():
            result = call('network.refresh')
            assert result['connectionType'] == 'ethernet' and result['deviceName'] == 'enp1', result
            assert result['ssid'] == '' and result['ipv4'] == '192.0.2.1', result
            return result['wifiDeviceName'], result['wifiSsid'], result['wifiSignalStrength']

        # The cable is the active connection, and Wi-Fi still has a network.
        assert network() == ('wlan0', 'Café', 63), network()
        # A disconnect clears the cached answer, so this also reads the new state.
        call('network.disconnect', device='wlan0')
        assert network() == ('wlan0', '', -1), network()
        # A hidden network has no name in its access point. The profile has one.
        state.write_text('wifi hidden')
        call('network.disconnect', device='enp1')
        assert network() == ('wlan0', 'Hidden profile', 63), network()
        print('network: Wi-Fi beside a cable, its disconnect and a hidden network passed')
    finally:
        for child in reversed(children):
            child.terminate()
            child.wait(timeout=5)
