/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * GTK 4 native title-button observer.
 *
 * Preloaded through LD_PRELOAD, never linked against libgtk. It waits for
 * g_application_run()/gtk_window_present() (including lookups resolved via
 * g_module_symbol() by GObject Introspection bindings such as PyGObject and
 * GJS), then watches the real
 * GtkWindowControls widgets. A mapped, visible `windowcontrols` close button
 * declares that the window already owns its traffic lights: the KOS
 * window-controls protocol on Wayland, the established X11 atom on XWayland.
 * The overlay then stops drawing a second set. The observer never draws, hides
 * or clicks a button.
 *
 * The library has no initialization constructor or toolkit link dependencies.
 * GTK and Wayland symbols are resolved only after libgtk-4 is confirmed loaded.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <gtk/gtk.h>
#include <gmodule.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/wayland/gdkwayland.h>
#include <wayland-client.h>
#endif
#ifdef GDK_WINDOWING_X11
/* No Xlib headers: gdkx.h would require the X11 development package, which
 * gtk4.pc does not promise to consumers. The functions below are resolved
 * from the libX11 already loaded by GTK, and XID is unsigned long on every
 * supported ABI. */
#endif

#if !defined(GDK_WINDOWING_WAYLAND) && !defined(GDK_WINDOWING_X11)
#error "The KOS GTK 4 observer needs a GDK Wayland or X11 backend"
#endif

#define API __attribute__((visibility("default")))
#define STATE_KEY "kos-gtk4-native-controls"
#define WAYLAND_KEY "kos-gtk4-wayland-controls"
#define X_PROPERTY "_KOS_GTK_NATIVE_CONTROLS_V1"
#define MANAGER_INTERFACE "kos_window_controls_manager_v1"
#define CONTROLS_INTERFACE "kos_window_controls_v1"

/* Request opcodes from shell/native/surface-shape/kos-window-controls-v1.xml. */
enum {
    CONTROLS_ACK_CONFIGURE = 1,
    CONTROLS_DESTROY = 2,
    CONTROLS_SET_BUTTONS = 3,
};

typedef struct {
    /* GtkWidget */
    GType (*widget_type)(void);
    GType (*window_type)(void);
    gboolean (*instance_is_a)(gpointer instance, GType type);
    GList *(*toplevels)(void);
    void (*list_free)(GList *list);
    gboolean (*widget_visible)(GtkWidget *widget);
    gboolean (*widget_mapped)(GtkWidget *widget);
    GtkWidget *(*first_child)(GtkWidget *widget);
    GtkWidget *(*next_sibling)(GtkWidget *widget);
    const char *(*css_name)(GtkWidget *widget);
    gboolean (*has_css_class)(GtkWidget *widget, const char *name);
    void (*queue_draw)(GtkWidget *widget);
    void (*window_present)(GtkWindow *window);
    GdkSurface *(*native_surface)(GtkNative *native);
    /* GDK */
    GdkDisplay *(*default_display)(void);
    GdkDisplay *(*surface_display)(GdkSurface *surface);
    gboolean (*surface_destroyed)(GdkSurface *surface);
    /* GObject / GLib */
    gpointer (*get_data)(gpointer object, const char *key);
    void (*set_data_full)(gpointer object, const char *key, gpointer data, GDestroyNotify destroy);
    gpointer (*object_ref)(gpointer object);
    void (*object_unref)(gpointer object);
    guint (*idle_add)(gint priority, GSourceFunc function, gpointer data, GDestroyNotify notify);
    gpointer (*value_object)(const GValue *value);
    guint (*signal_lookup)(const char *name, GType type);
    gulong (*emission_hook)(guint signal_id, GQuark detail, GSignalEmissionHook hook, gpointer data, GDestroyNotify destroy);
#ifdef GDK_WINDOWING_WAYLAND
    /* Wayland (resolved from the already-loaded client library). */
    const struct wl_interface *wl_registry_interface;
    struct wl_proxy *(*wl_proxy_marshal_flags)(struct wl_proxy *proxy, uint32_t opcode, const struct wl_interface *interface, uint32_t version, uint32_t flags, ...);
    int (*wl_proxy_add_listener)(struct wl_proxy *proxy, void (**implementation)(void), void *data);
    void (*wl_proxy_destroy)(struct wl_proxy *proxy);
    uint32_t (*wl_proxy_get_version)(struct wl_proxy *proxy);
    gboolean (*display_closed)(GdkDisplay *display);
    gulong (*signal_connect)(gpointer instance, const char *signal, GCallback handler,
                             gpointer data, GClosureNotify notify, GConnectFlags flags);
    struct wl_display *(*wayland_display)(GdkDisplay *display);
    struct wl_surface *(*wayland_surface)(GdkSurface *surface);
    GType (*wayland_surface_type)(void);
#endif
#ifdef GDK_WINDOWING_X11
    void *(*x11_display)(GdkDisplay *display);
    unsigned long (*x11_surface_xid)(GdkSurface *surface);
    GType (*x11_surface_type)(void);
    int (*x_change_property)(void *display, unsigned long window, unsigned long property,
                             unsigned long type, int format, int mode,
                             const unsigned char *data, int elements);
    unsigned long (*x_intern_atom)(void *display, const char *name, int only_if_exists);
    int (*x_delete_property)(void *display, unsigned long window, unsigned long property);
    int (*x_flush)(void *display);
#endif
} Api;

typedef struct WindowState WindowState;

#ifdef GDK_WINDOWING_WAYLAND
typedef struct {
    struct wl_proxy *registry;
    struct wl_proxy *manager;
    uint32_t manager_name;
    WindowState *windows;
} WaylandState;
#endif

struct WindowState {
    GtkWidget *window;
    GdkSurface *surface;
#ifdef GDK_WINDOWING_WAYLAND
    struct wl_proxy *controls;
    WaylandState *wayland;
    WindowState *wayland_next;
#endif
#ifdef GDK_WINDOWING_X11
    gboolean x11_set;
#endif
};

static Api api;
static gboolean api_ready;
static gboolean started;
static guint idle;
static int (*real_application_run)(GApplication *, int, char **);
#ifdef GDK_WINDOWING_WAYLAND
static gboolean wayland_ready;
#endif
#ifdef GDK_WINDOWING_X11
static void *x11_cache_display;
static unsigned long x11_cache_atom;
#endif

static void schedule(void);
static gboolean inspect(gpointer unused);
static void release(WindowState *state, gboolean delete_x11);
#ifdef GDK_WINDOWING_WAYLAND
static const struct wl_registry_listener registry_listener;
static void wayland_display_closed(GdkDisplay *display, gboolean error, gpointer data);
/* libwayland resolves the object/interface types itself; these mirrors exist
 * only so the generated interface layout needs no libwayland data symbols. */
static const struct wl_interface kos_controls_interface;
static const struct wl_interface *manager_types[] = {&kos_controls_interface, NULL};
static const struct wl_message manager_requests[] = {
    {"get_controls", "no", manager_types},
    {"destroy", "", NULL},
};
static const struct wl_interface kos_manager_interface = {
    MANAGER_INTERFACE, 2, 2, manager_requests, 0, NULL,
};
static const struct wl_message controls_requests[] = {
    {"set_region", "ffffffu", NULL},
    {"ack_configure", "u", NULL},
    {"destroy", "", NULL},
    {"set_buttons", "2au", NULL},
};
static const struct wl_message controls_events[] = {
    {"configure", "uuu", NULL},
};
static const struct wl_interface kos_controls_interface = {
    CONTROLS_INTERFACE, 2, 4, controls_requests, 1, controls_events,
};

static void load_wayland(void *handle)
{
    if (!handle) return;
    api.wl_registry_interface = dlsym(handle, "wl_registry_interface");
    *(void **)(&api.wl_proxy_marshal_flags) = dlsym(handle, "wl_proxy_marshal_flags");
    *(void **)(&api.wl_proxy_add_listener) = dlsym(handle, "wl_proxy_add_listener");
    *(void **)(&api.wl_proxy_destroy) = dlsym(handle, "wl_proxy_destroy");
    *(void **)(&api.wl_proxy_get_version) = dlsym(handle, "wl_proxy_get_version");
    wayland_ready = api.wl_registry_interface && api.wl_proxy_marshal_flags
        && api.wl_proxy_add_listener && api.wl_proxy_destroy && api.wl_proxy_get_version
        && api.wayland_display && api.wayland_surface;
}
#endif

#ifdef GDK_WINDOWING_X11
static void load_x11(void *handle)
{
    if (!handle) return;
    *(void **)(&api.x_change_property) = dlsym(handle, "XChangeProperty");
    *(void **)(&api.x_intern_atom) = dlsym(handle, "XInternAtom");
    *(void **)(&api.x_delete_property) = dlsym(handle, "XDeleteProperty");
    *(void **)(&api.x_flush) = dlsym(handle, "XFlush");
}
#endif

static gboolean resolve(void)
{
    if (api_ready) return TRUE;
    void *gtk = dlopen("libgtk-4.so.1", RTLD_LAZY | RTLD_NOLOAD);
    if (!gtk) return FALSE;
#define LOAD(field, symbol) do { \
    *(void **)(&api.field) = dlsym(gtk, symbol); \
    if (!api.field) return FALSE; \
} while (0)
    LOAD(widget_type, "gtk_widget_get_type");
    LOAD(window_type, "gtk_window_get_type");
    LOAD(instance_is_a, "g_type_check_instance_is_a");
    LOAD(toplevels, "gtk_window_list_toplevels");
    LOAD(list_free, "g_list_free");
    LOAD(widget_visible, "gtk_widget_get_visible");
    LOAD(widget_mapped, "gtk_widget_get_mapped");
    LOAD(first_child, "gtk_widget_get_first_child");
    LOAD(next_sibling, "gtk_widget_get_next_sibling");
    LOAD(css_name, "gtk_widget_get_css_name");
    LOAD(has_css_class, "gtk_widget_has_css_class");
    LOAD(queue_draw, "gtk_widget_queue_draw");
    LOAD(window_present, "gtk_window_present");
    LOAD(native_surface, "gtk_native_get_surface");
    LOAD(default_display, "gdk_display_get_default");
    LOAD(surface_display, "gdk_surface_get_display");
    LOAD(surface_destroyed, "gdk_surface_is_destroyed");
    LOAD(get_data, "g_object_get_data");
    LOAD(set_data_full, "g_object_set_data_full");
    LOAD(object_ref, "g_object_ref");
    LOAD(object_unref, "g_object_unref");
    LOAD(idle_add, "g_idle_add_full");
    LOAD(value_object, "g_value_get_object");
    LOAD(signal_lookup, "g_signal_lookup");
    LOAD(emission_hook, "g_signal_add_emission_hook");
#ifdef GDK_WINDOWING_WAYLAND
    LOAD(display_closed, "gdk_display_is_closed");
    LOAD(signal_connect, "g_signal_connect_data");
#endif
#undef LOAD
    /* Rendering backends are optional: a GTK build may ship only one. */
#ifdef GDK_WINDOWING_WAYLAND
    *(void **)(&api.wayland_display) = dlsym(gtk, "gdk_wayland_display_get_wl_display");
    *(void **)(&api.wayland_surface) = dlsym(gtk, "gdk_wayland_surface_get_wl_surface");
    *(void **)(&api.wayland_surface_type) = dlsym(gtk, "gdk_wayland_surface_get_type");
    load_wayland(dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_NOLOAD));
#endif
#ifdef GDK_WINDOWING_X11
    *(void **)(&api.x11_display) = dlsym(gtk, "gdk_x11_display_get_xdisplay");
    *(void **)(&api.x11_surface_xid) = dlsym(gtk, "gdk_x11_surface_get_xid");
    *(void **)(&api.x11_surface_type) = dlsym(gtk, "gdk_x11_surface_get_type");
    load_x11(dlopen("libX11.so.6", RTLD_LAZY | RTLD_NOLOAD));
#endif
    api_ready = TRUE;
    return TRUE;
}

static gboolean is_a(gpointer object, GType type)
{
    return object && type && api.instance_is_a(object, type);
}

static gboolean is_window(GtkWidget *widget)
{
    return is_a(widget, api.window_type());
}

static gboolean is_wayland(GdkSurface *surface)
{
#ifdef GDK_WINDOWING_WAYLAND
    return api.wayland_surface_type && is_a(surface, api.wayland_surface_type());
#else
    (void)surface;
    return FALSE;
#endif
}

static gboolean is_x11(GdkSurface *surface)
{
#ifdef GDK_WINDOWING_X11
    return api.x11_surface_type && is_a(surface, api.x11_surface_type());
#else
    (void)surface;
    return FALSE;
#endif
}

static gboolean visible_and_mapped(GtkWidget *widget)
{
    return api.widget_visible(widget) && api.widget_mapped(widget);
}

static gboolean has_visible_close(GtkWidget *widget)
{
    if (!visible_and_mapped(widget)) return FALSE;
    const char *name = api.css_name(widget);
    if (name && strcmp(name, "button") == 0 && api.has_css_class(widget, "close"))
        return TRUE;
    for (GtkWidget *child = api.first_child(widget); child; child = api.next_sibling(child))
        if (has_visible_close(child)) return TRUE;
    return FALSE;
}

static gboolean has_window_controls(GtkWidget *widget)
{
    if (!api.widget_visible(widget)) return FALSE;
    const char *name = api.css_name(widget);
    if (name && strcmp(name, "windowcontrols") == 0 && has_visible_close(widget))
        return TRUE;
    for (GtkWidget *child = api.first_child(widget); child; child = api.next_sibling(child))
        if (has_window_controls(child)) return TRUE;
    return FALSE;
}

static gboolean window_owns_controls(GtkWidget *window, GdkSurface **surface)
{
    if (!api.widget_mapped(window)) return FALSE;
    GdkSurface *candidate = api.native_surface((GtkNative *)window);
    if (!candidate || api.surface_destroyed(candidate)) return FALSE;
    if (!has_window_controls(window)) return FALSE;
    *surface = candidate;
    return TRUE;
}

#ifdef GDK_WINDOWING_WAYLAND
static void wayland_controls_configure(void *data, struct wl_proxy *controls,
                                       uint32_t serial, uint32_t active, uint32_t glyph)
{
    (void)active;
    (void)glyph;
    WindowState *state = data;
    if (!controls) return;
    api.wl_proxy_marshal_flags(controls, CONTROLS_ACK_CONFIGURE, NULL,
                               api.wl_proxy_get_version(controls), 0, serial);
    if (state && state->window) api.queue_draw(state->window);
}

static void (*const controls_listener[])(void) = {
    (void (*)(void))wayland_controls_configure,
};

static WaylandState *ensure_wayland(GdkDisplay *display)
{
    if (!wayland_ready || api.display_closed(display)) return NULL;
    WaylandState *wayland = api.get_data(display, WAYLAND_KEY);
    if (wayland) return wayland;
    struct wl_proxy *connection = (struct wl_proxy *)api.wayland_display(display);
    if (!connection) return NULL;
    wayland = calloc(1, sizeof(*wayland));
    if (!wayland) return NULL;
    wayland->registry = api.wl_proxy_marshal_flags(connection, WL_DISPLAY_GET_REGISTRY,
        api.wl_registry_interface, api.wl_proxy_get_version(connection), 0, NULL);
    if (!wayland->registry) {
        free(wayland);
        return NULL;
    }
    api.wl_proxy_add_listener(wayland->registry, (void (**)(void))&registry_listener, wayland);
    api.set_data_full(display, WAYLAND_KEY, wayland, free);
    api.signal_connect(display, "closed", G_CALLBACK(wayland_display_closed), wayland, NULL, 0);
    return wayland;
}

static void declare_wayland(WindowState *state)
{
    if (state->controls) return;
    GdkDisplay *display = api.surface_display(state->surface);
    WaylandState *wayland = display ? ensure_wayland(display) : NULL;
    if (!wayland || !wayland->manager) return;
    struct wl_surface *surface = api.wayland_surface(state->surface);
    if (!surface) return;
    struct wl_proxy *controls = api.wl_proxy_marshal_flags(wayland->manager, 0,
        &kos_controls_interface, api.wl_proxy_get_version(wayland->manager), 0, NULL, surface);
    if (!controls) return;
    state->controls = controls;
    state->wayland = wayland;
    state->wayland_next = wayland->windows;
    wayland->windows = state;
    api.wl_proxy_add_listener(controls, (void (**)(void))controls_listener, state);
    /* Empty list with enabled=0 keeps GTK drawing its own buttons and only
     * opts this surface out of the legacy overlay. */
    struct wl_array buttons = {0, 0, NULL};
    api.wl_proxy_marshal_flags(controls, CONTROLS_SET_BUTTONS, NULL,
                               api.wl_proxy_get_version(controls), 0, &buttons, 0);
    api.queue_draw(state->window);
}

static void destroy_wayland(WindowState *state, gboolean send_request)
{
    if (!state->controls) return;
    struct wl_proxy *controls = state->controls;
    WindowState **link = &state->wayland->windows;
    while (*link && *link != state) link = &(*link)->wayland_next;
    if (*link == state) *link = state->wayland_next;
    state->controls = NULL;
    state->wayland = NULL;
    state->wayland_next = NULL;
    if (send_request)
        api.wl_proxy_marshal_flags(controls, CONTROLS_DESTROY, NULL,
            api.wl_proxy_get_version(controls), WL_MARSHAL_FLAG_DESTROY);
    else
        api.wl_proxy_destroy(controls);
}

static void drop_wayland_manager(WaylandState *wayland)
{
    while (wayland->windows) destroy_wayland(wayland->windows, FALSE);
    if (wayland->manager) api.wl_proxy_destroy(wayland->manager);
    wayland->manager = NULL;
    wayland->manager_name = 0;
}

static void wayland_display_closed(GdkDisplay *display, gboolean error, gpointer data)
{
    (void)display;
    (void)error;
    WaylandState *wayland = data;
    drop_wayland_manager(wayland);
    api.wl_proxy_destroy(wayland->registry);
    wayland->registry = NULL;
}
#endif

#ifdef GDK_WINDOWING_X11
static void declare_x11(WindowState *state)
{
    if (state->x11_set) return;
    if (!api.x11_display || !api.x11_surface_xid
        || !api.x_change_property || !api.x_intern_atom || !api.x_flush) return;
    GdkDisplay *display = api.surface_display(state->surface);
    void *xdisplay = display ? api.x11_display(display) : NULL;
    unsigned long xid = api.x11_surface_xid(state->surface);
    if (!xdisplay || !xid) return;
    if (x11_cache_display != xdisplay || !x11_cache_atom) {
        x11_cache_display = xdisplay;
        x11_cache_atom = api.x_intern_atom(xdisplay, X_PROPERTY, 0 /* False */);
        if (!x11_cache_atom) return;
    }
    const unsigned long value = 1;
    api.x_change_property(xdisplay, xid, x11_cache_atom, 6 /* XA_CARDINAL */,
                          32, 0 /* PropModeReplace */, (const unsigned char *)&value, 1);
    api.x_flush(xdisplay);
    state->x11_set = TRUE;
}

static void delete_x11(WindowState *state)
{
    if (!state->x11_set) return;
    state->x11_set = FALSE;
    if (!state->surface || api.surface_destroyed(state->surface)
        || !api.x_delete_property) return;
    GdkDisplay *display = api.surface_display(state->surface);
    void *xdisplay = display ? api.x11_display(display) : NULL;
    unsigned long xid = xdisplay ? api.x11_surface_xid(state->surface) : 0;
    if (xdisplay && xid && x11_cache_atom)
        api.x_delete_property(xdisplay, xid, x11_cache_atom);
    if (xdisplay && api.x_flush) api.x_flush(xdisplay);
}
#endif

static void release(WindowState *state, gboolean delete_property)
{
#ifdef GDK_WINDOWING_WAYLAND
    destroy_wayland(state, TRUE);
#endif
#ifdef GDK_WINDOWING_X11
    if (delete_property) delete_x11(state);
    else state->x11_set = FALSE; /* The X window dies with its properties. */
#else
    (void)delete_property;
#endif
    if (state->surface) {
        api.object_unref(state->surface);
        state->surface = NULL;
    }
}

static void free_state(gpointer data)
{
    WindowState *state = data;
    release(state, FALSE);
    free(state);
}

static void inspect_window(GtkWidget *window)
{
    GdkSurface *surface = NULL;
    gboolean native = window_owns_controls(window, &surface);
    WindowState *state = api.get_data(window, STATE_KEY);
    if (!native) {
        if (state) release(state, TRUE);
        return;
    }
    if (!state) {
        state = calloc(1, sizeof(*state));
        if (!state) return;
        state->window = window;
        api.set_data_full(window, STATE_KEY, state, free_state);
    }
    if (state->surface != surface) {
        release(state, TRUE);
        state->surface = api.object_ref(surface);
    }
    if (is_wayland(surface)) {
#ifdef GDK_WINDOWING_WAYLAND
        declare_wayland(state);
#endif
    } else if (is_x11(surface)) {
#ifdef GDK_WINDOWING_X11
        declare_x11(state);
#endif
    }
}

static gboolean inspect(gpointer unused)
{
    (void)unused;
    idle = 0;
    GdkDisplay *display = api.default_display();
    if (!display) return G_SOURCE_REMOVE; /* GTK is loaded but not initialized yet. */
    GList *windows = api.toplevels();
    for (GList *it = windows; it; it = it->next) {
        GtkWidget *window = it->data;
        if (is_window(window)) inspect_window(window);
    }
    api.list_free(windows);
    return G_SOURCE_REMOVE;
}

static void schedule(void)
{
    if (!api_ready || idle) return;
    idle = api.idle_add(G_PRIORITY_DEFAULT_IDLE, inspect, NULL, NULL);
}

static gboolean widget_event(GSignalInvocationHint *hint, guint count,
                             const GValue *values, gpointer data)
{
    (void)hint;
    (void)data;
    if (count < 1) return TRUE;
    GtkWidget *widget = api.value_object(&values[0]);
    if (!widget) return TRUE;
    if (is_window(widget)) {
        schedule();
        return TRUE;
    }
    const char *name = api.css_name(widget);
    if ((name && strcmp(name, "windowcontrols") == 0) || api.has_css_class(widget, "close"))
        schedule();
    return TRUE;
}

static void start(void)
{
    if (started || !resolve()) return;
    /* Never touch GtkWidget signals before GTK has opened its display. */
    if (!api.default_display()) return;
    started = TRUE;
    GType type = api.widget_type();
    guint map = api.signal_lookup("map", type);
    guint unmap = api.signal_lookup("unmap", type);
    if (map) api.emission_hook(map, 0, widget_event, NULL, NULL);
    if (unmap) api.emission_hook(unmap, 0, widget_event, NULL, NULL);
    schedule();
}

static gboolean start_idle(gpointer unused)
{
    (void)unused;
    start();
    return G_SOURCE_REMOVE;
}

/* GTK 4 removed GTK modules. g_application_run and gtk_window_present have the
 * same ABI in GTK 3 and 4 and cover both GtkApplication and plain GTK 4 apps;
 * g_module_symbol covers GObject Introspection bindings (PyGObject, GJS) that
 * look up those symbols directly on loaded shared libraries via gmodule.
 * gtk_init is deliberately not interposed because its GTK 3 signature differs
 * and a global override would break every GTK 3 process in the session. */
API int g_application_run(GApplication *application, int argc, char **argv)
{
    if (!real_application_run) *(void **)(&real_application_run) = dlsym(RTLD_NEXT, "g_application_run");
    if (!real_application_run) return 1;
    /* GtkApplication's internal gtk_init() may bypass interposition. Its
     * startup runs before the first main-loop iteration, so attach from an
     * idle instead of touching GTK before it is initialized. */
    if (resolve() && !started)
        api.idle_add(G_PRIORITY_DEFAULT_IDLE, start_idle, NULL, NULL);
    return real_application_run(application, argc, argv);
}

API void gtk_window_present(GtkWindow *window)
{
    /* A mixed process can load GTK 3 and GTK 4. Dispatch on the window's own
     * type so a GTK 3 window is never handed to GTK 4's present. */
    if (resolve() && is_a(window, api.widget_type())) {
        api.window_present(window);
        start();
        return;
    }
    static void (*real)(GtkWindow *);
    if (!real) {
        void *gtk3 = dlopen("libgtk-3.so.0", RTLD_LAZY | RTLD_NOLOAD);
        if (gtk3) *(void **)(&real) = dlsym(gtk3, "gtk_window_present");
        if (!real) *(void **)(&real) = dlsym(RTLD_NEXT, "gtk_window_present");
    }
    if (real) real(window);
}

static void maybe_interpose_module_symbol(const char *symbol_name, gpointer *symbol)
{
    if (!symbol_name || !symbol || !*symbol) return;
    if (strcmp(symbol_name, "g_application_run") == 0) {
        if (resolve()) {
            if (!real_application_run && *symbol != (gpointer)g_application_run)
                *(void **)(&real_application_run) = *symbol;
            *symbol = (gpointer)g_application_run;
        }
    } else if (strcmp(symbol_name, "gtk_window_present") == 0) {
        /* Only replace GTK 4's gtk_window_present so mixed GTK 3/4 processes
         * keep GTK 3's own symbol untouched. */
        if (resolve() && *symbol == (gpointer)api.window_present)
            *symbol = (gpointer)gtk_window_present;
    }
}

API gboolean g_module_symbol(GModule *module, const gchar *symbol_name, gpointer *symbol)
{
    static gboolean (*real)(GModule *, const gchar *, gpointer *);
    if (!real) {
        *(void **)(&real) = dlsym(RTLD_NEXT, "g_module_symbol");
        if (!real) {
            void *gmodule = dlopen("libgmodule-2.0.so.0", RTLD_LAZY | RTLD_NOLOAD);
            if (gmodule) *(void **)(&real) = dlsym(gmodule, "g_module_symbol");
        }
    }
    if (!real) return FALSE;
    gboolean ok = real(module, symbol_name, symbol);
    if (ok) maybe_interpose_module_symbol(symbol_name, symbol);
    return ok;
}

#ifdef GDK_WINDOWING_WAYLAND
static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version)
{
    WaylandState *wayland = data;
    if (wayland->manager || version < 2 || strcmp(interface, MANAGER_INTERFACE) != 0) return;
    wayland->manager = api.wl_proxy_marshal_flags((struct wl_proxy *)registry, WL_REGISTRY_BIND,
        &kos_manager_interface, 2, 0, name, MANAGER_INTERFACE, 2u, NULL);
    if (wayland->manager) {
        wayland->manager_name = name;
        schedule();
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name)
{
    (void)registry;
    WaylandState *wayland = data;
    if (wayland->manager && name == wayland->manager_name)
        drop_wayland_manager(wayland);
}

static const struct wl_registry_listener registry_listener = {
    registry_global,
    registry_global_remove,
};
#endif
