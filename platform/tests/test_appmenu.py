#!/usr/bin/env python3
"""Real daemon + fake dbusmenu on a private bus; no desktop applications."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

# Menu label: text to show.
LABELS = {
    '_Open...': 'Open...',
    'Save _As...': 'Save As...',
    'File(_F)': 'File(F)',
    'my__notes.txt': 'my_notes.txt',
    '_1 my__notes__v2.txt': '1 my_notes_v2.txt',
    # Qt marks the access key, but leaves the name as it is.
    '_1 my_notes_v2.txt': '1 my_notes_v2.txt',
}

if '--serve' in sys.argv:
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    name = dbus.service.BusName('org.kos.TestMenu', bus)
    # Also KDE's GTK proxy, silent on the first GetLayout for item 40.
    proxy = dbus.service.BusName('org.kde.plasma.gmenu_dbusmenu_proxy', bus)
    silent = []
    trace = Path(os.environ['KOS_MENU_TRACE'])
    def record(value):
        with trace.open('a') as f:
            f.write(value + '\n')
    class Menu(dbus.service.Object):
        @dbus.service.method('com.canonical.dbusmenu', in_signature='i', out_signature='b')
        def AboutToShow(self, item):
            record('prepare:' + str(item))
            return True
        @dbus.service.method('com.canonical.dbusmenu', in_signature='iias', out_signature='u(ia{sv}av)', async_callbacks=('done', 'failed'))
        def GetLayout(self, item, depth, properties, done, failed):
            record('layout:' + str(item))
            def node(ident, props):
                return dbus.Struct((dbus.Int32(ident), dbus.Dictionary(props, signature='sv'), dbus.Array([], signature='v')), signature='ia{sv}av', variant_level=1)
            if item == 40 and not silent:
                silent.append(done)
                return
            if item == 50:
                toggles = [node(51, {'label': 'Grid', 'toggle-type': 'checkmark', 'toggle-state': dbus.Int32(1)}),
                           node(52, {'label': 'Rulers', 'toggle-type': 'checkmark', 'toggle-state': dbus.Int32(0)}),
                           node(53, {'label': 'Small', 'toggle-type': 'radio', 'toggle-state': dbus.Int32(1)}),
                           node(54, {'label': 'Large', 'toggle-type': 'radio', 'toggle-state': dbus.Int32(0)}),
                           node(55, {'label': 'Zoom In'})]
                done(1, (item, {'label': 'View'}, dbus.Array(toggles, signature='v')))
                return
            if item == 60:
                names = [node(61 + i, {'label': label}) for i, label in enumerate(LABELS)]
                done(1, (item, {'label': 'Open _Recent'}, dbus.Array(names, signature='v')))
                return
            # Children travel inside variants; their nested dictionary must keep
            # a{sv} explicitly rather than letting dbus-python infer a{ss}.
            child = dbus.Struct((dbus.Int32(11), dbus.Dictionary({'label': 'Copy'}, signature='sv'), dbus.Array([], signature='v')), signature='ia{sv}av', variant_level=1)
            done(1, (item, {'label': 'Edit'}, dbus.Array([child], signature='v')))
        @dbus.service.method('com.canonical.dbusmenu', in_signature='isvu', out_signature='', async_callbacks=('done', 'failed'))
        def Event(self, item, event, data, timestamp, done, failed):
            record('event:' + str(event))
            GLib.timeout_add(800, lambda: (done(), False)[1])
            if event == 'opened':
                # An owner that changes the open menu reports it afterwards.
                GLib.timeout_add(900, lambda: (self.LayoutUpdated(2, 0), False)[1])
        @dbus.service.signal('com.canonical.dbusmenu', signature='ui')
        def LayoutUpdated(self, revision, parent):
            pass
    menu = Menu(bus, '/Menu')
    Path(os.environ['KOS_MENU_READY']).touch()
    GLib.MainLoop().run()
    sys.exit()

if '--session' not in sys.argv:
    subprocess.run(['dbus-run-session', '--', sys.executable, __file__, sys.argv[1], '--session'], check=True)
    sys.exit()

with tempfile.TemporaryDirectory(prefix='kos-menu-', dir='/tmp') as directory:
    root = Path(directory)
    runtime = root / 'runtime'
    runtime.mkdir(mode=0o700)
    trace = root / 'trace'
    ready = root / 'ready'
    env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM='offscreen',
               DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'],
               KOS_MENU_TRACE=str(trace), KOS_MENU_READY=str(ready))
    processes = []
    with (root / 'log').open('w+') as log:
        def wait_for(predicate):
            deadline = time.monotonic() + 15
            while not predicate():
                if time.monotonic() >= deadline or any(p.poll() is not None for p in processes):
                    log.seek(0)
                    raise AssertionError(log.read())
                time.sleep(.01)
        try:
            processes.append(subprocess.Popen([sys.executable, __file__, '--serve'], env=env, stdout=log, stderr=log))
            wait_for(ready.exists)
            processes.append(subprocess.Popen([sys.argv[1], 'daemon'], env=env, stdout=log, stderr=log))
            path = runtime / 'kos-platform.sock'
            wait_for(path.exists)
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(10)
                client.connect(str(path))
                stream = client.makefile('r')
                events = []
                def send(ident, op, **payload):
                    payload = dict(dict(service='org.kos.TestMenu', path='/Menu'), **payload)
                    client.sendall((json.dumps(dict(version=1, requestId=ident, operation=op, payload=payload))+'\n').encode())
                def receive():
                    while True:
                        line = stream.readline()
                        if not line:
                            log.flush()
                            log.seek(0)
                            raise AssertionError('daemon disconnected; exits=' + str([p.poll() for p in processes])
                                                 + '\ntrace: ' + trace.read_text() + '\n' + log.read())
                        reply = json.loads(line)
                        if 'requestId' in reply:
                            return reply
                        events.append(reply)
                send('root', 'appmenu.layout', id=0, depth=2)
                assert receive()['ok']
                assert trace.read_text().splitlines() == ['layout:0']
                send('open', 'appmenu.open', id=10)
                wait_for(lambda: 'event:opened' in trace.read_text())
                send('fast', 'test.unknown')
                assert receive()['requestId'] == 'fast', 'opened Event blocked the daemon'
                assert receive()['requestId'] == 'open'
                send('child', 'appmenu.layout', id=10, depth=2)
                reply = receive()
                assert reply['ok'] and reply['result']['items'][0]['label'] == 'Copy', reply
                assert trace.read_text().splitlines() == ['layout:0', 'event:opened', 'prepare:10', 'layout:10']
                deadline = time.monotonic() + 5
                while not any(e.get('event') == 'appmenu.changed' for e in events):
                    assert time.monotonic() < deadline, events
                    send('probe', 'test.unknown')
                    receive()
                    time.sleep(.05)
                changed = next(e for e in events if e.get('event') == 'appmenu.changed')
                assert changed['payload'] == {'service': 'org.kos.TestMenu', 'path': '/Menu'}, changed
                before = trace.read_text().splitlines()
                send('reread', 'appmenu.layout', id=10, depth=2, prepare=False)
                assert receive()['ok']
                assert trace.read_text().splitlines()[len(before):] == ['layout:10'], 're-read must skip AboutToShow'
                # A silent first GetLayout to KDE's GTK proxy is asked again.
                before = trace.read_text().splitlines()
                started = time.monotonic()
                send('silent', 'appmenu.layout', id=40, depth=1, prepare=False,
                     service='org.kde.plasma.gmenu_dbusmenu_proxy')
                reply = receive()
                assert reply['ok'] and reply['result']['items'][0]['label'] == 'Copy', reply
                assert time.monotonic() - started < 1.5, 'waited for the D-Bus timeout'
                assert trace.read_text().splitlines()[len(before):] == ['layout:40', 'layout:40']
                # Check and radio items keep their state, also behind the GTK
                # proxy: only Unity Editor's windows drop toggles.
                for service in ('org.kos.TestMenu', 'org.kde.plasma.gmenu_dbusmenu_proxy'):
                    send('toggles', 'appmenu.layout', id=50, depth=1, prepare=False, service=service)
                    toggles = {i['label']: (i['checkable'], i['checked']) for i in receive()['result']['items']}
                    assert toggles == {'Grid': (True, True), 'Rulers': (True, False), 'Small': (True, True),
                                       'Large': (True, False), 'Zoom In': (False, False)}, (service, toggles)
                send('labels', 'appmenu.layout', id=60, depth=1, prepare=False)
                result = receive()['result']
                assert result['parent']['label'] == 'Open Recent', result
                assert [i['label'] for i in result['items']] == list(LABELS.values()), result
                print('Appmenu: one preparation before layout, root bypass, nonblocking Event, change watch, proxy re-ask, toggles and labels passed')
        finally:
            for process in reversed(processes):
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
