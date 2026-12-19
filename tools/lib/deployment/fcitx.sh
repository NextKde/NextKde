# shellcheck shell=bash
# Use the optional target selected by CMake. Nix packages always include the adapter.

fcitx_addon_dir() {
    printf '%s\n' "${FCITX_DATA_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/fcitx5}/addon"
}

validate_fcitx_panel_artifact() {
    local artifact_root=$1
    local nix_artifact=$2
    local panel_library=""
    if [[ "$nix_artifact" == true ]]; then
        panel_library="$artifact_root/lib/fcitx5/libnextkde-inputpanel.so"
    elif [[ "$(fcitx_panel_artifact_state "$artifact_root")" == enabled ]]; then
        panel_library="$artifact_root/platform/fcitx-panel/libnextkde-inputpanel.so"
    else
        return 0
    fi
    if [[ ! -f "$panel_library" ]]; then
        printf 'Missing build artifact: %s\n' "$panel_library" >&2
        return 1
    fi
}

deploy_fcitx_panel_artifact() {
    local artifact_root=$1
    local nix_artifact=$2
    local installed_prefix=$3
    local addon_dir
    addon_dir=$(fcitx_addon_dir)
    local panel_library="$artifact_root/platform/fcitx-panel/libnextkde-inputpanel.so"
    if [[ "$nix_artifact" == true || "$(fcitx_panel_artifact_state "$artifact_root")" == enabled ]]; then
        [[ "$nix_artifact" == true ]] \
            && panel_library="$artifact_root/lib/fcitx5/libnextkde-inputpanel.so"
        python3 "$project_dir/tools/deploy/deploy-fcitx-panel.py" \
            --library "$panel_library" --prefix "$installed_prefix" \
            --template "$project_dir/platform/fcitx-panel/nextkde-inputpanel.conf" \
            --addon-dir "$addon_dir"
    else
        python3 "$project_dir/tools/deploy/deploy-fcitx-panel.py" \
            --remove --prefix "$installed_prefix" --addon-dir "$addon_dir"
        printf 'Input method panel disabled; removed any previous Fcitx5 addon\n'
    fi
}

remove_fcitx_panel_artifact() {
    rm -f "$prefix/lib/fcitx5/libnextkde-inputpanel.so" \
        "$(fcitx_addon_dir)/nextkde-inputpanel.conf"
}
