// A short-lived Wayland client. Hand the requested pipes to the Python test
// and disconnect immediately, so the test controls EOF independently of the
// selection owner. Use file metadata so the text/image history watchers never request these pipes.
#include "clipboard-client.h"
#include <wayland-client.h>

#include <cstring>
#include <sys/socket.h>
#include <unistd.h>

namespace {
struct Source {
    wl_seat *seat = nullptr;
    ext_data_control_manager_v1 *manager = nullptr;
    int remaining = 0;
};

void sendPipe(void *data, ext_data_control_source_v1 *, const char *mime, int32_t fd)
{
    char type = !std::strcmp(mime, "x-special/gnome-copied-files") ? 'G' : 'K';
    iovec buffer{&type, 1};
    alignas(cmsghdr) char control[CMSG_SPACE(sizeof(fd))]{};
    msghdr message{};
    message.msg_iov = &buffer;
    message.msg_iovlen = 1;
    message.msg_control = control;
    message.msg_controllen = sizeof(control);
    auto *header = CMSG_FIRSTHDR(&message);
    header->cmsg_level = SOL_SOCKET;
    header->cmsg_type = SCM_RIGHTS;
    header->cmsg_len = CMSG_LEN(sizeof(fd));
    std::memcpy(CMSG_DATA(header), &fd, sizeof(fd));
    if (sendmsg(STDIN_FILENO, &message, 0) != 1)
        _exit(1);
    close(fd);
    --static_cast<Source *>(data)->remaining;
}
} // namespace

int streamClipboard(int count)
{
    auto *display = wl_display_connect(nullptr);
    if (!display)
        return 1;
    Source state;
    state.remaining = count;
    auto *registry = wl_display_get_registry(display);
    static const wl_registry_listener globals{
        [](void *data, wl_registry *registry, uint32_t id, const char *name, uint32_t) {
            auto *state = static_cast<Source *>(data);
            if (!std::strcmp(name, wl_seat_interface.name))
                state->seat = static_cast<wl_seat *>(wl_registry_bind(registry, id, &wl_seat_interface, 1));
            if (!std::strcmp(name, ext_data_control_manager_v1_interface.name))
                state->manager = static_cast<ext_data_control_manager_v1 *>(
                    wl_registry_bind(registry, id, &ext_data_control_manager_v1_interface, 1));
        },
        [](void *, wl_registry *, uint32_t) {}
    };
    wl_registry_add_listener(registry, &globals, &state);
    if (wl_display_roundtrip(display) < 0 || !state.seat || !state.manager)
        return 1;
    auto *device = ext_data_control_manager_v1_get_data_device(state.manager, state.seat);
    auto *source = ext_data_control_manager_v1_create_data_source(state.manager);
    static const ext_data_control_source_v1_listener listener{
        sendPipe, [](void *, auto *) { _exit(1); }
    };
    ext_data_control_source_v1_add_listener(source, &listener, &state);
    ext_data_control_source_v1_offer(source, "x-special/gnome-copied-files");
    if (count == 2)
        ext_data_control_source_v1_offer(source, "application/x-kde-cutselection");
    ext_data_control_device_v1_set_selection(device, source);
    while (state.remaining > 0 && wl_display_dispatch(display) >= 0) {}
    wl_display_disconnect(display);
    return state.remaining == 0 ? 0 : 1;
}
