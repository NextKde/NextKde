"""VM-only checks for GTK 4 observer dependencies and fresh-process loading."""
from pathlib import Path
import re
import subprocess
import sys


def check_dependencies(observer, env, output):
    dynamic = subprocess.check_output(['readelf', '-d', str(observer)], text=True)
    (output / 'observer-dynamic.txt').write_text(dynamic)
    needed = re.findall(r'\(NEEDED\).*\[(.+?)\]', dynamic)
    assert all(name in ('libc.so.6', 'libdl.so.2') for name in needed), needed

    for mode in ('no-gtk', 'gtk-uninitialized'):
        probe(observer, env, output, mode, expected=True, trace=True)


def probe(observer, env, output, mode, *, expected, trace=False):
    probe_env = dict(env)
    probe_env.pop('LD_DEBUG_OUTPUT', None)
    if trace:
        probe_env['LD_DEBUG'] = 'bindings'
    result = subprocess.run([sys.executable, str(Path(__file__).resolve()), mode,
                             str(observer), str(int(expected))],
                            env=probe_env, text=True, capture_output=True, timeout=15)
    (output / f'preload-{mode}-{int(expected)}.log').write_text(result.stderr)
    result.check_returncode()
    if trace:
        names = {str(observer), str(observer.resolve())}
        bindings = [line for line in result.stderr.splitlines()
                    if any('binding file ' + name + ' ' in line for name in names)]
        assert bindings, 'Loader trace did not include the observer'
        assert not any(re.search(r'/lib(?:gtk|gdk|gio|gobject|glib|wayland|X11)', line)
                       for line in bindings), bindings


if __name__ == '__main__':
    import ctypes

    mode, observer, expected = sys.argv[1:]
    if mode != 'no-gtk':
        gtk = ctypes.CDLL('libgtk-4.so.1')
        if mode == 'gtk-initialized':
            assert gtk.gtk_init_check(), 'GTK 4 could not open the VM display'
        else:
            assert not gtk.gtk_is_initialized()
    maps = Path('/proc/self/maps').read_text()
    assert ('libgtk-4.so' in maps) == (mode != 'no-gtk'), mode
    assert (str(Path(observer).resolve()) in maps) == bool(int(expected)), mode
