cmake_minimum_required(VERSION 3.21)
project(kos-gtk4-window-controls LANGUAGES C)
find_package(PkgConfig REQUIRED)
# Headers only: the observer must never declare a DT_NEEDED on libgtk-4.
pkg_check_modules(GTK4 REQUIRED gtk4)
pkg_check_modules(WAYLAND_CLIENT REQUIRED wayland-client)
add_library(kos-gtk4-window-controls SHARED observer.c)
target_include_directories(kos-gtk4-window-controls PRIVATE
    ${GTK4_INCLUDE_DIRS} ${WAYLAND_CLIENT_INCLUDE_DIRS})
target_compile_options(kos-gtk4-window-controls PRIVATE
    ${GTK4_CFLAGS_OTHER} ${WAYLAND_CLIENT_CFLAGS_OTHER}
    -fvisibility=hidden -Wall -Wextra)
# libdl may be separate from libc. GTK, GLib, Wayland and Xlib are resolved lazily.
target_link_libraries(kos-gtk4-window-controls PRIVATE ${CMAKE_DL_LIBS})
# Fail the build if a toolkit symbol ever creeps in as a hard dependency.
target_link_options(kos-gtk4-window-controls PRIVATE -Wl,--no-undefined)
set_target_properties(kos-gtk4-window-controls PROPERTIES AUTOMOC OFF)
install(TARGETS kos-gtk4-window-controls LIBRARY DESTINATION lib)

if(BUILD_TESTING)
    add_executable(kos-gtk4-wayland-lifecycle-test
        ${CMAKE_CURRENT_SOURCE_DIR}/../../../tests/gtk-buttons/gtk4_wayland_lifecycle.c)
    target_include_directories(kos-gtk4-wayland-lifecycle-test PRIVATE
        ${GTK4_INCLUDE_DIRS} ${WAYLAND_CLIENT_INCLUDE_DIRS})
    target_compile_options(kos-gtk4-wayland-lifecycle-test PRIVATE
        ${GTK4_CFLAGS_OTHER} ${WAYLAND_CLIENT_CFLAGS_OTHER} -Wall -Wextra)
    target_link_libraries(kos-gtk4-wayland-lifecycle-test PRIVATE ${CMAKE_DL_LIBS})
    set_target_properties(kos-gtk4-wayland-lifecycle-test PROPERTIES AUTOMOC OFF)
    add_test(NAME kos-window.gtk4-wayland-lifecycle COMMAND kos-gtk4-wayland-lifecycle-test)
    set_tests_properties(kos-window.gtk4-wayland-lifecycle PROPERTIES
        LABELS logic SKIP_RETURN_CODE 77 TIMEOUT 10)
endif()
