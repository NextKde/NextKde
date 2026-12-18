# shellcheck shell=bash
# These commands use the selected checkout or installed config for one launch.

# A per-machine graphics workaround, leaving other machines on Qt's default.
# Respect an explicitly selected backend and never source arbitrary config code.
configure_render_backend() {
    local backend=""
    if [[ -z "${QSG_RHI_BACKEND:-}" && -r "$config_dir/kos/render-backend" ]]; then
        IFS= read -r backend < "$config_dir/kos/render-backend" || true
        case "$backend" in
            vulkan|opengl) export QSG_RHI_BACKEND="$backend" ;;
            *) printf 'Ignoring unsupported KOS render backend: %s\n' "$backend" >&2 ;;
        esac
    fi
}

# Keep the optional native QML modules reachable in every supported launch
# mode. Qt 6 uses QML_IMPORT_PATH; retain QML2_IMPORT_PATH for older launchers
# and preserve caller-provided paths after this session's modules.
configure_shell_imports() {
    local mode="${1:-source}"
    local imports="$config_dir/quickshell/kos:$prefix/lib/qt6/qml"
    if [[ "$mode" == source ]]; then
        imports="$build_dir/qml:$project_dir/shell:$imports"
    fi
    local extra_imports="${QML_IMPORT_PATH:-}"
    if [[ -n "${QML2_IMPORT_PATH:-}" && "${QML2_IMPORT_PATH:-}" != "$extra_imports" ]]; then
        extra_imports="${extra_imports:+$extra_imports:}$QML2_IMPORT_PATH"
    fi
    export QML_IMPORT_PATH="$imports${extra_imports:+:$extra_imports}"
    export QML2_IMPORT_PATH="$QML_IMPORT_PATH"
}

require_dev_services() {
    local runtime_dir=${XDG_RUNTIME_DIR:-/tmp}
    local -a missing_sockets=()
    [[ -S "$runtime_dir/kos-platform.sock" ]] || missing_sockets+=(kos-platform.service)
    [[ -S "$runtime_dir/kos-data.sock" ]] || missing_sockets+=(kos-data.service)
    if (( ${#missing_sockets[@]} > 0 )); then
        printf 'Missing system service socket(s): %s\n' "${missing_sockets[*]}" >&2
        printf 'Start them first: ./tools/kosctl start\n' >&2
        return 1
    fi
}

run_shell() {
    local action=$1 qs_bin
    configure_render_backend
    qs_bin=$(resolve_quickshell_bin)
    if [[ -z "$qs_bin" ]]; then
        if [[ "$action" == dev ]]; then
            echo "Quickshell (qs) is required for dev mode" >&2
        else
            echo "Quickshell (qs) is not installed" >&2
        fi
        return 1
    fi
    if [[ "${2:-}" == installed ]]; then
        configure_shell_imports installed
        exec "$qs_bin" -c kos
    fi

    # Development reuses both installed daemons. Only replace a Shell that
    # was launched from this checkout, leaving the installed session alone.
    configure_shell_imports source
    if [[ "$action" == dev ]]; then
        require_dev_services
        "$qs_bin" -p "$project_dir/shell" kill >/dev/null 2>&1 || true
        printf 'Starting source Shell with system platform and data services\n'
        printf '  QML imports: %s\n' "$QML_IMPORT_PATH"
    fi
    exec "$qs_bin" -p "$project_dir/shell"
}

# Runs the just-built Settings binary against this checkout's QML and source
# Shell. This is the single supported wallpaper-settings development entry:
# launching the desktop file would intentionally use the installed binary and
# installed QML, while invoking a build artifact without KOS_SHELL_DIR could
# connect to one tree and render another.
dev_settings() {
    local executable="$build_dir/apps/settings/kos-settings"
    local runtime_dir=${XDG_RUNTIME_DIR:-/tmp}
    if [[ ! -x "$executable" ]]; then
        printf 'Settings build not found: %s\n' "$executable" >&2
        printf 'Build it first: ./tools/kosctl build\n' >&2
        return 1
    fi
    if [[ ! -S "$runtime_dir/kos-platform.sock" ]]; then
        printf 'Missing platform socket: %s/kos-platform.sock\n' "$runtime_dir" >&2
        printf 'Start it first: systemctl --user start kos-platform.service\n' >&2
        return 1
    fi
    printf 'Starting Settings development session\n'
    printf '  executable: %s\n' "$executable"
    printf '  QML tree:   %s/apps/settings\n' "$project_dir"
    printf '  Shell tree: %s/shell\n' "$project_dir"
    printf '  platform:   %s/kos-platform.sock\n' "$runtime_dir"
    configure_shell_imports source
    printf '  QML imports: %s\n' "$QML_IMPORT_PATH"
    KOS_SHELL_DIR="$project_dir/shell" exec "$executable"
}

open_glass_settings() {
    if command -v systemsettings >/dev/null 2>&1; then
        exec systemsettings kcm_kwin_effects
    fi
    if command -v kcmshell6 >/dev/null 2>&1; then
        exec kcmshell6 kcm_kwin_effects
    fi
    echo "KDE Desktop Effects settings are unavailable" >&2
    return 1
}
