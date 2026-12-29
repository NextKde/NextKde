cmake_minimum_required(VERSION 3.21)

project(kos-platform LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

# Optional for builders without Fcitx. kosctl installs these dependencies for
# normal desktop builds; the runtime switch reports a missing adapter clearly.
find_package(Fcitx5Core 5.0.24 QUIET)
find_package(Fcitx5ModuleDBus QUIET)
if(Fcitx5Core_FOUND AND Fcitx5ModuleDBus_FOUND)
    add_subdirectory(fcitx-panel)
else()
    message(STATUS "Fcitx5 panel adapter unavailable (Fcitx5Core/ModuleDBus headers missing)")
endif()

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Concurrent DBus Gui Network)
find_package(KF6CoreAddons REQUIRED)
find_package(KF6Config REQUIRED)
find_package(KF6IconThemes REQUIRED)
find_package(KF6GlobalAccel REQUIRED)
find_package(KF6KIO REQUIRED)
if(NOT TARGET kos-flatpak-client)
    add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/flatpak-client ${CMAKE_CURRENT_BINARY_DIR}/flatpak-client)
endif()
# The depth engine is the only part of the platform that needs OpenCV and the
# ONNX Runtime, so it follows KOS_SPATIAL_ENABLED (resolved from
# KOS_BUILD_SPATIAL in the top-level file) instead of being unconditional. The
# model a build like this would use is still a user-cache download.
if(KOS_SPATIAL_ENABLED)
    add_subdirectory(${CMAKE_SOURCE_DIR}/services/ai ${CMAKE_BINARY_DIR}/services/ai)
endif()

qt_standard_project_setup()

set(kos_platform_sources
    src/daemon/main.cpp
    src/daemon/KWinShortcutConflicts.cpp
    src/daemon/KWinShortcutConflicts.h
    src/daemon/PlatformServer.cpp
    src/daemon/PlatformDbus.cpp
    src/daemon/PowerProfilesBus.cpp
    src/daemon/PowerProfilesBus.h
    src/daemon/PlatformNetworkConnect.cpp
    src/daemon/PlatformNetworkRead.cpp
    src/daemon/PlatformPaths.cpp
    src/daemon/PlatformProcess.cpp
    src/daemon/PlatformServerAppMenu.cpp
    src/daemon/GtkMenuBridge.cpp
    src/daemon/GtkMenuBridge.h
    src/daemon/PlatformServerApplications.cpp
    src/daemon/NewWindowLaunch.cpp
    src/daemon/NewWindowLaunch.h
    src/daemon/IndependentAppWidgets.cpp
    src/daemon/IndependentAppWidgets.h
    src/daemon/WidgetPackageIndex.cpp
    src/daemon/WidgetPackageIndex.h
    src/daemon/TrashWatcher.cpp
    src/daemon/TrashWatcher.h
    src/daemon/PlatformServerAudio.cpp
    src/daemon/BluetoothData.h
    src/daemon/PlatformServerBluetooth.cpp
    src/daemon/ClipboardKeeper.cpp
    src/daemon/ClipboardKeeper.h
    src/daemon/PlatformServerClipboard.cpp
    src/daemon/PlatformServerClipboardPins.cpp
    src/daemon/PlatformServerDesktop.cpp
    src/daemon/PlatformServerDisplay.cpp
    src/daemon/PlatformServerFiles.cpp
    src/daemon/FileSearch.cpp
    src/daemon/FileSearch.h
    src/daemon/FileSearchSettings.cpp
    src/daemon/FileSearchSettings.h
    src/daemon/BatteryData.h
    src/daemon/PlatformServerPower.cpp
    src/daemon/PlatformServerNetwork.cpp
    src/daemon/PlatformServerState.cpp
    src/daemon/PlatformServerTheme.cpp
    src/daemon/PlatformServerTray.cpp
    src/daemon/PlatformServerWallpaper.cpp
    src/daemon/PlatformServerWatches.cpp
    src/daemon/PlatformServerWindows.cpp
    src/daemon/KimpanelBridge.cpp
    src/daemon/KimpanelBridge.h
    src/daemon/PlatformServerInputMethod.cpp
    src/daemon/PlatformClipboardStorage.h
    src/daemon/PlatformDbus.h
    src/daemon/PlatformNetworkBackend.h
    src/daemon/PlatformPaths.h
    src/daemon/PlatformProcess.h
    src/daemon/PlatformServer.h
    src/daemon/KeepAwakeLease.cpp
    src/daemon/KeepAwakeLease.h
    src/daemon/Shortcuts.cpp
    src/daemon/Shortcuts.h
    src/kwin/KWinBridge.cpp
    src/kwin/KWinBridge.h
    src/kwin/DesktopTransitionMonitor.cpp
    src/kwin/DesktopTransitionMonitor.h
    src/wallpaper/PlasmaWallpaperAdapter.cpp
    src/wallpaper/PlasmaWallpaperAdapter.h
    src/ai/AiWorkerClient.cpp
    src/ai/AiWorkerClient.h
)

if(BUILD_TESTING)
    find_package(Qt6 REQUIRED COMPONENTS Test)
    qt_add_executable(kos-file-search-test
        tests/test_file_search.cpp src/daemon/FileSearch.cpp src/daemon/FileSearch.h)
    target_link_libraries(kos-file-search-test PRIVATE
        Qt6::Core Qt6::Test KF6::KIOCore KF6::CoreAddons)
    add_test(NAME kos-platform.file-search COMMAND kos-file-search-test)
    set_tests_properties(kos-platform.file-search PROPERTIES LABELS "platform;data" TIMEOUT 30)

    qt_add_executable(kos-independent-app-widgets-test
        tests/test_independent_app_widgets.cpp src/daemon/IndependentAppWidgets.cpp)
    target_include_directories(kos-independent-app-widgets-test PRIVATE src/daemon)
    target_link_libraries(kos-independent-app-widgets-test PRIVATE
        Qt6::Core Qt6::Test KF6::ConfigCore kos-flatpak-client)
    add_test(NAME kos-platform.independent-app-widgets COMMAND kos-independent-app-widgets-test)
    set_tests_properties(kos-platform.independent-app-widgets PROPERTIES
        WORKING_DIRECTORY ${CMAKE_SOURCE_DIR} LABELS "platform;data" TIMEOUT 30)

    qt_add_executable(kos-new-window-launch-test
        tests/test_new_window_launch.cpp
        src/daemon/NewWindowLaunch.cpp
        src/daemon/NewWindowLaunch.h)
    target_include_directories(kos-new-window-launch-test PRIVATE src/daemon)
    target_link_libraries(kos-new-window-launch-test PRIVATE
        Qt6::Core Qt6::Test KF6::ConfigCore KF6::KIOGui KF6::Service)
    add_test(NAME kos-platform.new-window-launch COMMAND kos-new-window-launch-test)
    set_tests_properties(kos-platform.new-window-launch PROPERTIES
        LABELS "platform;applications" TIMEOUT 30)

    qt_add_executable(kos-widget-package-index-test
        tests/test_widget_package_index.cpp src/daemon/WidgetPackageIndex.cpp)
    target_include_directories(kos-widget-package-index-test PRIVATE src/daemon)
    target_link_libraries(kos-widget-package-index-test PRIVATE Qt6::Core Qt6::Test)
    add_test(NAME kos-platform.widget-package-index COMMAND kos-widget-package-index-test)
    set_tests_properties(kos-platform.widget-package-index PROPERTIES
        WORKING_DIRECTORY ${CMAKE_SOURCE_DIR} LABELS "platform;data" TIMEOUT 30)

    qt_add_executable(kos-trash-watcher-test
        tests/test_trash_watcher.cpp
        src/daemon/TrashWatcher.cpp
        src/daemon/TrashWatcher.h)
    target_include_directories(kos-trash-watcher-test PRIVATE src/daemon)
    target_link_libraries(kos-trash-watcher-test PRIVATE Qt6::Core Qt6::Test)
    add_test(NAME kos-platform.trash-watcher COMMAND kos-trash-watcher-test)
    set_tests_properties(kos-platform.trash-watcher PROPERTIES
        LABELS "platform;data" TIMEOUT 30)

    qt_add_executable(kos-gtk-menu-bridge-test
        tests/test_gtk_menu_bridge.cpp
        src/daemon/GtkMenuBridge.cpp
        src/daemon/GtkMenuBridge.h)
    target_include_directories(kos-gtk-menu-bridge-test PRIVATE src/daemon)
    target_link_libraries(kos-gtk-menu-bridge-test PRIVATE Qt6::Core Qt6::DBus Qt6::Test xcb)
    add_test(NAME kos-platform.gtk-menu-bridge COMMAND kos-gtk-menu-bridge-test)
    set_tests_properties(kos-platform.gtk-menu-bridge PROPERTIES
        LABELS "platform;data" TIMEOUT 30)

    qt_add_executable(kos-status-panel-data-test tests/test_status_panel_data.cpp)
    target_link_libraries(kos-status-panel-data-test PRIVATE Qt6::Core)
    add_test(NAME kos-platform.status-panel-data COMMAND kos-status-panel-data-test)
    set_tests_properties(kos-platform.status-panel-data PROPERTIES LABELS "platform;data")

    qt_add_executable(kos-bluetooth-data-test tests/test_bluetooth_data.cpp)
    target_link_libraries(kos-bluetooth-data-test PRIVATE Qt6::Core)
    add_test(NAME kos-platform.bluetooth-data COMMAND kos-bluetooth-data-test)
    set_tests_properties(kos-platform.bluetooth-data PROPERTIES LABELS "platform;data")

    qt_add_executable(kos-kde-theme-catalog-test tests/test_kde_theme_catalog.cpp)
    target_include_directories(kos-kde-theme-catalog-test PRIVATE app-catalog)
    target_link_libraries(kos-kde-theme-catalog-test PRIVATE Qt6::Core kos-app-catalog)
    add_test(NAME kos-platform.kde-theme-catalog COMMAND kos-kde-theme-catalog-test)
    set_tests_properties(kos-platform.kde-theme-catalog PROPERTIES
        WORKING_DIRECTORY ${CMAKE_SOURCE_DIR} LABELS "platform" TIMEOUT 120)

    qt_add_executable(kos-power-profiles-bus-test
        tests/test_power_profiles_bus.cpp
        src/daemon/PlatformDbus.cpp
        src/daemon/PowerProfilesBus.cpp)
    target_link_libraries(kos-power-profiles-bus-test PRIVATE Qt6::Core Qt6::DBus)
    find_program(DBUS_DAEMON_EXECUTABLE dbus-daemon)
    if(DBUS_DAEMON_EXECUTABLE)
        add_test(NAME kos-platform.power-profiles-bus COMMAND kos-power-profiles-bus-test)
        set_tests_properties(kos-platform.power-profiles-bus PROPERTIES LABELS platform TIMEOUT 20)
    endif()
endif()

# Receive the clipboard offer directly. A separate wl-paste invocation can
# race the next owner or miss a short-lived screenshot application entirely.
find_package(PkgConfig REQUIRED)
pkg_check_modules(WAYLAND_CLIENT REQUIRED IMPORTED_TARGET wayland-client)
pkg_check_modules(WAYLAND_PROTOCOLS REQUIRED wayland-protocols>=1.39)
pkg_get_variable(WAYLAND_PROTOCOLS_DIR wayland-protocols pkgdatadir)
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)
set(clipboard_xml "${WAYLAND_PROTOCOLS_DIR}/staging/ext-data-control/ext-data-control-v1.xml")
add_custom_command(OUTPUT clipboard-client.h clipboard-protocol.c
    COMMAND ${WAYLAND_SCANNER} client-header "${clipboard_xml}" clipboard-client.h
    COMMAND ${WAYLAND_SCANNER} private-code "${clipboard_xml}" clipboard-protocol.c
    DEPENDS "${clipboard_xml}" VERBATIM)
add_library(kos-clipboard-protocol STATIC clipboard-client.h clipboard-protocol.c)
set_target_properties(kos-clipboard-protocol PROPERTIES AUTOMOC OFF)
target_include_directories(kos-clipboard-protocol PUBLIC ${CMAKE_CURRENT_BINARY_DIR})
target_link_libraries(kos-clipboard-protocol PUBLIC PkgConfig::WAYLAND_CLIENT)

qt_add_executable(kos-platform ${kos_platform_sources})
set_target_properties(kos-platform PROPERTIES
    INSTALL_RPATH "$ORIGIN/../lib")

target_link_libraries(kos-platform PRIVATE
    Qt6::Core
    Qt6::Concurrent
    Qt6::DBus
    Qt6::Gui
    Qt6::Network
    KF6::CoreAddons
    KF6::ConfigCore
    KF6::IconThemes
    KF6::GlobalAccel
    kos-clipboard-protocol
    KF6::KIOGui
    kos-flatpak-client
    xcb
)

if(KOS_SPATIAL_ENABLED)
    qt_add_executable(kos-ai-worker
        ${CMAKE_SOURCE_DIR}/services/ai/worker/main.cpp
    )
    target_link_libraries(kos-ai-worker PRIVATE kos-ai Qt6::Core)
    set_target_properties(kos-ai-worker PROPERTIES
        INSTALL_RPATH "$ORIGIN/../lib")

    install(TARGETS kos-platform kos-ai-worker
        RUNTIME DESTINATION libexec
    )
else()
    install(TARGETS kos-platform
        RUNTIME DESTINATION libexec
    )
endif()

set(KOS_PLATFORM_KWIN_SCRIPT_SOURCE
    "${CMAKE_CURRENT_SOURCE_DIR}/../kwin/window-bridge.js"
    CACHE FILEPATH "KWin script installed with the platform daemon")
install(FILES ${KOS_PLATFORM_KWIN_SCRIPT_SOURCE}
    DESTINATION share/kos/platform/kwin
)

# Startup smoke for the daemon itself: run the freshly built binary on a
# private session bus, wait for its READY line, answer-check platform.ping
# and confirm SIGTERM stops it cleanly. It needs an interpreter and
# dbus-run-session, so it registers only when both exist.
if(BUILD_TESTING)
    qt_add_executable(kos-ai-worker-fake tests/fake_ai_worker.cpp)
    target_link_libraries(kos-ai-worker-fake PRIVATE Qt6::Core)
    set_target_properties(kos-ai-worker-fake PROPERTIES
        OUTPUT_NAME kos-ai-worker
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/ai-worker-test")

    qt_add_executable(kos-ai-worker-client-test
        tests/test_ai_worker_client.cpp
        src/ai/AiWorkerClient.cpp
        src/ai/AiWorkerClient.h)
    target_link_libraries(kos-ai-worker-client-test PRIVATE Qt6::Core)
    set_target_properties(kos-ai-worker-client-test PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/ai-worker-test")
    add_dependencies(kos-ai-worker-client-test kos-ai-worker-fake)
    add_test(NAME kos-platform.ai-worker-client
        COMMAND $<TARGET_FILE:kos-ai-worker-client-test>)
    set_tests_properties(kos-platform.ai-worker-client PROPERTIES
        LABELS platform
        TIMEOUT 10)
endif()

if(BUILD_TESTING)
    if(NOT KOS_PYTHON_EXECUTABLE)
        find_program(KOS_PYTHON_EXECUTABLE NAMES python3 python)
    endif()
    find_program(DBUS_RUN_SESSION_EXECUTABLE dbus-run-session)
    if(DBUS_RUN_SESSION_EXECUTABLE)
        # CI supplies a Dock effect built against this exact virtual KWin.
        add_executable(kos-animation-lifecycle-test EXCLUDE_FROM_ALL tests/animation_lifecycle.cpp)
        target_link_libraries(kos-animation-lifecycle-test PRIVATE Qt6::Core Qt6::DBus KF6::ConfigCore)

        qt_add_executable(kos-desktop-transition-test
            tests/test_desktop_transition.cpp
            src/kwin/DesktopTransitionMonitor.cpp
            src/kwin/DesktopTransitionMonitor.h)
        target_link_libraries(kos-desktop-transition-test PRIVATE Qt6::Core Qt6::DBus)
        add_test(NAME kos-platform.desktop-transition
            COMMAND ${DBUS_RUN_SESSION_EXECUTABLE} -- $<TARGET_FILE:kos-desktop-transition-test>)
        set_tests_properties(kos-platform.desktop-transition PROPERTIES LABELS platform TIMEOUT 20)

        qt_add_executable(kos-keep-awake-test tests/test_keep_awake.cpp)
        target_link_libraries(kos-keep-awake-test PRIVATE Qt6::Core Qt6::DBus Qt6::Network)
        add_test(NAME kos-platform.keep-awake
            COMMAND ${DBUS_RUN_SESSION_EXECUTABLE} -- $<TARGET_FILE:kos-keep-awake-test>
                $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.keep-awake PROPERTIES LABELS platform TIMEOUT 60)

        qt_add_executable(kos-session-lock-test tests/test_session_lock.cpp)
        target_link_libraries(kos-session-lock-test PRIVATE Qt6::Core Qt6::DBus Qt6::Network)
        add_test(NAME kos-platform.session-lock
            COMMAND ${DBUS_RUN_SESSION_EXECUTABLE} -- $<TARGET_FILE:kos-session-lock-test>
                $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.session-lock PROPERTIES LABELS platform TIMEOUT 30)

        # The KWin conflict repair talks to kglobalaccel over the session bus,
        # so the test runs on a private bus under dbus-run-session with a fake
        # daemon: it proves both the bytes on the wire (a(ssssssaiai)) and the
        # exact repair call (release Meta+Tab, keep Alt+Tab, SetPresent set).
        qt_add_executable(kos-kwin-shortcut-conflict-test
            tests/test_shortcut_conflicts.cpp
            src/daemon/KWinShortcutConflicts.cpp
            src/daemon/KWinShortcutConflicts.h)
        target_link_libraries(kos-kwin-shortcut-conflict-test PRIVATE
            Qt6::Core
            Qt6::DBus
            Qt6::Gui)
        add_test(NAME kos-platform.kwin-shortcut-conflict
            COMMAND ${DBUS_RUN_SESSION_EXECUTABLE} --
                $<TARGET_FILE:kos-kwin-shortcut-conflict-test>)
        set_tests_properties(kos-platform.kwin-shortcut-conflict PROPERTIES
            LABELS platform
            TIMEOUT 30)
    endif()
    if(KOS_PYTHON_EXECUTABLE AND DBUS_RUN_SESSION_EXECUTABLE)
        qt_add_executable(kos-kimpanel-probe tests/kimpanel_probe.cpp
            src/daemon/KimpanelBridge.cpp src/daemon/KimpanelBridge.h src/daemon/PlatformDbus.cpp)
        target_include_directories(kos-kimpanel-probe PRIVATE src/daemon)
        target_link_libraries(kos-kimpanel-probe PRIVATE Qt6::Core Qt6::DBus KF6::ConfigCore)
        add_test(NAME kos-platform.kimpanel
            COMMAND ${KOS_PYTHON_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_kimpanel.py
                $<TARGET_FILE:kos-kimpanel-probe>)
        set_tests_properties(kos-platform.kimpanel PROPERTIES LABELS platform TIMEOUT 60)
        add_test(NAME kos-platform.brightness
            COMMAND ${KOS_PYTHON_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_brightness.py $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.brightness PROPERTIES LABELS platform TIMEOUT 40)
        add_test(NAME kos-platform.appmenu
            COMMAND ${KOS_PYTHON_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_appmenu.py $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.appmenu PROPERTIES LABELS platform TIMEOUT 40)
        add_test(NAME kos-platform.status-panel-operations
            COMMAND ${KOS_PYTHON_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_status_panel_operations.py $<TARGET_FILE:kos-platform> $<TARGET_FILE:kos-power-profiles-bus-test>)
        set_tests_properties(kos-platform.status-panel-operations PROPERTIES LABELS platform TIMEOUT 30)
        add_test(NAME kos-platform.startup
            COMMAND ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_platform_startup.py
                $<TARGET_FILE:kos-platform>
        )
        set_tests_properties(kos-platform.startup PROPERTIES
            LABELS platform
            TIMEOUT 60
        )
        # Real clipboard clients on a private virtual KWin: data-control is a
        # compositor protocol, so the offscreen platform cannot show the loss.
        find_package(KF6GuiAddons REQUIRED)
        qt_add_executable(kos-clipboard-source tests/clipboard_source.cpp tests/clipboard_stream.cpp)
        target_link_libraries(kos-clipboard-source PRIVATE Qt6::Gui KF6::GuiAddons kos-clipboard-protocol)
        add_test(NAME kos-platform.clipboard-keeper
            COMMAND ${DBUS_RUN_SESSION_EXECUTABLE} -- ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_clipboard_keeper.py
                $<TARGET_FILE:kos-platform> $<TARGET_FILE:kos-clipboard-source>)
        set_tests_properties(kos-platform.clipboard-keeper PROPERTIES
            LABELS platform SKIP_RETURN_CODE 77 TIMEOUT 120)
        # Destination-shape contract for file.copy: a path that already exists
        # must be replaceable, and the shapes that must stay rejected (a
        # symlink, a missing component under a file) must keep failing.
        add_test(NAME kos-platform.media-feedback
            COMMAND ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_media_feedback.py
                $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.media-feedback PROPERTIES LABELS platform TIMEOUT 60)
        add_test(NAME kos-platform.file-copy
            COMMAND ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_file_copy.py
                $<TARGET_FILE:kos-platform>
        )
        set_tests_properties(kos-platform.file-copy PROPERTIES
            LABELS platform
            TIMEOUT 60
        )
        add_test(NAME kos-platform.file-search-protocol
            COMMAND ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_file_search_protocol.py
                $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.file-search-protocol PROPERTIES LABELS platform TIMEOUT 60)
        add_test(NAME kos-platform.file-properties
            COMMAND ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_file_properties.py
                $<TARGET_FILE:kos-platform>)
        set_tests_properties(kos-platform.file-properties PROPERTIES LABELS platform TIMEOUT 60)
        # Desktop shortcuts are daemon-owned links to installed entries: the
        # client names an id and never supplies a source or destination.
        add_test(NAME kos-platform.desktop-shortcut
            COMMAND ${KOS_PYTHON_EXECUTABLE}
                ${CMAKE_CURRENT_SOURCE_DIR}/tests/test_desktop_shortcut.py
                $<TARGET_FILE:kos-platform>
        )
        set_tests_properties(kos-platform.desktop-shortcut PROPERTIES
            LABELS platform
            TIMEOUT 60
        )
    endif()
endif()
