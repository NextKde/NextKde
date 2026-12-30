# The native adapter is independent of the optional libflatpak worker.
function(kos_add_native_bundle target catalog)
    set(src "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/src")
    add_library(${target} STATIC
        ${src}/NativeBundle.h ${src}/NativeBundlePrivate.h
        ${src}/NativeManifest.cpp ${src}/NativeArchive.cpp ${src}/NativeRuntime.cpp
        ${src}/NativeInstall.cpp ${src}/NativeInstall.h ${src}/NativeBundle.cpp)
    target_include_directories(${target} PUBLIC ${src})
    target_link_libraries(${target} PUBLIC Qt6::Core ${catalog} PRIVATE Qt6::Gui Qt6::Network)
endfunction()
