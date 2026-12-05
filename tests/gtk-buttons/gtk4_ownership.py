#!/usr/bin/env python3
"""VM-only: unregistered GTK 4 windows release/reclaim the legacy overlay."""
import ctypes
import gi
import json
import subprocess
import sys
import time

gi.require_version('Gtk', '4.0')
from gi.repository import Gtk, GLib

APP_ID = 'org.nextkde.Gtk4Ownership'
GLib.set_prgname(APP_ID)


gtk = ctypes.CDLL('libgtk-4.so.1', mode=ctypes.RTLD_GLOBAL)
present = ctypes.CDLL(None).gtk_window_present
present.argtypes = [ctypes.c_void_p]
present.restype = None
capsule_pointer = ctypes.pythonapi.PyCapsule_GetPointer
capsule_pointer.argtypes = [ctypes.py_object, ctypes.c_char_p]
capsule_pointer.restype = ctypes.c_void_p


class Window(Gtk.Window):
    def __init__(self):
        super().__init__(title='GTK 4 automatic ownership fixture')
        self.set_default_size(550, 300)
        self.header = Gtk.HeaderBar()
        self.header.set_show_title_buttons(True)
        self.set_titlebar(self.header)
        self.set_child(Gtk.Label(label='No per-application adaptation rule'))
        present(capsule_pointer(self.__gpointer__, None))


step = 0
started = time.monotonic()
failed = False
expect_overlay = '--expect-overlay' in sys.argv


def state():
    return json.loads(subprocess.check_output(
        ['qdbus6', 'org.kde.KWin', '/Effects', 'org.kde.kwin.Effects.debug',
         'kos_bridge', 'window-controls'], text=True))


def tick():
    global step, started, failed
    try:
        windows = [w for w in state()['windows']
                   if APP_ID.lower() in w['windowClass'].lower()]
        if not windows:
            assert time.monotonic() - started < 8, state()
            return True
        item = windows[0]
        owned = item['declared'] or item['nativeControls']
        expected = False if expect_overlay else step != 1
        if (owned != expected or (expected and item.get('painted'))
                or (not expected and not item.get('painted'))):
            assert time.monotonic() - started < 8, item
            return True
        if expected:
            assert not item.get('sampling') and not item.get('intercepting'), item
        print(json.dumps({'step': step, 'state': item}), flush=True)
        if expect_overlay:
            # Negative control: without the observer the overlay must stay.
            window.destroy()
            loop.quit()
            return False
        if step == 0:
            window.header.set_show_title_buttons(False)
        elif step == 1:
            window.header.set_show_title_buttons(True)
        else:
            window.destroy()
            loop.quit()
            return False
        step += 1
        started = time.monotonic()
    except Exception as error:  # noqa: BLE001 - the fixture reports every failure.
        print(repr(error), file=sys.stderr, flush=True)
        failed = True
        loop.quit()
        return False
    return True


Gtk.init()
loop = GLib.MainLoop()
window = Window()
GLib.timeout_add(150, tick)
loop.run()
sys.exit(1 if failed else 0)
