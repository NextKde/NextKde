cmake_minimum_required(VERSION 3.21)

project(KosAiEngine LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core)
find_package(Qt6 6.5 QUIET COMPONENTS Qml Quick3D)

add_subdirectory(.. kos-ai)

qt_add_executable(kos-ai-worker
    ../worker/main.cpp
)
target_link_libraries(kos-ai-worker PRIVATE kos-ai Qt6::Core)
set_target_properties(kos-ai-worker PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin"
    INSTALL_RPATH "$ORIGIN/../lib"
)

if(TARGET Qt6::Quick3D AND TARGET Qt6::Qml)
    add_subdirectory(../../../shell/native/spatial3d spatial3d)
    file(WRITE "${CMAKE_BINARY_DIR}/kos-spatial3d-built" "ON\n")
else()
    message(STATUS "Qt Quick 3D not found; skipping Kos.Spatial3D QML plugin")
    file(WRITE "${CMAKE_BINARY_DIR}/kos-spatial3d-built" "OFF\n")
endif()
