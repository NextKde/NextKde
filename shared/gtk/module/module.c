/* SPDX-License-Identifier: GPL-3.0-or-later */
#define G_LOG_DOMAIN "kos-gtk-controls"
#include <gtk/gtk.h>
#include <gdk/gdkwayland.h>
#include <gdk/gdkx.h>
#include <wayland-client.h>
#include <string.h>
#include "controls-client.h"

/* Inspect actual GtkHeaderBar title buttons, never application names. A module
 * declaration requests client drawing; it never transfers input to KWin. */
#define STATE_KEY "kos-native-window-controls"
#define X_PROPERTY "_KOS_GTK_NATIVE_CONTROLS_V1"
typedef struct {
    struct kos_window_controls_v1 *controls;
    GdkWindow *surface;
    gboolean native;
    gboolean compositor_active;
    gboolean sent_buttons;
    guint last_count;
    int32_t last_words[15];
} WindowState;
static struct wl_registry *registry;
static struct kos_window_controls_manager_v1 *manager;
static uint32_t manager_name;
static guint idle;
static void schedule(void);
static void header_changed(GObject *object, GParamSpec *pspec, gpointer data) { schedule(); }

static void configured(void *data, struct kos_window_controls_v1 *controls,
                       uint32_t serial, uint32_t active, uint32_t glyph) {
    GtkWidget *window = data;
    WindowState *state = g_object_get_data(G_OBJECT(window), STATE_KEY);
    if (state) state->compositor_active = active != 0;
    kos_window_controls_v1_ack_configure(controls, serial);
    gtk_widget_queue_draw(window);
}
static const struct kos_window_controls_v1_listener listener = { configured };

static void collect(GtkWidget *child, gpointer list) {
    *(GList **)list = g_list_prepend(*(GList **)list, child);
}
/* Same 14 px geometry, colors and glyph proportions as KOS::drawLight.
 * GTK retains its native buttons, accessibility and click handlers. */
static gboolean draw_native_button(GtkWidget *button, cairo_t *cr, gpointer unused) {
    GtkStyleContext *style = gtk_widget_get_style_context(button);
    const gboolean close = gtk_style_context_has_class(style, "close");
    const gboolean minimize = gtk_style_context_has_class(style, "minimize");
    if (!close && !minimize && !gtk_style_context_has_class(style, "maximize")) return FALSE;
    GtkWidget *window = gtk_widget_get_toplevel(button);
    WindowState *state = GTK_IS_WINDOW(window) ? g_object_get_data(G_OBJECT(window), STATE_KEY) : NULL;
    /* When KWin Bridge owns cooperative drawing on Wayland, suppress GTK's
     * own button painting so KWin renders the exact same HDR-vivid 4x
     * supersampled lights in place. */
    if (state && state->compositor_active) return TRUE;
    GdkRGBA enabled, glyph_mode;
    if (!gtk_style_context_lookup_color(style, "kos_native_controls", &enabled)) return FALSE;
    const gboolean active = GTK_IS_WINDOW(window) && gtk_window_is_active(GTK_WINDOW(window)) && gtk_widget_is_sensitive(button);
    const gboolean maximized = GTK_IS_WINDOW(window) && gtk_window_is_maximized(GTK_WINDOW(window));
    GtkStateFlags flags = gtk_widget_get_state_flags(button);
    const gboolean hover = flags & GTK_STATE_FLAG_PRELIGHT;
    const guint colors[] = {0xff4d45, 0xffbc14, 0x22d442};
    const guint borders[] = {0xe0322b, 0xde9800, 0x14b030};
    const int type = close ? 0 : minimize ? 1 : 2;
    guint fill = active ? colors[type] : 0x9a9a9e;
    guint border = active ? borders[type] : 0x828286;
    const double opacity = flags & GTK_STATE_FLAG_ACTIVE ? .8 : 1.;
    /* 4x supersampling into an offscreen surface matches the KWin overlay's
     * crisp anti-aliasing on both circles and inner glyphs. */
    const double pad = 4.;
    const double canvas = 14. + 2. * pad;
    const int widget_scale = MAX(1, gtk_widget_get_scale_factor(button));
    const int super_scale = widget_scale * 4;
    const int surf_px = (int)(canvas * super_scale);
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, surf_px, surf_px);
    cairo_t *target = (cairo_surface_status(surface) == CAIRO_STATUS_SUCCESS) ? cairo_create(surface) : NULL;
    cairo_t *paint_cr = target ? target : cr;
    cairo_save(paint_cr);
    if (target) {
        cairo_scale(paint_cr, super_scale, super_scale);
        cairo_translate(paint_cr, pad, pad);
    } else {
        cairo_translate(paint_cr, gtk_widget_get_allocated_width(button)/2. - 7., gtk_widget_get_allocated_height(button)/2. - 7.);
    }
    if (hover) {
        GdkRGBA background = {1, 1, 1, 1};
        guint ring = borders[type];
        double alpha = (type == 1 ? 160. : 144.)/255.;
        /* Transparent button backgrounds inherit the header's palette. */
        GtkWidget *bar = gtk_widget_get_ancestor(button, GTK_TYPE_HEADER_BAR);
        if (bar) gtk_style_context_lookup_color(gtk_widget_get_style_context(bar), "theme_bg_color", &background);
        if (background.alpha > 0 && (background.red + background.green + background.blue)/3. < .5) { ring = 0xffffff; alpha = 112./255.; }
        cairo_set_source_rgba(paint_cr, ((ring>>16)&255)/255., ((ring>>8)&255)/255., (ring&255)/255., alpha*opacity);
        cairo_set_line_width(paint_cr, 1.2);
        cairo_arc(paint_cr, 7, 7, 8.5, 0, 2*G_PI); cairo_stroke(paint_cr);
        cairo_set_source_rgba(paint_cr, ((ring>>16)&255)/255., ((ring>>8)&255)/255., (ring&255)/255., alpha*opacity/3.);
        cairo_set_line_width(paint_cr, .6);
        cairo_arc(paint_cr, 7, 7, 8.85, 0, 2*G_PI); cairo_stroke(paint_cr);
        cairo_arc(paint_cr, 7, 7, 8.15, 0, 2*G_PI); cairo_stroke(paint_cr);
    }
    cairo_arc(paint_cr, 7, 7, 7, 0, 2*G_PI);
    cairo_set_source_rgba(paint_cr, ((fill>>16)&255)/255., ((fill>>8)&255)/255., (fill&255)/255., opacity);
    cairo_fill_preserve(paint_cr);
    cairo_set_source_rgba(paint_cr, ((border>>16)&255)/255., ((border>>8)&255)/255., (border&255)/255., opacity);
    cairo_set_line_width(paint_cr, .75); cairo_stroke(paint_cr);
    gboolean glyph = !gtk_style_context_lookup_color(style, "kos_native_glyph", &glyph_mode) || glyph_mode.alpha > .5 || hover;
    if (glyph) {
        double inset = 14 * (type == 2 ? (maximized ? .095 : .23) : .28);
        double lo = inset, hi = 14-inset, side = hi-lo;
        cairo_set_source_rgba(paint_cr, 0, 0, 0, (type == 2 ? 192. : 160.)/255.*opacity);
        cairo_set_line_width(paint_cr, 14*.16); cairo_set_line_cap(paint_cr, CAIRO_LINE_CAP_ROUND);
        if (close) {
            cairo_move_to(paint_cr, lo, lo); cairo_line_to(paint_cr, hi, hi);
            cairo_move_to(paint_cr, hi, lo); cairo_line_to(paint_cr, lo, hi); cairo_stroke(paint_cr);
        } else if (minimize) {
            cairo_move_to(paint_cr, lo, 7); cairo_line_to(paint_cr, hi, 7); cairo_stroke(paint_cr);
        } else {
            double ax = side*(maximized ? .48 : .72), ay = side*(maximized ? .46 : .72);
            if (maximized) {
                cairo_move_to(paint_cr, lo+ax, lo); cairo_line_to(paint_cr, lo, lo+ay); cairo_line_to(paint_cr, lo+ax, lo+ay); cairo_close_path(paint_cr);
                cairo_move_to(paint_cr, hi-ax, hi); cairo_line_to(paint_cr, hi, hi-ay); cairo_line_to(paint_cr, hi-ax, hi-ay); cairo_close_path(paint_cr);
            } else {
                cairo_move_to(paint_cr, lo, lo); cairo_line_to(paint_cr, lo+ax, lo); cairo_line_to(paint_cr, lo, lo+ay); cairo_close_path(paint_cr);
                cairo_move_to(paint_cr, hi, hi); cairo_line_to(paint_cr, hi-ax, hi); cairo_line_to(paint_cr, hi, hi-ay); cairo_close_path(paint_cr);
            }
            cairo_fill(paint_cr);
        }
    }
    cairo_restore(paint_cr);
    if (target) {
        cairo_destroy(target);
        cairo_save(cr);
        cairo_translate(cr, gtk_widget_get_allocated_width(button)/2. - canvas/2., gtk_widget_get_allocated_height(button)/2. - canvas/2.);
        cairo_scale(cr, 1. / super_scale, 1. / super_scale);
        cairo_set_source_surface(cr, surface, 0, 0);
        cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BEST);
        cairo_paint(cr);
        cairo_restore(cr);
    }
    cairo_surface_destroy(surface);
    return TRUE;
}
static void style_control_box(GtkWidget *box, gpointer unused) {
    GdkRGBA enabled;
    const gboolean styled = gtk_style_context_lookup_color(gtk_widget_get_style_context(box), "kos_native_controls", &enabled);
    gpointer saved = g_object_get_data(G_OBJECT(box), "kos-original-spacing");
    if (!saved) {
        if (!styled) return;
        saved = GINT_TO_POINTER(gtk_box_get_spacing(GTK_BOX(box)) + 1);
        g_object_set_data(G_OBJECT(box), "kos-original-spacing", saved);
    }
    gtk_box_set_spacing(GTK_BOX(box), styled ? 0 : GPOINTER_TO_INT(saved)-1);
}
static void collapse_maximized_buttons(GtkWidget *widget, gboolean collapse) {
    GtkStyleContext *style = gtk_widget_get_style_context(widget);
    if (GTK_IS_BUTTON(widget) && gtk_style_context_has_class(style, "titlebutton")
        && (gtk_style_context_has_class(style, "close")
            || gtk_style_context_has_class(style, "minimize")
            || gtk_style_context_has_class(style, "maximize"))) {
        gtk_widget_set_size_request(widget, collapse ? 0 : -1, collapse ? 0 : -1);
        gtk_widget_set_opacity(widget, collapse ? 0.0 : 1.0);
        return;
    }
    if (GTK_IS_CONTAINER(widget)) {
        GList *children = NULL;
        gtk_container_forall(GTK_CONTAINER(widget), collect, &children);
        for (GList *it = children; it; it = it->next)
            collapse_maximized_buttons(it->data, collapse);
        g_list_free(children);
    }
}
static void style_buttons(GtkWidget *widget) {
    GtkStyleContext *style = gtk_widget_get_style_context(widget);
    if (GTK_IS_BUTTON(widget) && gtk_style_context_has_class(style, "titlebutton")
        && !g_object_get_data(G_OBJECT(widget), "kos-native-draw")) {
        g_object_set_data(G_OBJECT(widget), "kos-native-draw", GINT_TO_POINTER(1));
        g_signal_connect(widget, "draw", G_CALLBACK(draw_native_button), NULL);
        GtkWidget *box = gtk_widget_get_parent(widget);
        if (GTK_IS_BOX(box) && !g_object_get_data(G_OBJECT(box), "kos-spacing-watched")) {
            g_object_set_data(G_OBJECT(box), "kos-spacing-watched", GINT_TO_POINTER(1));
            g_signal_connect(box, "style-updated", G_CALLBACK(style_control_box), NULL);
            style_control_box(box, NULL);
        }
        gtk_widget_queue_draw(widget);
    }
    if (GTK_IS_CONTAINER(widget)) {
        GList *children = NULL;
        gtk_container_forall(GTK_CONTAINER(widget), collect, &children);
        for (GList *it = children; it; it = it->next) style_buttons(it->data);
        g_list_free(children);
    }
}

static gboolean has_close(GtkWidget *widget) {
    if (!gtk_widget_get_visible(widget) || !gtk_widget_get_child_visible(widget)) return FALSE;
    GtkStyleContext *style = gtk_widget_get_style_context(widget);
    if (GTK_IS_BUTTON(widget) && gtk_style_context_has_class(style, "titlebutton")
        && gtk_style_context_has_class(style, "close")) return TRUE;
    if (!GTK_IS_CONTAINER(widget)) return FALSE;
    GList *children = NULL;
    /* forall includes GTK's internal title buttons, unlike get_children. */
    gtk_container_forall(GTK_CONTAINER(widget), collect, &children);
    gboolean found = FALSE;
    for (GList *it = children; it && !found; it = it->next) found = has_close(it->data);
    g_list_free(children);
    return found;
}
static void collect_button_rects(GtkWidget *widget, GtkWidget *window,
                                 int32_t words[3][5], gboolean seen[3]) {
    if (!gtk_widget_get_visible(widget) || !gtk_widget_get_child_visible(widget)) return;
    GtkStyleContext *style = gtk_widget_get_style_context(widget);
    if (GTK_IS_BUTTON(widget) && gtk_style_context_has_class(style, "titlebutton")) {
        int action = -1;
        if (gtk_style_context_has_class(style, "maximize")) action = 0;
        else if (gtk_style_context_has_class(style, "minimize")) action = 1;
        else if (gtk_style_context_has_class(style, "close")) action = 2;
        if (action >= 0 && !seen[action]) {
            GtkAllocation alloc;
            gtk_widget_get_allocation(widget, &alloc);
            gint wx = 0, wy = 0;
            if (alloc.width > 0 && alloc.height > 0
                && gtk_widget_translate_coordinates(widget, window, 0, 0, &wx, &wy)) {
                const double cx = wx + (alloc.width - 14.0) / 2.0;
                const double cy = wy + (alloc.height - 14.0) / 2.0;
                if (cx >= 0.0 && cy >= 0.0) {
                    words[action][0] = action;
                    words[action][1] = wl_fixed_from_double(cx);
                    words[action][2] = wl_fixed_from_double(cy);
                    words[action][3] = wl_fixed_from_double(14.0);
                    words[action][4] = wl_fixed_from_double(14.0);
                    seen[action] = TRUE;
                }
            }
        }
        return;
    }
    if (!GTK_IS_CONTAINER(widget)) return;
    GList *children = NULL;
    gtk_container_forall(GTK_CONTAINER(widget), collect, &children);
    for (GList *it = children; it; it = it->next)
        collect_button_rects(it->data, window, words, seen);
    g_list_free(children);
}
static gboolean rects_overlap(const int32_t a[5], const int32_t b[5]) {
    const double ax = wl_fixed_to_double(a[1]), ay = wl_fixed_to_double(a[2]);
    const double aw = wl_fixed_to_double(a[3]), ah = wl_fixed_to_double(a[4]);
    const double bx = wl_fixed_to_double(b[1]), by = wl_fixed_to_double(b[2]);
    const double bw = wl_fixed_to_double(b[3]), bh = wl_fixed_to_double(b[4]);
    return ax < bx + bw && ax + aw > bx && ay < by + bh && ay + ah > by;
}
static void release(WindowState *state) {
    if (state->controls) kos_window_controls_v1_destroy(state->controls);
    state->controls = NULL;
    if (state->surface && GDK_IS_X11_WINDOW(state->surface) && !gdk_window_is_destroyed(state->surface))
        gdk_property_delete(state->surface, gdk_atom_intern_static_string(X_PROPERTY));
    g_clear_object(&state->surface);
    state->native = FALSE;
    state->compositor_active = FALSE;
    state->sent_buttons = FALSE;
    state->last_count = 0;
}
static void free_state(gpointer data) { WindowState *state = data; release(state); g_free(state); }
static gboolean inspect(gpointer unused) {
    idle = 0;
    GList *windows = gtk_window_list_toplevels();
    for (GList *it = windows; it; it = it->next) {
        GtkWidget *window = it->data;
        WindowState *state = g_object_get_data(G_OBJECT(window), STATE_KEY);
        GtkWidget *bar = gtk_window_get_titlebar(GTK_WINDOW(window));
        GdkWindow *surface = gtk_widget_get_window(window);
        if (bar && GTK_IS_HEADER_BAR(bar) && !g_object_get_data(G_OBJECT(bar), "kos-controls-watched")) {
            g_object_set_data(G_OBJECT(bar), "kos-controls-watched", GINT_TO_POINTER(1));
            g_signal_connect(bar, "notify::show-close-button", G_CALLBACK(header_changed), NULL);
            g_signal_connect(bar, "notify::decoration-layout", G_CALLBACK(header_changed), NULL);
        }
        gboolean native = gtk_widget_get_mapped(window) && surface && bar
            && GTK_IS_HEADER_BAR(bar) && gtk_header_bar_get_show_close_button(GTK_HEADER_BAR(bar))
            && gtk_widget_get_mapped(bar) && has_close(bar);
        g_debug("window header=%s native=%d", bar ? G_OBJECT_TYPE_NAME(bar) : "none", native);
        if (!state && !native) continue;
        if (!state) {
            state = g_new0(WindowState, 1);
            g_object_set_data_full(G_OBJECT(window), STATE_KEY, state, free_state);
        }
        if (!native || state->surface != surface) release(state);
        if (!native) continue;
        style_buttons(bar);
        if (!state->surface) state->surface = g_object_ref(surface);
        if (GDK_IS_WAYLAND_WINDOW(surface) && manager) {
            if (!state->controls) {
                state->controls = kos_window_controls_manager_v1_get_controls(manager, gdk_wayland_window_get_wl_surface(surface));
                kos_window_controls_v1_add_listener(state->controls, &listener, window);
                state->sent_buttons = FALSE;
                state->last_count = 0;
            }
            const gboolean maximized = gtk_window_is_maximized(GTK_WINDOW(window));
            collapse_maximized_buttons(bar, maximized && state->compositor_active);
            int32_t found[3][5];
            gboolean seen[3] = {FALSE, FALSE, FALSE};
            collect_button_rects(bar, window, found, seen);
            int32_t packed[15];
            guint count = 0;
            gboolean overlap = FALSE;
            for (int action = 0; action < 3; ++action) {
                if (!seen[action]) continue;
                for (guint j = 0; j < count; ++j) {
                    if (rects_overlap(found[action], &packed[j * 5])) overlap = TRUE;
                }
                memcpy(&packed[count * 5], found[action], sizeof(found[action]));
                ++count;
            }
            if (overlap) count = 0;
            const size_t bytes = count * 5 * sizeof(int32_t);
            if (!state->sent_buttons || count != state->last_count
                || (bytes > 0 && memcmp(packed, state->last_words, bytes) != 0)) {
                struct wl_array buttons;
                wl_array_init(&buttons);
                if (bytes > 0) {
                    void *dst = wl_array_add(&buttons, bytes);
                    if (dst) memcpy(dst, packed, bytes);
                }
                kos_window_controls_v1_set_buttons(state->controls, &buttons, count > 0 ? 1 : 0);
                wl_array_release(&buttons);
                state->sent_buttons = TRUE;
                state->last_count = count;
                if (bytes > 0) memcpy(state->last_words, packed, bytes);
                gtk_widget_queue_draw(window);
            }
        } else if (GDK_IS_X11_WINDOW(surface) && !state->native) {
            const gulong value = 1;
            gdk_property_change(surface, gdk_atom_intern_static_string(X_PROPERTY),
                gdk_atom_intern_static_string("CARDINAL"), 32, GDK_PROP_MODE_REPLACE,
                (const guchar *)&value, 1);
        }
        state->native = TRUE;
    }
    g_list_free(windows);
    return G_SOURCE_REMOVE;
}
static void schedule(void) { if (!idle) idle = g_idle_add(inspect, NULL); }
static gboolean changed(GSignalInvocationHint *hint, guint count, const GValue *values, gpointer unused) {
    GtkWidget *widget = g_value_get_object(values);
    if (GTK_IS_WINDOW(widget) || GTK_IS_HEADER_BAR(widget)
        || gtk_widget_get_ancestor(widget, GTK_TYPE_HEADER_BAR)) schedule();
    return TRUE;
}
static void global(void *data, struct wl_registry *r, uint32_t name, const char *interface, uint32_t version) {
    if (!manager && !strcmp(interface, "kos_window_controls_manager_v1") && version >= 2) {
        manager = wl_registry_bind(r, name, &kos_window_controls_manager_v1_interface, 2);
        manager_name = name;
        schedule();
    }
}
static void removed(void *data, struct wl_registry *r, uint32_t name) {
    if (!manager || name != manager_name) return;
    GList *windows = gtk_window_list_toplevels();
    for (GList *it = windows; it; it = it->next) {
        WindowState *state = g_object_get_data(G_OBJECT(it->data), STATE_KEY);
        if (state) {
            release(state);
            gtk_widget_queue_draw(GTK_WIDGET(it->data));
        }
    }
    g_list_free(windows);
    kos_window_controls_manager_v1_destroy(manager);
    manager = NULL;
}
static const struct wl_registry_listener registry_listener = { global, removed };
G_MODULE_EXPORT void gtk_module_init(gint *argc, gchar ***argv) {
    static gboolean initialized;
    if (initialized) return;
    initialized = TRUE;
    GdkDisplay *display = gdk_display_get_default();
    g_debug("module initialized; display=%s", display ? G_OBJECT_TYPE_NAME(display) : "none");
    if (GDK_IS_WAYLAND_DISPLAY(display)) {
        registry = wl_display_get_registry(gdk_wayland_display_get_wl_display(display));
        wl_registry_add_listener(registry, &registry_listener, NULL);
    }
    gpointer widget_class = g_type_class_ref(GTK_TYPE_WIDGET);
    const char *signals[] = {"map", "unmap", "size-allocate", "show", "hide"};
    for (guint i = 0; i < G_N_ELEMENTS(signals); i++)
        g_signal_add_emission_hook(g_signal_lookup(signals[i], GTK_TYPE_WIDGET), 0, changed, NULL, NULL);
    g_type_class_unref(widget_class);
    schedule();
}
