# shellcheck shell=bash
# KWin ABI stamps, Glass compilation and plugin-only rebuilds. No deployment.

# KWin effect plugins do not have a stable ABI: their Qt plugin interface ID
# includes KWIN_PLUGIN_VERSION_STRING. Distribution upgrades can retain the
# timestamps of installed headers, which means Ninja may incorrectly reuse
# effect objects compiled for the previous KWin patch release. Detect that
# case explicitly and do one clean rebuild of both effect build trees.
kwin_build_abi() {
    local header
    header=$(kwin_sdk_header "$build_dir") || return
    [[ -n "$header" ]] || return 0
    detect_kwin_header_version "$header"
}

kwin_abi_changed() {
    local stamp="$build_dir/kwin-plugin-api-version"
    [[ -n "$1" && ( ! -f "$stamp" || "$(<"$stamp")" != "$1" ) ]]
}

record_kwin_plugin_api_version() {
    if [[ -z "$1" ]]; then
        rm -f -- "$build_dir/kwin-plugin-api-version"
        return
    fi
    printf '%s\n' "$1" > "$build_dir/kwin-plugin-api-version"
}

# The vendored glass tree produces three warnings that are nobody's here to fix:
# `blur_config.ui` declares duplicate Designer object names (uic renames them to
# widget1..widget6 by itself) and connections to kcfg_* widgets that only exist
# once KConfigDialogManager injects them at runtime, and reconfigure() has to keep
# the flags parameter that KWin's virtual signature declares. Drop those lines so
# the build output only carries things a contributor can act on. `|| true` is
# required because grep exits 1 when every line was filtered; with `pipefail` in
# effect the pipeline still reports the build's own status.
filter_vendored_warnings() {
    grep -v -e 'blur_config\.ui: Warning: The name' \
            -e 'blur_config\.ui: Warning: Invalid signal/slot connection' \
            -e 'unused-parameter' \
        || true
}

build_kwin_glass() {
    local clean=$1
    configure_glass "$glass_build_dir" "$clean"
    if (( clean )); then
        cmake --build "$glass_build_dir" --target clean
    fi
    cmake --build "$glass_build_dir" \
        --parallel "$(kos_build_jobs)" 2>&1 \
        | filter_vendored_warnings
}

build_kwin_targets() {
    # Build only what `cmake --install --component kwin_plugins` (and the
    # decoration) installs: the effect modules, the window decoration,
    # and the surface-shape QML module. Glass has its own build tree.
    local -a plugin_targets=(
        kos_bridge kos_context_menu_input kos_dock_window_animation
        stageanim13 kos_decoration kos_surface_shape
    )
    cmake --build "$build_dir" \
        --target "${plugin_targets[@]}" \
        --parallel "$(kos_build_jobs)" 2>&1 | filter_vendored_warnings
}
