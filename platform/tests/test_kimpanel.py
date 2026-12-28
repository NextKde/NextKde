#!/usr/bin/env python3
"""Exercise production takeover against a fake Fcitx/KWin on a private bus."""
import configparser
import dbus
import json
import os
from pathlib import Path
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
    root = Path(os.environ['KIMPANEL_FIXTURE'])
    addons = {'classicui': True, 'kimpanel': False}
    connection = owner = controller = panel_owner = panel = None
    def record(item):
        with (root / 'trace').open('a') as f:
            f.write(json.dumps(item) + '\n')
    class Controller(dbus.service.Object):
        @dbus.service.method('org.fcitx.Fcitx.Controller1', in_signature='a(sb)')
        def SetAddonsState(self, values):
            addons.update({str(k): bool(v) for k, v in values})
            record(dict(addons))
        @dbus.service.method('org.fcitx.Fcitx.Controller1')
        def ReloadConfig(self):
            pass
        @dbus.service.method('org.fcitx.Fcitx.Controller1')
        def Toggle(self):
            record('toggle')
    class Panel(dbus.service.Object):
        @dbus.service.method('org.nextkde.FcitxPanel1', out_signature='u')
        def Version(self):
            if (root / 'wrong-version').exists():
                return 2
            if (root / 'legacy-v3').exists():
                return 3
            if (root / 'legacy-v4').exists():
                return 4
            return 5
        @dbus.service.method('org.nextkde.FcitxPanel1', out_signature='b')
        def NativeUiAvailable(self):
            return True
        @dbus.service.method('org.nextkde.FcitxPanel1', out_signature='b')
        def Active(self):
            return connection.name_has_owner('org.nextkde.InputPanel')
        @dbus.service.method('org.nextkde.FcitxPanel1', in_signature='is', out_signature='a(issbbb)')
        def CandidateActions(self, index, revision):
            if revision == connection.get_unique_name() + '/3':
                (root / 'legacy-v3').touch()
                connection.release_name('org.nextkde.FcitxPanel')
                connection.request_name('org.nextkde.FcitxPanel')
                return [(0, '忘记词汇', '', False, False, False)]
            if int(index) == 1 and revision == connection.get_unique_name() + '/1':
                return [(0, '忘记词汇', '', False, False, False)]
            return []
        @dbus.service.method('org.nextkde.FcitxPanel1', in_signature='iis', out_signature='b')
        def TriggerCandidateAction(self, index, action_id, revision):
            record({'action': [int(index), int(action_id)]})
            return (int(index) == 1 and int(action_id) == 0
                    and revision == connection.get_unique_name() + '/1')
    def start():
        global connection, owner, controller, panel_owner, panel
        connection = dbus.SessionBus(private=True)
        owner = dbus.service.BusName('org.fcitx.Fcitx5', connection)
        controller = Controller(connection, '/controller')
        if not (root / 'missing-adapter').exists():
            panel_owner = dbus.service.BusName('org.nextkde.FcitxPanel', connection)
            panel = Panel(connection, '/org/nextkde/FcitxPanel')
    def poll():
        global connection, owner, controller, panel_owner, panel
        config = configparser.RawConfigParser()
        config.read(root / 'config/kwinrc')
        command = config.get('Wayland', 'InputMethod', fallback='')
        if not command and connection is not None:
            controller.remove_from_connection()
            if panel is not None:
                panel.remove_from_connection()
            panel_owner = panel = None
            owner = None
            connection.close()
            connection = owner = controller = None
        elif command and connection is None:
            start()
        if connection is not None:
            # The bridge no longer restarts Fcitx, so model an absent adapter
            # on the fly instead of waiting for a new fixture process.
            wanted = not (root / 'missing-adapter').exists()
            if wanted and panel is None:
                panel_owner = dbus.service.BusName('org.nextkde.FcitxPanel', connection)
                panel = Panel(connection, '/org/nextkde/FcitxPanel')
            elif not wanted and panel is not None:
                panel.remove_from_connection()
                panel_owner = panel = None
        return True
    start()
    (root / 'ready').touch()
    GLib.timeout_add(10, poll)
    GLib.MainLoop().run()
    sys.exit()

if '--session' not in sys.argv:
    subprocess.run(['dbus-run-session', '--', sys.executable, __file__,
                    sys.argv[1], '--session'], check=True)
    sys.exit()

with tempfile.TemporaryDirectory(prefix='kos-kimpanel-') as directory:
    root = Path(directory)
    (root / 'config').mkdir()
    desktop = root / 'fcitx.desktop'
    desktop.write_text('[Desktop Entry]\nType=Application\nExec=fcitx5\n')
    (root / 'config/kwinrc').write_text('[Wayland]\nInputMethod=' + str(desktop) + '\n')
    (root / 'trace').touch()
    env = dict(os.environ, XDG_CONFIG_HOME=str(root / 'config'),
               KIMPANEL_FIXTURE=str(root), QT_QPA_PLATFORM='offscreen')
    fixture = subprocess.Popen([sys.executable, __file__, '--serve'], env=env)
    try:
        deadline = time.monotonic() + 5
        while not (root / 'ready').exists():
            assert time.monotonic() < deadline and fixture.poll() is None
            time.sleep(.01)
        def run(mode):
            subprocess.run([sys.argv[1], mode], env=env, check=True, timeout=20)
        def trace():
            return [json.loads(line) for line in (root / 'trace').read_text().splitlines()]
        def clear_choice():
            (root / 'config/kos/inputmethod.json').unlink(missing_ok=True)
        def wait_panel_owned(owned):
            bus = dbus.SessionBus()
            deadline = time.monotonic() + 5
            while bus.name_has_owner('org.nextkde.FcitxPanel') != owned:
                assert time.monotonic() < deadline, \
                    'fake Fcitx panel D-Bus ownership did not settle'
                time.sleep(.01)
        run('off')
        assert trace() == [], 'default-off construction changed Fcitx'
        for problem in ('missing-adapter', 'wrong-version'):
            (root / problem).touch()
            wait_panel_owned(problem != 'missing-adapter')
            run('failure')
            assert trace() == [], 'failed adapter negotiation changed Fcitx addons'
            assert not (root / 'config/kos/inputmethod-recovery.json').exists()
            (root / problem).unlink()
            wait_panel_owned(True)
            clear_choice()
        for mode in ('toggle', 'disconnect'):
            run(mode)
            assert trace() == [], 'lease takeover must not rewrite Fcitx addons'
            assert not (root / 'config/kos/inputmethod-recovery.json').exists()
            clear_choice()
        for legacy in ('legacy-v3', 'legacy-v4'):
            (root / legacy).touch()
            run('actions-legacy')
            assert trace() == [], 'legacy negotiation must not call addons or actions'
            (root / legacy).unlink()
            clear_choice()
        run('status')
        deadline = time.monotonic() + 5
        while not trace() and time.monotonic() < deadline:
            time.sleep(.01)
        assert trace() == ['toggle'], 'a click on the button did not switch the input method'
        (root / 'trace').write_text('')
        clear_choice()
        run('actions')
        (root / 'legacy-v3').unlink()
        assert trace() == [{'action': [1, 0]}], 'candidate action was not forwarded to panel adapter'
        (root / 'trace').write_text('')
        clear_choice()
        run('crash')
        assert not (root / 'config/kos/inputmethod-recovery.json').exists(), \
            'takeover must not persist addon state'
        run('recover')
        assert trace() == [], 'recovery without a legacy record changed Fcitx'
        assert not (root / 'config/kos/inputmethod-recovery.json').exists()
        clear_choice()
        (root / 'config/kos').mkdir(parents=True, exist_ok=True)
        (root / 'config/kos/inputmethod-recovery.json').write_text(json.dumps({
            'classicui': True, 'kimpanel': False,
            'kwinInputMethod': str(desktop)}))
        run('off')
        assert trace() == [dict(classicui=True, kimpanel=False)], \
            'legacy recovery record was not applied exactly once'
        assert not (root / 'config/kos/inputmethod-recovery.json').exists()
        config = configparser.RawConfigParser()
        config.read(root / 'config/kwinrc')
        assert config['Wayland']['InputMethod'] == str(desktop)
        print('PASS: status of the input method, toggle, default-off, incompatible adapter rollback, lease-only toggle, Shell loss, no crash residue, one-shot legacy addon recovery')
    finally:
        fixture.terminate()
        fixture.wait(timeout=5)
