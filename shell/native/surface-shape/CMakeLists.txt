cmake_minimum_required(VERSION 3.21)
if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    project(KosSurfaceShape LANGUAGES C CXX)
    set(CMAKE_CXX_STANDARD 20)
    set(CMAKE_CXX_STANDARD_REQUIRED ON)
    set(CMAKE_AUTOMOC ON)
endif()

# The protocol shim below is a C source, and KOS is a C++-only project.  CMake
# will happily accept a ".c" file into a target whose language is not enabled,
# then quietly never build it: the plugin links, the wl_interface stays
# undefined, and dlopen reports "undefined symbol" only at run time.  Enabling C
# here -- in the directory that owns the source, not in the root project -- is
# what makes the shim real.
enable_language(C)

find_package(ECM REQUIRED NO_MODULE)
list(APPEND CMAKE_MODULE_PATH ${ECM_MODULE_PATH})
set(QT_MAJOR_VERSION 6)
include(KDEInstallDirs)
include(GNUInstallDirs)
find_package(WaylandScanner REQUIRED)
find_package(Wayland REQUIRED COMPONENTS Client)
find_package(Qt6 6.5 REQUIRED COMPONENTS Core DBus Gui GuiPrivate Qml Quick WaylandClient)

# Deliberately a plain variable, not CACHE: a cache entry outlives source
# layout changes (a build tree configured before a move keeps the old absolute
# path, and a non-FORCE cache set never corrects it, so reconfigure fails with
# a bare ninja "missing and no known rule" error). Nothing overrides this path
# -- the nix build used to pass -D with the identical file -- so the override
# knob was removed rather than guarded.
set(KOS_SURFACE_PROTOCOL_FILE "${CMAKE_CURRENT_SOURCE_DIR}/kos-surface-shape-v1.xml")
set(protocol_sources)
ecm_add_wayland_client_protocol(protocol_sources
    PROTOCOL "${KOS_SURFACE_PROTOCOL_FILE}"
    BASENAME kos-surface-shape-v1)
ecm_add_wayland_client_protocol(protocol_sources
    PROTOCOL "${CMAKE_CURRENT_SOURCE_DIR}/kos-window-controls-v1.xml"
    BASENAME kos-window-controls-v1)

add_library(kos_surface_shape MODULE
    cursoroverride.cpp
    filechangewatcher.cpp
    filechangewatcher.h
    startupinputmonitor.cpp
    surfaceshape.cpp
    windowcontrolslot.cpp
    surfaceshapeplugin.cpp
    ${protocol_sources}
)
target_include_directories(kos_surface_shape PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
target_link_libraries(kos_surface_shape PRIVATE
    Qt6::Core Qt6::DBus Qt6::Gui Qt6::GuiPrivate Qt6::Qml Qt6::Quick
    Qt6::WaylandClient Wayland::Client)
set_target_properties(kos_surface_shape PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/qml/Kos/SurfaceShape")

configure_file(qmldir "${CMAKE_BINARY_DIR}/qml/Kos/SurfaceShape/qmldir" COPYONLY)

# KDE_INSTALL_QMLDIR resolves to <prefix>/lib/qml, which is not a path Qt
# searches: QT_INSTALL_QML is <prefix>/lib/qt6/qml, and every module on the
# system -- KWin's own org/kde/kwin included -- lives there. Installing into
# lib/qml would leave the module unreachable unless every launcher exported
# QML2_IMPORT_PATH, so the shell would fail on the installed path while the
# source tree (which kosctl points at the build dir) kept working.
if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    set(KOS_SURFACE_QML_DEST "${CMAKE_INSTALL_LIBDIR}/qt6/qml")
else()
    set(KOS_SURFACE_QML_DEST "${QT6_INSTALL_QML}")
endif()
install(TARGETS kos_surface_shape
    DESTINATION ${KOS_SURFACE_QML_DEST}/Kos/SurfaceShape
    COMPONENT kwin_plugins)
install(FILES qmldir
    DESTINATION ${KOS_SURFACE_QML_DEST}/Kos/SurfaceShape
    COMPONENT kwin_plugins)
