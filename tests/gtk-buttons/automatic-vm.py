#!/usr/bin/env python3
"""VM-only automatic GTK 3 and GTK 4 ownership on Wayland and XWayland."""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import time

from gtk4_preload import check_dependencies, probe

ROOT = Path(__file__).resolve().parents[2]
GTK_SYNC = [sys.executable, str(ROOT/'tools/integration/gtk-window-buttons.py'),
            'sync', '--glyph-mode', 'always']


def login_env(base, startup):
    env = dict(base)
    for name in ('GTK_MODULES', 'LD_PRELOAD'):
        env[name] = subprocess.check_output(
            ['sh', '-c', f'if [ -f "$1" ]; then . "$1" || exit; fi; printf %s "${{{name}:-}}"',
             'sh', str(startup)], env=base, text=True)
    return env


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--plugin', type=Path)
parser.add_argument('--module', type=Path)
parser.add_argument('--observer', type=Path)
parser.add_argument('--settings', type=Path)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--session', action='store_true')
parser.add_argument('--upgrade', action='store_true')
parser.add_argument('--outer-wayland', action='store_true',
                    help='Nest on WAYLAND_DISPLAY and omit the optional X11 screenshot')
args = parser.parse_args()
out = args.output.resolve()
if not args.session and not args.settings:
    if not args.module or not args.module.is_file():
        parser.error('--module is required without --settings')
    if not args.observer or not args.observer.is_file():
        parser.error('--observer is required without --settings')
if args.settings and not args.settings.is_file():
    parser.error('--settings must name the built Settings binary')
if args.session:
    for backend in ['wayland', 'x11']:
        env = dict(os.environ, GDK_BACKEND=backend, G_DEBUG='fatal-criticals')
        with (out / f'ownership-{backend}.log').open('w') as log:
            subprocess.run([sys.executable, str(ROOT/'tests/gtk-buttons/ownership.py')],
                env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=35)
        with (out / f'gtk4-ownership-{backend}.log').open('w') as log:
            subprocess.run([sys.executable, str(ROOT/'tests/gtk-buttons/gtk4_ownership.py')],
                env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=35)
        # Negative control: the same fixture without the observer must paint.
        without_observer = dict(env, LD_PRELOAD='')
        with (out / f'gtk4-overlay-{backend}.log').open('w') as log:
            subprocess.run([sys.executable, str(ROOT/'tests/gtk-buttons/gtk4_ownership.py'), '--expect-overlay'],
                env=without_observer, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=35)
        with (out / f'native-{backend}.log').open('w') as log:
            subprocess.run([sys.executable, str(ROOT/'tests/gtk-buttons/native_controls.py'), '3.0'],
                env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=25)
        with (out / f'appearance-{backend}.log').open('w') as log:
            subprocess.run([sys.executable, str(ROOT/'tests/gtk-buttons/appearance.py'),
                '--output', str(out/f'appearance-{backend}')], env=env,
                stdout=log, stderr=subprocess.STDOUT, check=True, timeout=20)
    # A real GTK application, with fresh configuration and no saved connections.
    with (out/'remmina.log').open('w') as log:
        app = subprocess.Popen(['remmina'], env=dict(os.environ, GDK_BACKEND='wayland'), stdout=log, stderr=log)
        try:
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                time.sleep(.3)
                state = json.loads(subprocess.check_output(['qdbus6', 'org.kde.KWin', '/Effects',
                    'org.kde.kwin.Effects.debug', 'kos_bridge', 'window-controls'], text=True))
                windows = [w for w in state['windows'] if 'remmina' in w['windowClass'].lower()]
                if windows and any(w['declared'] and not w.get('painted') for w in windows):
                    (out/'remmina-state.json').write_text(json.dumps(state, indent=2))
                    if args.outer_wayland:
                        break
                    sys.path.insert(0, str(ROOT/'tests/cooperative-controls'))
                    from x11_pointer import click
                    time.sleep(3)
                    nested_auth = os.environ.get('XAUTHORITY')
                    try:
                        os.environ['XAUTHORITY'] = os.environ.get('KOS_OUTER_XAUTHORITY', '')
                        click(os.environ.get('KOS_OUTER_DISPLAY', ':0'), point=(20, 400), move_only=True)
                        time.sleep(1)
                        click(os.environ.get('KOS_OUTER_DISPLAY', ':0'), capture_path=str(out/'remmina.png'))
                    finally:
                        if nested_auth is None: os.environ.pop('XAUTHORITY', None)
                        else: os.environ['XAUTHORITY'] = nested_auth
                    break
            else:
                raise AssertionError(state)
        finally:
            app.terminate()
            app.wait(timeout=5)
    # The regression sample from the field: libadwaita's AdwHeaderBar.
    regression = 'SKIPPED: GNOME 2048 host package (gnome-2048) is missing.'
    if shutil.which('gnome-2048'):
        with (out/'2048.log').open('w') as log:
            app = subprocess.Popen(['gnome-2048'], env=dict(os.environ, GDK_BACKEND='wayland'),
                                   stdout=log, stderr=log)
            try:
                deadline = time.monotonic() + 20
                while time.monotonic() < deadline:
                    time.sleep(.3)
                    state = json.loads(subprocess.check_output(['qdbus6', 'org.kde.KWin', '/Effects',
                        'org.kde.kwin.Effects.debug', 'kos_bridge', 'window-controls'], text=True))
                    windows = [w for w in state['windows']
                               if any(k in w['windowClass'].lower()
                                      for k in ('twentyfortyeight', 'gnome-2048'))]
                    if windows and any((w['declared'] or w['nativeControls']) and not w.get('painted')
                                       for w in windows):
                        (out/'2048-state.json').write_text(json.dumps(state, indent=2))
                        regression = 'PASS: GNOME 2048 ownership without an app rule.'
                        break
                else:
                    raise AssertionError(state)
            finally:
                app.terminate()
                app.wait(timeout=5)
    (out/'2048-result.txt').write_text(regression + '\n')
    (out/'ownership-passed').write_text('Wayland, XWayland, GTK 3 and GTK 4 removal/restoration, and Remmina passed without app rules.\n'
                                       + regression + '\n')
else:
    out.mkdir(parents=True, exist_ok=False)
    config = out/'config'
    (config/'kos').mkdir(parents=True)
    (config/'kwinrc').write_text('[org.kde.kdecoration2]\nlibrary=kos_decoration\n[Plugins]\nkos_bridgeEnabled=true\n')
    (config/'kos/window-buttons.json').write_text('{"default":{"glyphMode":"always"}}')
    plugins = out/'plugins/kwin/effects/plugins'
    plugins.mkdir(parents=True)
    shutil.copy2(args.plugin, plugins/'kos_bridge.so')
    env = dict(os.environ, XDG_CONFIG_HOME=str(config), XDG_DATA_HOME=str(out/'data'),
        KOS_OUTER_DISPLAY=os.environ.get('DISPLAY', ':0'),
        KOS_OUTER_XAUTHORITY=os.environ.get('XAUTHORITY', ''),
        QT_FORCE_STDERR_LOGGING='1',
        XDG_CACHE_HOME=str(out/'cache'), GSETTINGS_BACKEND='keyfile', QT_PLUGIN_PATH=str(out/'plugins'))
    if args.outer_wayland:
        outer_display = ['--wayland-display', env.get('WAYLAND_DISPLAY', 'wayland-0')]
        outer_backend = 'wayland'
    else:
        outer_display = ['--x11-display', env.get('DISPLAY', ':0')]
        outer_backend = 'x11'
    preloads = re.split(r'[:\s]+', env.get('LD_PRELOAD', ''))
    observer_name = args.observer.name if args.observer else 'libkos-gtk4-window-controls.so'
    env['LD_PRELOAD'] = ':'.join(path for path in preloads if path and Path(path).name != observer_name)
    setup = dict(env, DBUS_SESSION_BUS_ADDRESS='unix:path=/nonexistent/gtk-auto')
    gtk4_styles = [config/'gtk-4.0'/name for name in ('gtk.css', 'settings.ini')]
    original_styles = [path.read_bytes() if path.exists() else None for path in gtk4_styles]
    if args.upgrade:
        subprocess.run(GTK_SYNC + ['--enabled', 'true'], env=setup, check=True)
        (config/'kos/window-integration.json').write_text('{"originalDecoration":"org.kde.breeze"}')
    if args.settings:
        enable = [str(args.settings.resolve()), '--install-window-defaults']
        disable = [str(args.settings.resolve()), '--restore-window-defaults']
    else:
        enable = GTK_SYNC + ['--enabled', 'true', '--gtk3-module', str(args.module.resolve()),
                             '--gtk4-observer', str(args.observer.resolve())]
        disable = GTK_SYNC + ['--enabled', 'false']
    subprocess.run(enable, env=setup, check=True)
    startup = config/'plasma-workspace/env/kos-gtk-window-controls.sh'
    enabled = login_env(env, startup)
    observers = [Path(path) for path in enabled['LD_PRELOAD'].split(':')
                 if Path(path).name == observer_name]
    assert len(observers) == 1, enabled['LD_PRELOAD']
    observer = observers[0]
    check_dependencies(observer, enabled, out)
    probe(observer, dict(enabled, GDK_BACKEND=outer_backend), out, 'gtk-initialized', expected=True)
    # There must be no application qualification list in either fresh-install path.
    assert not json.loads((config/'kos/window-buttons.json').read_text()).get('rules')
    wrapper = out/'session.sh'
    session = [sys.executable, str(Path(__file__).resolve()), '--session', '--output', str(out)]
    if args.outer_wayland:
        session.append('--outer-wayland')
    wrapper.write_text('#!/bin/sh\nset -e\n. ' + shlex.quote(str(startup)) + '\nexec '
                       + shlex.join(session) + '\n')
    wrapper.chmod(0o700)
    with (out/'kwin.log').open('w') as log:
        subprocess.run(['dbus-run-session', 'kwin_wayland', *outer_display,
            '--xwayland','--socket',f'gtk-auto-{os.getpid()}','--width','1100','--height','760',
            '--no-lockscreen','--no-global-shortcuts','--no-kactivities','--exit-with-session',str(wrapper)],
            env=env, stdout=log, stderr=log, check=True, timeout=240)
    assert (out/'ownership-passed').exists(), (out/'kwin.log').read_text()[-3000:]
    subprocess.run(disable, env=setup, check=True)
    assert [path.read_bytes() if path.exists() else None for path in gtk4_styles] == original_styles
    probe(observer, dict(login_env(env, startup), GDK_BACKEND=outer_backend), out,
          'gtk-initialized', expected=False)
    summary = (out/'ownership-passed').read_text() + 'PASS: GTK 4 preload and style restoration.\n'
    (out/'passed').write_text(summary)
    print(summary, end='')
