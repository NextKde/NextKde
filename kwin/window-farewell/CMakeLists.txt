cmake_minimum_required(VERSION 3.21)

project(kos_farewell LANGUAGES CXX)
include(CTest)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(QT_MAJOR_VERSION 6)

find_package(ECM REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${CMAKE_MODULE_PATH} ${ECM_MODULE_PATH} ${ECM_KDE_MODULE_DIR})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)

find_package(Qt6 6.6 REQUIRED COMPONENTS Core DBus Gui Widgets OpenGL Network Xml)
find_package(KWin REQUIRED COMPONENTS kwineffects)

add_library(kos_farewell MODULE
    windowfarewelleffect.cpp
    main.cpp
)

target_link_libraries(kos_farewell PRIVATE
    Qt6::Core
    Qt6::DBus
    KWin::kwin
)
set_property(TARGET kos_farewell APPEND PROPERTY AUTOMOC_MACRO_NAMES
    KWIN_EFFECT_FACTORY_SUPPORTED_ENABLED)

# Since KWin 6.7 (master), presentTime was dropped from the prePaintScreen /
# prePaintWindow hooks and TimeLine::advance(RenderView*) replaced
# TimeLine::advance(std::chrono::milliseconds). Detect which API the installed
# KWin headers provide so the effect builds on both 6.6.x and 6.7+.
set(_kwin_effecthandler "")
get_target_property(_kwin_include_dirs KWin::kwin INTERFACE_INCLUDE_DIRECTORIES)
foreach(_dir ${_kwin_include_dirs})
    if(EXISTS "${_dir}/effect/effecthandler.h")
        set(_kwin_effecthandler "${_dir}/effect/effecthandler.h")
        break()
    endif()
endforeach()
if(NOT _kwin_effecthandler AND EXISTS "/usr/include/kwin/effect/effecthandler.h")
    set(_kwin_effecthandler "/usr/include/kwin/effect/effecthandler.h")
endif()
if(_kwin_effecthandler)
    file(READ "${_kwin_effecthandler}" _kwin_effecthandler_src)
    if(_kwin_effecthandler_src MATCHES "prePaintScreen\\(ScreenPrePaintData[^;]*std::chrono::milliseconds")
        message(STATUS "KWin API: prePaint hooks take presentTime (6.6-style)")
        target_compile_definitions(kos_farewell PRIVATE KOS_KWIN_PAINT_TIME_API)
    else()
        message(STATUS "KWin API: prePaint hooks without presentTime (6.7-style)")
    endif()
endif()

# KWin 6.8 propagates paint success through the effect chain. Detect the
# installed signature so older releases and distribution backports still work.
get_target_property(_kos_paint_includes KWin::kwin INTERFACE_INCLUDE_DIRECTORIES)
foreach(_dir IN LISTS _kos_paint_includes)
    if(EXISTS "${_dir}/effect/effect.h")
        file(READ "${_dir}/effect/effect.h" _kos_paint_header)
        if(_kos_paint_header MATCHES "bool drawWindow\\(")
            target_compile_definitions(kos_farewell PRIVATE KOS_KWIN_PAINT_RESULT_API)
        endif()
        break()
    endif()
endforeach()

install(TARGETS kos_farewell
    DESTINATION ${KDE_INSTALL_PLUGINDIR}/kwin/effects/plugins
    COMPONENT kwin_plugins)

# End-to-end check: a nested KWin on a private session bus loads the effect,
# the driver asserts the fade contract through the effect's D-Bus endpoint and
# through the platform daemon's session.farewell operation. Only registers when
# the whole stack can be launched (quickshell creates the fixture windows,
# dbus-run-session isolates the bus); a standalone effect build has no
# kos-platform target and skips it.
if(BUILD_TESTING)
    find_program(KOS_FAREWELL_QUICKSHELL NAMES quickshell qs)
    find_program(KOS_FAREWELL_KWIN NAMES kwin_wayland)
    find_program(KOS_FAREWELL_DBUS_RUN NAMES dbus-run-session)
    if(KOS_FAREWELL_QUICKSHELL AND KOS_FAREWELL_KWIN AND KOS_FAREWELL_DBUS_RUN
            AND TARGET kos-platform)
        add_test(NAME kos-farewell.functional
            COMMAND ${CMAKE_COMMAND} -E env
                "BUILD=${CMAKE_CURRENT_BINARY_DIR}"
                "DAEMON=$<TARGET_FILE:kos-platform>"
                "STAGE=${CMAKE_CURRENT_BINARY_DIR}/farewell-stage"
                "KOS_QUICKSHELL=${KOS_FAREWELL_QUICKSHELL}"
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/run_nested.sh)
        set_tests_properties(kos-farewell.functional PROPERTIES
            LABELS "ui;kwin" TIMEOUT 90 RUN_SERIAL TRUE)
    endif()
endif()
