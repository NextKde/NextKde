#!/usr/bin/env python3
"""VM GUI regression: run separately for GTK 3.0 and 4.0 in an isolated desktop."""
import argparse
import ctypes
import json
from pathlib import Path
import sys
import tempfile
import gi

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('version', choices=['3.0', '4.0'])
parser.add_argument('--dark', action='store_true')
parser.add_argument('--adwaita', action='store_true', help='Exercise AdwHeaderBar with GTK 4')
parser.add_argument('--glyph-mode', choices=['always', 'hover'], default='always')
parser.add_argument('--hold', action='store_true', help='Keep the window for compositor screenshots')
parser.add_argument('--kwin-log', type=Path, help='Nested KWin log with minimize-probe.js loaded')
args = parser.parse_args()
if args.adwaita and args.version != '4.0':
    parser.error('--adwaita requires GTK 4')
gi.require_version('Gtk', args.version)
from gi.repository import Gtk, GLib, Gio, Gdk
if args.adwaita:
    gi.require_version('Adw', '1')
    from gi.repository import Adw
    Adw.init()

major = int(args.version[0])
GLib.set_prgname(f'org.nextkde.Gtk{major}Controls')
app = Gtk.Application(application_id=f'org.nextkde.Gtk{major}Controls', flags=Gio.ApplicationFlags.NON_UNIQUE)
errors = []
checks = []
window = None
focus_peer = None
dialog = None
main_header = None
buttons = {}
minimize_events_before = 0
sheet_button = None
sheet_image = None

ACTIVE_LIGHTS = {
    'close': ((255, 95, 87), (224, 68, 62)),
    'minimize': ((254, 188, 46), (222, 161, 35)),
    'maximize': ((40, 200, 64), (26, 171, 41)),
}
BACKDROP_LIGHT = ((154, 154, 158), (130, 130, 134))


def minimize_events():
    return args.kwin_log.read_text().count(f'GTK201_MINIMIZED org.nextkde.Gtk{major}Controls')


def descendants(widget):
    yield widget
    if major == 3 and isinstance(widget, Gtk.Container):
        children = []
        widget.forall(lambda child: children.append(child))
    elif major == 4:
        children = []
        child = widget.get_first_child()
        while child:
            children.append(child)
            child = child.get_next_sibling()
    else:
        children = []
    for child in children:
        yield from descendants(child)


def check(value, label):
    checks.append(label)
    if not value:
        errors.append(label)


def maximized():
    return window.is_maximized()


def render_widget(widget):
    from PIL import Image

    paintable = Gtk.WidgetPaintable.new(widget)
    width, height = widget.get_width(), widget.get_height()
    snapshot = Gtk.Snapshot()
    paintable.snapshot(snapshot, width, height)

    gtk = ctypes.CDLL('libgtk-4.so.1')
    pointer = ctypes.c_void_p
    capsule_pointer = ctypes.pythonapi.PyCapsule_GetPointer
    capsule_pointer.argtypes = [ctypes.py_object, ctypes.c_char_p]
    capsule_pointer.restype = pointer
    for name, arguments, result in (
            ('gtk_snapshot_to_node', [pointer], pointer),
            ('gsk_renderer_render_texture', [pointer, pointer, pointer], pointer),
            ('gdk_texture_save_to_png', [pointer, ctypes.c_char_p], ctypes.c_int),
            ('gsk_render_node_unref', [pointer], None),
            ('g_object_unref', [pointer], None)):
        function = getattr(gtk, name)
        function.argtypes = arguments
        function.restype = result

    node = gtk.gtk_snapshot_to_node(capsule_pointer(snapshot.__gpointer__, None))
    assert node, 'Widget snapshot is empty'
    renderer = widget.get_native().get_renderer()
    viewport = (ctypes.c_float * 4)(0, 0, width, height)
    texture = gtk.gsk_renderer_render_texture(
        capsule_pointer(renderer.__gpointer__, None), node, viewport)
    gtk.gsk_render_node_unref(node)
    assert texture, 'Widget texture is empty'
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / 'widget.png'
        try:
            assert gtk.gdk_texture_save_to_png(texture, bytes(path))
        finally:
            gtk.g_object_unref(texture)
        with Image.open(path) as image:
            return image.convert('RGBA')


def settle(delay=250):
    loop = GLib.MainLoop()
    GLib.timeout_add(delay, loop.quit)
    loop.run()


def redraw(widget):
    widget.queue_draw()
    settle()


def check_light(widget, label, colors):
    image = render_widget(widget)
    alpha = image.getchannel('A')
    bounds = alpha.point([255 if value > 127 else 0 for value in range(256)]).getbbox()
    check(bounds is not None, f'{label} light renders')
    if bounds is None:
        return
    width, height = bounds[2] - bounds[0], bounds[3] - bounds[1]
    check(abs(width - 14) <= 1 and abs(height - 14) <= 1,
          f'{label} light is 14 px ({width}x{height})')
    pixels = image.convert('RGB').getdata()
    fill, border = colors
    check(sum(max(abs(actual - expected) for actual, expected in zip(pixel, fill)) <= 2
              for pixel in pixels) >= 20, f'{label} rendered fill')
    check(any(max(abs(actual - expected) for actual, expected in zip(pixel, border)) <= 16
              for pixel in pixels), f'{label} rendered border')


def check_hover_ring(button, label):
    controls = button.get_ancestor(Gtk.WindowControls)
    controls.set_state_flags(Gtk.StateFlags.PRELIGHT, False)
    button.set_state_flags(Gtk.StateFlags.PRELIGHT, False)
    try:
        redraw(button)
        image = render_widget(button)
        center_x, center_y = image.width // 2, image.height // 2
        ring_pixels = 0
        for y in range(image.height):
            for x in range(image.width):
                distance_squared = (x - center_x) ** 2 + (y - center_y) ** 2
                if 56 <= distance_squared <= 100 and image.getpixel((x, y))[3] > 24:
                    ring_pixels += 1
        check(ring_pixels >= 8, f'{label} hover ring renders')
    finally:
        button.unset_state_flags(Gtk.StateFlags.PRELIGHT)
        controls.unset_state_flags(Gtk.StateFlags.PRELIGHT)


def check_pressed_opacity(button, label):
    button.set_state_flags(Gtk.StateFlags.ACTIVE, False)
    redraw(button)
    alpha = render_widget(button).getchannel('A')
    check(abs(max(alpha.getdata()) - 204) <= 5, f'{label} pressed opacity')
    button.unset_state_flags(Gtk.StateFlags.ACTIVE)


def check_backdrop_colors():
    for name, button in buttons.items():
        check_light(button, f'{name} backdrop', BACKDROP_LIGHT)


def present_sheet():
    global dialog
    dialog = Adw.Dialog()
    dialog.set_title('Floating sheet controls')
    dialog.set_content_width(360)
    dialog.set_content_height(200)
    toolbar = Adw.ToolbarView()
    toolbar.add_top_bar(Adw.HeaderBar())
    toolbar.set_content(Gtk.Label(label='Floating sheet close light'))
    dialog.set_child(toolbar)
    dialog.present(window)


def step(index=0):
    global focus_peer, minimize_events_before, sheet_button, sheet_image
    try:
        # GTK 3 rebuilds title buttons after maximize/restore.
        buttons.clear()
        for widget in descendants(main_header):
            if isinstance(widget, Gtk.Button):
                for kind in ('close', 'minimize', 'maximize'):
                    if widget.get_style_context().has_class(kind):
                        buttons[kind] = widget
        if index == 0:
            check(set(buttons) == {'close', 'minimize', 'maximize'}, 'three native controls')
            leading, trailing = Gtk.Settings.get_default().get_property('gtk-decoration-layout').split(':')
            controls = {'close', 'minimize', 'maximize'}
            check(not controls.intersection(leading.split(','))
                  and controls.issubset(trailing.split(',')), 'native controls remain on the right')
            if len(buttons) != 3:
                raise RuntimeError('Missing native controls')
            print(json.dumps({'button_sizes': {name: [button.get_allocated_width(), button.get_allocated_height()]
                                              for name, button in buttons.items()}}), flush=True)
            if major == 3:
                expected = {'close': (255, 95, 87), 'minimize': (254, 188, 46), 'maximize': (40, 200, 64)}
                for name, button in buttons.items():
                    import cairo
                    import io
                    from PIL import Image
                    window.check_resize()
                    surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, button.get_allocated_width(), button.get_allocated_height())
                    button.draw(cairo.Context(surface))
                    buffer = io.BytesIO()
                    surface.write_to_png(buffer)
                    pixels = Image.open(io.BytesIO(buffer.getvalue())).convert('RGB')
                    check(any(pixel == expected[name] for pixel in pixels.getdata()), f'{name} native color')
                    icon = next(child for child in descendants(button) if isinstance(child, Gtk.Image))
                    # Widget.opacity is an independent API property; CSS opacity
                    # must be read from the image's style context.
                    opacity = icon.get_style_context().get_property('opacity', Gtk.StateFlags.NORMAL)
                    check(opacity == (0 if args.glyph_mode == 'hover' else 1), f'{name} shared glyph mode')
            else:
                # GTK 4 buttons fill the header's height. The light, border and
                # glyph are fixed on the image; the image also carries the ring.
                positions = {}
                for name, button in buttons.items():
                    check(button.get_allocated_width() == 28 and button.get_allocated_height() >= 28,
                          f'{name} 28 px hit target')
                    check_light(button, name, ACTIVE_LIGHTS[name])
                    ok, bounds = button.compute_bounds(button.get_parent())
                    check(ok, f'{name} allocated')
                    if ok:
                        positions[name] = round(bounds.get_x())
                xs = sorted(positions.values())
                check(len(xs) == 3 and [b - a for a, b in zip(xs, xs[1:])] == [28, 28],
                      '28 px center-to-center pitch')
                check_hover_ring(buttons['close'], 'close')
                check_pressed_opacity(buttons['close'], 'close')
            buttons['maximize'].emit('clicked')
        elif index == 1:
            check(maximized(), 'green maximizes')
            fullscreen = (window.get_window().get_state() & Gdk.WindowState.FULLSCREEN) if major == 3 else window.is_fullscreen()
            check(not fullscreen, 'green does not fullscreen')
            buttons['maximize'].emit('clicked')
        elif index == 2:
            check(not maximized(), 'green restores')
            if args.adwaita:
                window.present()
                present_sheet()
        elif index == 3:
            if args.adwaita:
                sheet_button = next((widget for widget in descendants(dialog)
                                     if isinstance(widget, Gtk.Button)
                                     and widget.get_style_context().has_class('close')), None)
                check(sheet_button is not None, 'sheet close button')
                if sheet_button is not None:
                    check(sheet_button.get_allocated_width() >= 28
                          and sheet_button.get_allocated_height() >= 28,
                          'sheet close hit target')
                    check_light(sheet_button, 'sheet close', ACTIVE_LIGHTS['close'])
                    sheet_image = next((widget for widget in descendants(sheet_button)
                                        if isinstance(widget, Gtk.Image)), None)
                    check(sheet_image is not None, 'sheet close image')
                    if sheet_image is not None:
                        sheet_image.set_size_request(42, 42)
        elif index == 4:
            if args.adwaita:
                check(sheet_image is not None
                      and sheet_image.get_allocated_width() > 28
                      and sheet_image.get_allocated_height() > 28,
                      'sheet close image allocation grows')
                if sheet_image is not None:
                    check_light(sheet_button, 'enlarged sheet close', ACTIVE_LIGHTS['close'])
                dialog.close()
                focus_peer = Gtk.ApplicationWindow(application=app, title='Backdrop color probe')
                focus_peer.set_default_size(120, 100)
                focus_peer.present()
        elif index == 5:
            if args.adwaita:
                check(not window.is_active() and focus_peer.is_active(), 'AdwHeaderBar is in backdrop')
                check_backdrop_colors()
                focus_peer.destroy()
                window.present()
        elif index == 6:
            if args.kwin_log:
                minimize_events_before = minimize_events()
            buttons['minimize'].emit('clicked')
        elif index == 7:
            if args.kwin_log:
                minimized = minimize_events() > minimize_events_before
                check(minimized, 'yellow minimizes (compositor)')
            elif major == 3 and 'X11' in type(window.get_window()).__name__:
                minimized = bool(window.get_window().get_state() & Gdk.WindowState.ICONIFIED)
                check(minimized, 'yellow minimizes')
            else:
                print('SKIP minimize state: Wayland requires --kwin-log and minimize-probe.js', flush=True)
            window.present()
        elif index == 8:
            print(json.dumps({'gtk': args.version, 'checks': checks, 'failures': errors}), flush=True)
            if args.hold:
                return False
            buttons['close'].emit('clicked')
            return False
        GLib.timeout_add(1200 if index == 2 else 800, step, index + 1)
    except Exception as error:
        errors.append(str(error))
        print(json.dumps({'failures': errors}), flush=True)
        app.quit()
    return False


def activate(application):
    global window, main_header
    settings = Gtk.Settings.get_default()
    settings.set_property('gtk-application-prefer-dark-theme', args.dark)
    if major == 4:
        # Application themes such as LACT's Breeze stylesheet reset headerbar
        # title-button backgrounds above the user CSS priority. The light and
        # ring must live on the image so that override cannot erase them.
        provider = Gtk.CssProvider()
        provider.load_from_data(
            b'windowcontrols button {'
            b' background: transparent; box-shadow: none; color: transparent; }')
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider, 900)
    window_type = Adw.ApplicationWindow if args.adwaita else Gtk.ApplicationWindow
    window = window_type(application=application, title=f'NextKde GTK {major} native controls')
    window.set_default_size(640, 420)
    header = Adw.HeaderBar() if args.adwaita else Gtk.HeaderBar()
    main_header = header
    if major == 3:
        header.set_show_close_button(True)
        header.set_title(f'GTK {major} — native traffic lights')
    elif not args.adwaita:
        header.set_show_title_buttons(True)
    header.pack_end(Gtk.Button(label='Toolbar button'))
    label = Gtk.Label(label='Red: close    Yellow: minimize    Green: maximize / restore\nToolbar buttons retain their original style.')
    if major == 3:
        window.set_titlebar(header)
        window.add(label)
        window.show_all()
    elif args.adwaita:
        toolbar = Adw.ToolbarView()
        toolbar.add_top_bar(header)
        toolbar.set_content(label)
        window.set_content(toolbar)
    else:
        window.set_titlebar(header)
        window.set_child(label)
    window.present()
    GLib.timeout_add(1000, step)


app.connect('activate', activate)
app.run([])
check(not window.get_visible(), 'red closes')
print(json.dumps({'gtk': args.version, 'checks': checks, 'failures': errors}), flush=True)
sys.exit(bool(errors))
