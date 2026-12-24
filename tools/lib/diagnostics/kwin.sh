# shellcheck shell=bash
# Read target and session versions, SDK declarations and effect ABIs without loading plugins.

detect_kwin_header_version() {
    local config_header=${1:-${KOS_KWIN_CONFIG_HEADER:-/usr/include/kwin/config-kwin.h}}
    [[ -r "$config_header" ]] || return 0
    sed -nE 's/^#[[:space:]]*define[[:space:]]+KWIN_PLUGIN_VERSION_STRING[[:space:]]+"([^"]+)".*/\1/p' \
        "$config_header" | head -n 1
}

kwin_target_binary() {
    if [[ -n "${KOS_KWIN_WAYLAND_BIN:-}" ]]; then
        printf '%s\n' "$KOS_KWIN_WAYLAND_BIN"
    else
        command -v kwin_wayland || true
    fi
}

detect_kwin_target_version() {
    local kwin_bin
    kwin_bin=$(kwin_target_binary)
    [[ -x "$kwin_bin" ]] || return 0
    LC_ALL=C QT_QPA_PLATFORM=offscreen timeout 5 "$kwin_bin" --version 2>/dev/null \
        | sed -nE 's/^kwin[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+[a-zA-Z0-9._-]*).*/\1/p' || true
}

kwin_session_dbus() {
    local qdbus_bin address
    qdbus_bin=$(resolve_qdbus_bin)
    [[ -n "$qdbus_bin" ]] || return 1
    address=$(session_bus_address)
    [[ -n "$address" ]] || return 1
    DBUS_SESSION_BUS_ADDRESS="$address" timeout 5 "$qdbus_bin" org.kde.KWin "$@" 2>/dev/null
}

kwin_session_info() {
    kwin_session_dbus /KWin org.kde.KWin.supportInformation
}

kwin_sdk_header() {
    local source_tree=$1
    local stamp="$source_tree/kos-kwin-sdk-header"
    if [[ -n "${KOS_KWIN_CONFIG_HEADER:-}" ]]; then
        printf '%s\n' "$KOS_KWIN_CONFIG_HEADER"
    elif [[ -s "$stamp" ]]; then
        cat -- "$stamp"
    fi
}

check_kwin_sdk_compatibility() {
    local target=$1 core=$2
    shift
    local tree header sdk failed=0
    local stamp="$build_dir/kwin-plugin-api-version" previous
    for tree in "$@"; do
        header=$(kwin_sdk_header "$tree")
        sdk=''
        if [[ -n "$header" ]]; then
            sdk=$(detect_kwin_header_version "$header")
        fi
        if [[ -z "$sdk" ]]; then
            printf 'info %-14s unchecked (no ABI declaration for %s)\n' kwin-sdk "${header:-${tree##*/}}"
        elif [[ -z "$target" ]]; then
            printf 'info %-14s %s (%s). Target KWin is unknown.\n' kwin-sdk "$sdk" "$header"
        elif [[ "$sdk" != "$target" ]]; then
            printf 'fail %-14s SDK ABI %s (%s) differs from target KWin %s. Install matching development files and rebuild.\n' \
                kwin-sdk "$sdk" "$header" "$target" >&2
            failed=1
        else
            printf 'ok   %-14s %s (%s) matches target KWin\n' kwin-sdk "$sdk" "$header"
        fi
        # The build records the core SDK once for both effect trees.
        if [[ "$tree" == "$core" && -n "$sdk" && -f "$stamp" && -r "$stamp" ]]; then
            previous=$(<"$stamp")
            if [[ -n "$previous" && "$previous" != "$sdk" ]]; then
                printf 'info %-14s the last effect build used KWin %s. Headers are %s. The next ./tools/kosctl install or kwin-rebuild will rebuild the effects.\n' \
                    kwin-stamp "$previous" "$sdk"
            fi
        fi
    done
    return "$failed"
}

read_kwin_effect_plugin_abi() {
    local plugin_path="$1"
    [[ -r "$plugin_path" ]] || return 0
    local iid
    iid=$(LC_ALL=C grep -aoE \
        'org\.kde\.kwin\.EffectPluginFactory[0-9]+\.[0-9]+\.[0-9]+([a-zA-Z0-9._-]*)?' \
        "$plugin_path" 2>/dev/null | head -n 1 || true)
    printf '%s\n' "${iid#org.kde.kwin.EffectPluginFactory}"
}

installed_kwin_effect_paths() {
    local entry dir name
    if [[ -s "$kwin_manifest" ]]; then
        while IFS= read -r entry || [[ -n "$entry" ]]; do
            case "$entry" in
                */effects/plugins/*.so) printf '%s\n' "$entry" ;;
            esac
        done < "$kwin_manifest"
    else
        local -a plugin_dirs=(/usr/lib64/qt6/plugins/kwin/effects/plugins /usr/lib/qt6/plugins/kwin/effects/plugins)
        for dir in "${plugin_dirs[@]}"; do
            for name in glass kos_bridge kos_context_menu_input kos_dock_window_animation stageanim13; do
                if [[ -r "$dir/$name.so" ]]; then
                    printf '%s\n' "$dir/$name.so"
                fi
            done
        done
    fi
}

report_kwin_effects() {
    kwin_plugins_enabled || return 0
    local target session_info running loaded='' load_status=unchecked path abi name seen=0
    local rebuild='Run ./tools/kosctl kwin-rebuild'
    if is_nixos; then rebuild='Rebuild the NixOS flake'; fi
    target=$(detect_kwin_target_version)
    session_info=$(kwin_session_info || true)
    running=$(sed -n 's/^KWin version: //p' <<< "$session_info")
    printf '\nKWin effects\n'
    if [[ -n "$running" ]]; then
        printf 'ok   %-14s %s (KWin D-Bus)\n' kwin-running "$running"
        if loaded=$(kwin_session_dbus /Effects org.freedesktop.DBus.Properties.Get \
                org.kde.kwin.Effects loadedEffects); then
            load_status=available
        fi
        if [[ -n "$target" && "$target" != "$running" ]]; then
            printf 'warn %-14s target version is %s. Log out and back in to run it.\n' kwin-running "$target"
        fi
    else
        printf 'info %-14s unchecked (KWin D-Bus unavailable)\n' kwin-running
    fi
    while IFS= read -r path; do
        seen=1
        name=$(basename "$path" .so)
        abi=$(read_kwin_effect_plugin_abi "$path")
        if [[ ! -r "$path" ]]; then
            printf 'warn %-14s %s: file missing (%s)\n' kwin-effect "$name" "$path"
        elif [[ -z "$abi" || -z "$target" ]]; then
            printf 'info %-14s %s: ABI comparison unchecked (plugin %s, target %s)\n' \
                kwin-effect "$name" "${abi:-unknown}" "${target:-unknown}"
        elif [[ "$abi" != "$target" ]]; then
            printf 'warn %-14s %s: installed ABI %s, target %s. %s and log out and back in.\n' \
                kwin-effect "$name" "$abi" "$target" "$rebuild"
        else
            printf 'ok   %-14s %s: installed ABI %s matches target KWin (%s)\n' kwin-effect "$name" "$abi" "$path"
        fi
        if [[ "$load_status" != available ]]; then
            printf 'info %-14s %s: unchecked\n' kwin-load "$name"
        elif grep -Fxq -- "$name" <<< "$loaded"; then
            printf 'ok   %-14s %s: loaded in current session (KWin D-Bus)\n' kwin-load "$name"
        else
            printf 'info %-14s %s: not loaded in current session (KWin D-Bus)\n' kwin-load "$name"
        fi
    done < <(installed_kwin_effect_paths)
    if (( ! seen )); then
        printf 'info %-14s no installed KOS effects found\n' kwin-effect
    fi
}

check_staged_kwin_effects() {
    local stage=$1 target=$2 path abi failed=0
    while IFS= read -r -d '' path; do
        abi=$(read_kwin_effect_plugin_abi "$path")
        if [[ -z "$abi" || -z "$target" ]]; then
            printf 'info %-14s %s: staged ABI comparison unchecked (plugin %s, target %s)\n' \
                kwin-stage "${path##*/}" "${abi:-unknown}" "${target:-unknown}"
        elif [[ "$abi" != "$target" ]]; then
            printf 'fail %-14s %s: staged ABI %s differs from target KWin %s. Rebuild with the matching SDK.\n' \
                kwin-stage "${path##*/}" "$abi" "$target" >&2
            failed=1
        else
            printf 'ok   %-14s %s: staged ABI %s matches target KWin\n' kwin-stage "${path##*/}" "$abi"
        fi
    done < <(find "$stage" -type f -path '*/kwin/effects/plugins/*.so' -print0)
    return "$failed"
}
