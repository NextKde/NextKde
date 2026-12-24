# shellcheck shell=bash
# Probe in a subshell. configure_projects uses the same configuration as a normal build.

check_build_configuration() (
    local probe_dir
    probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/kosctl-doctor.XXXXXXXX") || return
    trap 'rm -rf -- "$probe_dir"' EXIT
    export TMPDIR="$probe_dir"

    if [[ "${1:-}" == panel-state ]]; then
        configure_projects "$probe_dir" >&2 || return
        fcitx_panel_artifact_state "$probe_dir/core"
    else
        configure_projects "$probe_dir" || return
        printf 'ok   %-12s CMake configuration succeeded\n' build
        if kwin_plugins_enabled && ! is_nixos; then
            check_kwin_sdk_compatibility "$(detect_kwin_target_version)" "$probe_dir/core" "$probe_dir/glass"
        fi
    fi
)
