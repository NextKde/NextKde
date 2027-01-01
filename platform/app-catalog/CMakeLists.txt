find_package(Qt6 6.5 REQUIRED COMPONENTS Core Network Gui)
function(add_kos_app_catalog target resource)
    add_library(${target} STATIC AppCatalog.cpp AppCatalog.h CatalogTrust.h)
    qt_add_resources(${target} ${resource} PREFIX "/kos/catalog" FILES bootstrap.json)
    target_include_directories(${target} PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
    # Gui is private: it only carries the QImage used to decode Xcursor files
    # into cached PNG theme previews, not any application/widget dependency.
    target_link_libraries(${target} PUBLIC Qt6::Core PRIVATE Qt6::Network Qt6::Gui)
endfunction()

add_kos_app_catalog(kos-app-catalog catalog)
# The custom-theme catalog lives alongside the app catalog. Added via
# target_sources so the fixtures library below does not compile it.
find_package(KF6Config REQUIRED)
target_sources(kos-app-catalog PRIVATE KdeThemeCatalog.cpp KdeThemeCatalog.h)
target_link_libraries(kos-app-catalog PRIVATE KF6::ConfigCore)
if(BUILD_TESTING)
    add_kos_app_catalog(kos-app-catalog-fixtures catalog_fixtures)
    target_compile_definitions(kos-app-catalog-fixtures PRIVATE KOS_APP_CATALOG_TEST_FIXTURES)
endif()
