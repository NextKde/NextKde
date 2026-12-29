# shellcheck shell=bash
# Report independent checks even when an earlier section failed.

doctor() {
    local failed=0
    local command_name runtime_command plugin_command qdbus_bin
    printf '\nBuild dependencies\n'
    for command_name in cmake ninja go python3; do
        if command -v "$command_name" >/dev/null 2>&1; then
            printf 'ok   %-12s %s\n' "$command_name" "$(command -v "$command_name")"
        else
            printf 'miss %-12s\n' "$command_name"
            failed=1
        fi
    done
    if (( ! failed )) && ! check_build_configuration; then
        printf 'fail %-12s resolve the configuration or SDK errors above and rerun ./tools/kosctl doctor\n' build >&2
        failed=1
    fi
    check_desktop_runtime doctor "$(resolve_quickshell_bin)" || failed=1
    printf '\nOptional integrations\n'
    for runtime_command in nmcli wpctl bluetoothctl brightnessctl xdg-open spectacle; do
        if command -v "$runtime_command" >/dev/null 2>&1; then
            printf 'ok   %-12s %s\n' "$runtime_command" "$(command -v "$runtime_command")"
        else
            printf 'warn %-12s runtime integration unavailable\n' "$runtime_command"
        fi
    done
    for runtime_command in wl-copy wl-paste cliphist; do
        if command -v "$runtime_command" >/dev/null 2>&1; then
            printf 'ok   %-12s %s\n' "$runtime_command" "$(command -v "$runtime_command")"
        else
            printf 'warn %-12s clipboard history unavailable\n' "$runtime_command"
        fi
    done
    if ! is_nixos; then
        if fcitx_panel_build_available; then
            if command -v fcitx5 >/dev/null 2>&1; then
                printf 'ok   %-12s input method panel available\n' fcitx
            else
                printf 'info %-12s panel headers found; Fcitx5 runtime is not installed\n' fcitx
            fi
        elif command -v fcitx5 >/dev/null 2>&1; then
            printf 'warn %-12s input method panel unavailable (Fcitx5 development headers missing)\n' fcitx
        else
            printf 'info %-12s Fcitx5 not installed; optional input method panel skipped\n' fcitx
        fi
    fi
    if kwin_plugins_enabled && ! is_nixos; then
        for plugin_command in "${KOS_KWIN_INSTALL_TOOLS[@]}"; do
            if command -v "$plugin_command" >/dev/null 2>&1; then
                printf 'ok   %-12s %s\n' "$plugin_command" "$(command -v "$plugin_command")"
            else
                printf 'miss %-12s required for KWin plugin installation\n' "$plugin_command"
                failed=1
            fi
        done
    fi
    if kwin_plugins_enabled; then
        qdbus_bin=$(resolve_qdbus_bin)
        if [[ -n "$qdbus_bin" ]]; then
            printf 'ok   %-12s %s\n' qdbus "$qdbus_bin"
        else
            printf 'warn %-12s effects will load after the next KWin restart\n' qdbus
        fi
    fi
    local stale_units
    stale_units=$(stale_kos_units)
    if [[ -n "$stale_units" ]]; then
        printf 'warn %-12s replaced binary still running: %s (./tools/kosctl start)\n' \
            units "${stale_units//$'\n'/, }"
    fi
    report_kwin_effects
    return "$failed"
}
