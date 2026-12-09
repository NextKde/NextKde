#undef NDEBUG
#include "../../shared/gtk4/observer/observer.c"

#include <assert.h>
#include <stdarg.h>

#ifdef GDK_WINDOWING_WAYLAND
struct wl_proxy {
    gboolean destroyed;
};

static struct wl_proxy replacement_manager;
static unsigned requests;

static int fake_application_run(GApplication *application, int argc, char **argv)
{
    (void)application;
    (void)argc;
    (void)argv;
    return 0;
}

static void fake_gtk4_present(GtkWindow *window)
{
    (void)window;
}

static void fake_gtk3_present(GtkWindow *window)
{
    (void)window;
}

static void fake_other_symbol(void)
{
}

static void test_module_symbol_interposition(void)
{
    api_ready = TRUE;
    api.window_present = fake_gtk4_present;
    real_application_run = NULL;

    gpointer sym = (gpointer)fake_application_run;
    maybe_interpose_module_symbol("g_application_run", &sym);
    assert(real_application_run == fake_application_run);
    assert(sym == (gpointer)g_application_run);

    maybe_interpose_module_symbol("g_application_run", &sym);
    assert(real_application_run == fake_application_run);
    assert(sym == (gpointer)g_application_run);

    sym = (gpointer)fake_gtk4_present;
    maybe_interpose_module_symbol("gtk_window_present", &sym);
    assert(sym == (gpointer)gtk_window_present);

    sym = (gpointer)fake_gtk3_present;
    maybe_interpose_module_symbol("gtk_window_present", &sym);
    assert(sym == (gpointer)fake_gtk3_present);

    sym = (gpointer)fake_other_symbol;
    maybe_interpose_module_symbol("other_symbol", &sym);
    assert(sym == (gpointer)fake_other_symbol);

    api_ready = FALSE;
    api.window_present = NULL;
    real_application_run = NULL;
}

static void destroy_proxy(struct wl_proxy *proxy)
{
    assert(proxy && !proxy->destroyed);
    proxy->destroyed = TRUE;
}

static struct wl_proxy *marshal(struct wl_proxy *proxy, uint32_t opcode,
                                const struct wl_interface *interface, uint32_t version,
                                uint32_t flags, ...)
{
    assert(!proxy->destroyed);
    assert(opcode == WL_REGISTRY_BIND && interface == &kos_manager_interface);
    assert(version == 2 && flags == 0);
    va_list args;
    va_start(args, flags);
    assert(va_arg(args, uint32_t) == 9);
    assert(strcmp(va_arg(args, char *), MANAGER_INTERFACE) == 0);
    assert(va_arg(args, unsigned int) == 2);
    assert(va_arg(args, void *) == NULL);
    va_end(args);
    ++requests;
    return &replacement_manager;
}

int main(void)
{
    struct wl_proxy first_registry = {0}, first_manager = {0};
    struct wl_proxy second_registry = {0}, second_manager = {0};
    struct wl_proxy first_controls = {0}, second_controls = {0}, other_controls = {0};
    WaylandState first = {.registry = &first_registry, .manager = &first_manager, .manager_name = 7};
    WaylandState second = {.registry = &second_registry, .manager = &second_manager, .manager_name = 7};
    WindowState other = {.controls = &other_controls, .wayland = &second};
    WindowState hidden = {.controls = &second_controls, .wayland = &first};
    WindowState visible = {.controls = &first_controls, .wayland = &first, .wayland_next = &hidden};
    first.windows = &visible;
    second.windows = &other;
    api.wl_proxy_destroy = destroy_proxy;
    api.wl_proxy_marshal_flags = marshal;

    registry_global_remove(&first, (struct wl_registry *)first.registry, 8);
    assert(first.windows == &visible && !first_manager.destroyed);
    registry_global_remove(&first, (struct wl_registry *)first.registry, 7);
    assert(first_manager.destroyed && first_controls.destroyed && second_controls.destroyed);
    assert(!first.manager && !first.manager_name && !first.windows && !first_registry.destroyed);
    assert(!visible.controls && !visible.wayland && !visible.wayland_next);
    assert(!hidden.controls && !hidden.wayland);
    assert(other.controls == &other_controls && !other_controls.destroyed && !second_manager.destroyed);
    assert(requests == 0);

    registry_global(&first, (struct wl_registry *)first.registry, 9, MANAGER_INTERFACE, 1);
    assert(first.manager == NULL && requests == 0);
    registry_global(&first, (struct wl_registry *)first.registry, 9, MANAGER_INTERFACE, 2);
    assert(first.manager == &replacement_manager && first.manager_name == 9 && requests == 1);

    wayland_display_closed(NULL, FALSE, &second);
    assert(second_registry.destroyed && second_manager.destroyed && other_controls.destroyed);
    assert(!second.registry && !second.manager && !other.controls && !other.wayland);
    assert(!first_registry.destroyed && !replacement_manager.destroyed && requests == 1);
    wayland_display_closed(NULL, FALSE, &first);
    assert(first_registry.destroyed && replacement_manager.destroyed && requests == 1);
    test_module_symbol_interposition();
}
#else
int main(void)
{
    return 77;
}
#endif
