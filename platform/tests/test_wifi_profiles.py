#!/usr/bin/env python3
"""Networks with several saved profiles, against a stand-in NetworkManager and nmcli."""
import json, os, pathlib, socket, subprocess, sys, tempfile, time

NM = 'org.freedesktop.NetworkManager'
ROOT = '/org/freedesktop/NetworkManager'
VOLATILE = 4
# (ssid, uuid, last connected, flags). The first "Cafe" is a mistyped password.
PROFILES = [
    ('Cafe', 'mistyped', 0, 0),
    ('Cafe', 'older', 100, 0),
    ('Cafe', 'latest', 200, 0),
    ('Office', 'never-connected', 0, 0),
    ('Hotel', 'trial', 300, VOLATILE),
]

if sys.argv[1] == '--serve':
    import dbus, dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    DBusGMainLoop(set_as_default=True)
    name = dbus.service.BusName(NM, dbus.SystemBus())

    def trace(*call):
        print(json.dumps(call), flush=True)

    class Object(dbus.service.Object):
        def __init__(self, path, properties):
            super().__init__(name, path)
            self.properties = properties

        @dbus.service.method('org.freedesktop.DBus.Properties', in_signature='s', out_signature='a{sv}')
        def GetAll(self, interface):
            return dbus.Dictionary(self.properties, signature='sv')

    class Profile(Object):
        def __init__(self, index):
            self.ssid, self.uuid, self.used, flags = PROFILES[index]
            super().__init__(f'{ROOT}/Settings/{index}',
                             {'Flags': dbus.UInt32(flags), 'VersionId': dbus.UInt64(1)})

        @dbus.service.method(NM + '.Settings.Connection', out_signature='a{sa{sv}}')
        def GetSettings(self):
            return {'connection': {'id': self.ssid, 'uuid': self.uuid, 'type': '802-11-wireless',
                                   'timestamp': dbus.UInt64(self.used)},
                    '802-11-wireless': {'ssid': dbus.ByteArray(self.ssid.encode())},
                    '802-11-wireless-security': {'key-mgmt': 'wpa-psk'}}

        @dbus.service.method(NM + '.Settings.Connection', in_signature='a{sa{sv}}ua{sv}', out_signature='a{sv}')
        def Update2(self, settings, flags, arguments):
            trace('update', self.uuid, settings['802-11-wireless-security']['psk'])
            return dbus.Dictionary({}, signature='sv')

    class Manager(Object):
        @dbus.service.method(NM, out_signature='ao')
        def GetDevices(self):
            return [ROOT + '/Devices/1']

        @dbus.service.method(NM, in_signature='ooo', out_signature='o')
        def ActivateConnection(self, connection, device, target):
            trace('activate', PROFILES[int(connection.rsplit('/', 1)[1])][1])
            return ROOT + '/Active/1'

        @dbus.service.method(NM, in_signature='a{sa{sv}}ooa{sv}', out_signature='ooa{sv}')
        def AddAndActivateConnection2(self, settings, device, target, options):
            return ROOT + '/Settings/0', ROOT + '/Active/1', dbus.Dictionary({}, signature='sv')

    class Settings(dbus.service.Object):
        @dbus.service.method(NM + '.Settings', out_signature='ao')
        def ListConnections(self):
            return [f'{ROOT}/Settings/{index}' for index in range(len(PROFILES))]

    objects = [Manager(ROOT, {}), Settings(name, ROOT + '/Settings'),
               Object(ROOT + '/Devices/1', {'DeviceType': dbus.UInt32(2), 'Interface': 'wlan0'}),
               Object(ROOT + '/Active/1', {'State': dbus.UInt32(2)})]
    objects += [Profile(index) for index in range(len(PROFILES))]
    trace('ready')
    GLib.MainLoop().run()

with tempfile.TemporaryDirectory(prefix='kos-wifi-', dir='/tmp') as directory:
    root = pathlib.Path(directory)
    nmcli = root / 'nmcli'
    nmcli.write_text("#!/bin/sh\nprintf ' :Cafe:80:WPA2\\n :Office:60:WPA2\\n :Hotel:40:WPA2\\n'\n")
    nmcli.chmod(0o755)
    (root / 'runtime').mkdir(mode=0o700)
    env = dict(os.environ, PATH=directory + ':' + os.environ['PATH'],
               XDG_RUNTIME_DIR=str(root / 'runtime'), QT_QPA_PLATFORM='offscreen')
    log = open(root / 'daemon.log', 'w+')
    processes = []

    def start(*command, **options):
        processes.append(subprocess.Popen(command, env=env, text=True, **options))
        return processes[-1]

    try:
        bus = start('dbus-daemon', '--session', '--nofork', '--nopidfile', '--print-address=1',
                    stdout=subprocess.PIPE)
        env['DBUS_SYSTEM_BUS_ADDRESS'] = bus.stdout.readline().strip()
        manager = start(sys.executable, __file__, '--serve', stdout=subprocess.PIPE)
        assert json.loads(manager.stdout.readline()) == ['ready']
        daemon = start('dbus-run-session', '--', str(pathlib.Path(sys.argv[1]).resolve()), 'daemon',
                       stdout=log, stderr=log)
        path = root / 'runtime/kos-platform.sock'
        deadline = time.monotonic() + 15
        while not path.exists() and time.monotonic() < deadline:
            assert daemon.poll() is None, (root / 'daemon.log').read_text()
            time.sleep(.05)
        client = socket.socket(socket.AF_UNIX)
        client.settimeout(15)
        client.connect(str(path))
        replies = client.makefile('r')

        def request(operation, **payload):
            client.sendall(json.dumps({'version': 1, 'requestId': operation, 'operation': operation,
                                       'payload': dict(payload, device='wlan0')}).encode() + b'\n')
            while True:
                reply = json.loads(replies.readline())
                if reply.get('requestId') == operation:
                    return reply

        rows = {row['ssid']: row for row in request('network.scan')['result']['networks']}
        assert rows['Cafe']['savedProfileUuid'] == 'latest', rows
        assert rows['Office']['savedProfileUuid'] == 'never-connected', rows
        assert rows['Hotel']['savedProfileUuid'] == '', rows

        saved = {key: rows['Cafe'][key] for key in ('ssid', 'keyManagement', 'savedProfileUuid')}
        reply = request('network.connect', **saved)
        assert reply['ok'], reply
        assert json.loads(manager.stdout.readline()) == ['activate', 'latest']
        # Changing the password must leave the other profiles alone.
        reply = request('network.connect', password='new password', **saved)
        assert reply['ok'], reply
        assert json.loads(manager.stdout.readline()) == ['update', 'latest', 'new password']
        print('Wi-Fi profiles: passed')
    finally:
        for process in reversed(processes):
            process.terminate()
            process.wait(10)
