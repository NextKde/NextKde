# shellcheck shell=bash
# Shared configuration and cache handling for probes, core and Glass.

invalidate_build_configuration() {
    rm -f -- "$build_dir/kos-configure-inputs" "$glass_build_dir/kos-configure-inputs"
}

# Adapters supply a signature. Only this module owns the CMake cache files.
refresh_build_dependency_signature() {
    local stamp=$1 current=$2
    if [[ -f "$stamp" && "$(<"$stamp")" == "$current" ]]; then
        return 0
    fi
    rm -f -- "$build_dir/kos-configure-inputs" || return
    printf '%s\n' "$current" > "$stamp"
}

fcitx_panel_build_available() {
    command -v pkg-config >/dev/null 2>&1 || return 1
    pkg-config --atleast-version=5.0.24 Fcitx5Core >/dev/null 2>&1 || return 1
    # Fcitx5ModuleDBus has no pkg-config file; probe the same CMake package
    # directories the build consumes, relative to Fcitx5Core's libdir.
    local cmake_dir
    cmake_dir=$(pkg-config --variable=libdir Fcitx5Core 2>/dev/null || true)
    [[ -n "$cmake_dir" && -d "$cmake_dir/cmake/Fcitx5Core" \
        && -d "$cmake_dir/cmake/Fcitx5ModuleDBus" ]]
}

fcitx_panel_artifact_state() {
    local artifact_root=$1
    local state_file="$artifact_root/kos-fcitx-panel"
    local config_file="$artifact_root/kos-optional-artifacts"
    if [[ -f "$config_file" ]]; then
        if grep -qx 'fcitx=ON' "$config_file"; then
            printf 'enabled\n'
        else
            printf 'disabled\n'
        fi
        return
    fi
    [[ -f "$state_file" ]] || {
        printf 'disabled\n'
        return
    }
    case "$(<"$state_file")" in
        enabled|on) printf 'enabled\n' ;;
        *) printf 'disabled\n' ;;
    esac
}

configure_projects() {
    local probe_dir=$1
    printf 'Checking the core CMake configuration\n'
    configure_build "$probe_dir/core" || return
    if kwin_plugins_enabled; then
        printf 'Checking the Glass CMake configuration\n'
        configure_glass "$probe_dir/glass" || return
    fi
}

# Runs cmake configure only when it is actually needed.
#
# Re-running `cmake -S -B` on every build rewrites moc_predefs.h, and its mtime
# then lands a few microseconds after AUTOMOC's timestamp. ninja reads that as
# "the autogen step is stale", regenerates mocs_compilation.cpp and rebuilds 65
# objects plus 21 links on every single build — the cached build never converges.
# Skipping the redundant configure hands the job to ninja's own RERUN_CMAKE rule,
# which still reconfigures when a CMakeLists.txt changes. The stamp carries the
# KOS_BUILD_* inputs that ninja cannot see, so changing them reconfigures too.
configure_if_needed() {
    local source_dir=$1 target_dir=$2
    shift 2

    local stamp="$target_dir/kos-configure-inputs"
    local inputs="$source_dir|$*"
    if [[ -f "$target_dir/CMakeCache.txt" && -f "$stamp" \
            && "$(<"$stamp")" == "$inputs" ]]; then
        return 0
    fi
    # CMake may change its cache before failing. Never reuse the previous
    # successful stamp when retrying with the old options.
    rm -f -- "$stamp" || return
    cmake -S "$source_dir" -B "$target_dir" -G Ninja "$@" || return
    printf '%s\n' "$inputs" > "$stamp"
}

configure_build() {
    local target_dir=${1:-$build_dir}
    local build_type=${KOS_BUILD_TYPE:-Release}
    local plugins=${KOS_BUILD_KWIN_PLUGINS:-ON}
    prepare_cmake_build_dir "$target_dir" "$project_dir" || return
    local fcitx_state=disabled
    local fcitx_stamp="$target_dir/kos-fcitx-panel"
    local previous_fcitx_state=unknown
    if fcitx_panel_build_available; then
        fcitx_state=enabled
    fi
    if [[ -f "$fcitx_stamp" ]]; then
        case "$(<"$fcitx_stamp")" in
            enabled|on) previous_fcitx_state=enabled ;;
            disabled|off) previous_fcitx_state=disabled ;;
        esac
    fi
    # Refresh the persistent build when Fcitx5 headers appear or disappear.
    if [[ "$previous_fcitx_state" != "$fcitx_state" ]]; then
        rm -f -- "$target_dir/kos-configure-inputs" || return
    fi
    # include(CTest) turns BUILD_TESTING on unless it is told otherwise, and a
    # bare `cmake --build` then compiles every registered test before deploying
    # any of them -- `kosctl` never runs ctest from this directory, so that was
    # pure overhead on every install.
    #
    # Turning it off here is safe for everything this directory produces:
    #   - deploy_artifacts needs kos-platform, kos-settings and the Go-built
    #     data service, none of which come from the BUILD_TESTING block;
    #   - the KWin plugin components are governed by KOS_BUILD_KWIN_PLUGINS,
    #     not BUILD_TESTING, so `cmake --install --component kwin_plugins`
    #     still finds its binaries;
    #   - `kosctl install apps` dispatches to kos-apps through tools/install-apps.sh
    #     (Flatpak by default; explicit legacy source mode), not core app targets.
    # Tests now have one owner: ./tools/run-tests.sh, which keeps its own
    # .build/tests directory.
    # Core upgrades may reuse a cache that previously enabled bundled apps.
    # Clear only retired app entries; direct root CMake still rejects old ON flags.
    # These arguments also change configure_if_needed's input stamp on upgrade.
    configure_if_needed "$project_dir" "$target_dir" \
        -U KOS_BUILD_CALENDAR -U KOS_BUILD_TODO -U KOS_BUILD_WEATHER \
        -U KOS_BUILD_LISTENFREE -U KOS_BUILD_CALCULATOR \
        -U Fcitx5Core_DIR -U Fcitx5ModuleDBus_DIR \
        -DCMAKE_BUILD_TYPE="$build_type" \
        -DCMAKE_INSTALL_PREFIX="$kwin_system_prefix" \
        -DKOS_BUILD_KWIN_PLUGINS="$plugins" \
        -DKOS_BUILD_SPATIAL=OFF \
        -DBUILD_TESTING=OFF || return
    printf '%s\n' "$fcitx_state" > "$fcitx_stamp" || return
    if [[ "$(fcitx_panel_artifact_state "$target_dir")" == disabled ]]; then
        rm -rf -- "$target_dir/platform/fcitx-panel"
    fi
}

prepare_cmake_build_dir() {
    local target_dir=$1
    local source_dir=$2
    local cache_file="$target_dir/CMakeCache.txt"
    [[ -f "$cache_file" ]] || return 0

    local cached_source
    cached_source=$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$cache_file" \
        | head -n 1) || return
    if [[ -n "$cached_source" && "$cached_source" != "$source_dir" ]]; then
        printf 'Resetting moved CMake build cache (%s -> %s)\n' \
            "$cached_source" "$source_dir"
        rm -f -- "$cache_file" || return
        rm -rf -- "$target_dir/CMakeFiles"
    fi
}

configure_glass() {
    local target_dir=$1 force=${2:-0}
    local build_type=${KOS_BUILD_TYPE:-Release}
    prepare_cmake_build_dir "$target_dir" "$project_dir/kwin/glass" || return
    if (( force )); then
        rm -f -- "$target_dir/kos-configure-inputs" || return
    fi
    configure_if_needed "$project_dir/kwin/glass" "$target_dir" \
        -DCMAKE_BUILD_TYPE="$build_type" \
        -DCMAKE_INSTALL_PREFIX="$kwin_system_prefix"
}
