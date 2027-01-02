# shellcheck shell=bash
# Full runtime materialization and the separate source-only deploy command.

deploy_shell_tree() {
    python3 "$project_dir/tools/deploy/deploy-shell-qml.py" deploy \
        --shell "$1" --shared "$2" --destination "$3"
}

deploy_runtime_qml() {
    local artifact_root=$1 nix_artifact=$2 shell_qml_src=$3 shared_qml_src=$4 ai_installed_record=$5
    # --- Settings QML & shared controls ---
    # Ship every runtime page; a missing local type prevents main.qml loading.
    # Copy whole subdirectories instead of naming them: apps/settings/pages and
    # components were added to main.qml's imports but never to this list, so the
    # window died inside QQmlApplicationEngine on "no such directory" while the
    # checkout it was built from looked perfectly fine.
    local settings_src
    if [[ "$nix_artifact" == true ]]; then
        settings_src="$artifact_root/share/kos/settings"
    else
        settings_src="$project_dir/apps/settings"
    fi
    install -m 0644 "$settings_src"/*.qml "$prefix/share/kos/settings/"
    local settings_sub settings_name
    for settings_sub in "$settings_src"/*/; do
        [[ -d "$settings_sub" ]] || continue
        settings_name=$(basename "$settings_sub")
        # src/ and tests/ are build-time only; build/ is a local CMake tree.
        case "$settings_name" in
            src|tests|build|build-*) continue ;;
        esac
        cp -rL --no-preserve=mode "${settings_sub%/}" "$prefix/share/kos/settings/"
    done
    # The Settings window is a *separate process*, and it resolves its relative
    # imports against its own installed directory, $prefix/share/kos/settings.
    # So every shared/qml subdirectory it can reach has to land in
    # $prefix/share/shared/qml, not just the ones the shell happens to use:
    # deploying controls/ alone left apps/settings/main.qml's
    # `import "../../shared/qml/colorize/MaterialColorScheme.mjs"` unresolvable,
    # and the window died inside QQmlApplicationEngine before it was shown —
    # clicking Settings simply did nothing. Copy the whole tree so a new
    # subdirectory never needs another edit here.
    if [[ -d "$prefix/share/shared/qml" ]]; then
        find "$prefix/share/shared/qml" -type d -exec chmod u+w {} +
    fi
    rm -rf "$prefix/share/shared/qml"
    mkdir -p "$prefix/share/shared/qml"
    cp -rL --no-preserve=mode "$shared_qml_src/." "$prefix/share/shared/qml/"
    # The checkout tree carries build/test files next to the runtime QML;
    # the Nix installPhase filters the same two patterns, and the CMake
    # install rule that used to run this copy carried the same EXCLUDEs.
    # Shipping them put CMakeLists.txt and test_*.mjs into user prefixes.
    find "$prefix/share/shared/qml" \
        \( -name CMakeLists.txt -o -name 'test_*.mjs' \) -delete

    # Interface fonts sit beside qml so source and compiled consumers share paths.
    local shared_icons_src="$(dirname "$shared_qml_src")/Icons"
    rm -rf "$prefix/share/shared/Icons"
    cp -rL --no-preserve=mode "$shared_icons_src" "$prefix/share/shared/Icons"
    rm -f "$prefix/share/shared/Icons/CMakeLists.txt"

    # --- Official default widgets → $prefix/share/kos/default-widgets ---
    # Never touch $XDG_DATA_HOME/kos/widgets (user-installed/customized packages).
    local default_widgets_src="$project_dir/widgets"
    if [[ "$nix_artifact" == true ]]; then
        default_widgets_src="$artifact_root/share/kos/default-widgets"
    fi
    if [[ -d "$prefix/share/kos/default-widgets" ]]; then
        find "$prefix/share/kos/default-widgets" -type d -exec chmod u+w {} +
    fi
    rm -rf "$prefix/share/kos/default-widgets"
    if [[ -d "$default_widgets_src" ]]; then
        mkdir -p "$prefix/share/kos/default-widgets"
        cp -rL --no-preserve=mode "$default_widgets_src/." "$prefix/share/kos/default-widgets/"
    fi

    # --- Shell QML → ~/.config/quickshell/kos ---
    local shell_config="$config_dir/quickshell/kos"
    deploy_shell_tree "$shell_qml_src" "$shared_qml_src" "$shell_config" || return 1

    # SurfaceShape native QML plugin: copy from build dir to user shell config
    # so Quickshell finds `import Kos.SurfaceShape 1.0` without requiring root install to /usr
    if [[ -d "$artifact_root/qml/Kos/SurfaceShape" ]]; then
        rm -rf "$shell_config/Kos/SurfaceShape"
        cp -rL --no-preserve=mode "$artifact_root/qml/Kos/SurfaceShape" "$shell_config/Kos/"
    fi
    if [[ ! -f "$ai_installed_record" ]]; then
        rm -rf "$shell_config/Kos/Spatial3D"
    fi
}

deploy_shell() {
    local shell_config="$config_dir/quickshell/kos"
    local shell_qml_src="$project_dir/shell"
    local shared_qml_src="$project_dir/shared/qml"
    deploy_shell_tree "$shell_qml_src" "$shared_qml_src" "$shell_config" || return 1
    if [[ -d "$build_dir/qml/Kos/SurfaceShape" ]]; then
        mkdir -p "$shell_config/Kos"
        rm -rf "$shell_config/Kos/SurfaceShape"
        cp -rL --no-preserve=mode "$build_dir/qml/Kos/SurfaceShape" "$shell_config/Kos/"
    fi
    if [[ -d "$prefix/share/kos/settings" ]]; then
        cp -rL --no-preserve=mode "$project_dir/apps/settings/pages" "$prefix/share/kos/settings/"
        cp -rL --no-preserve=mode "$project_dir/apps/settings/components" "$prefix/share/kos/settings/"
    fi
    if [[ -d "$prefix/share/shared/qml" ]]; then
        cp -rL --no-preserve=mode "$shared_qml_src/." "$prefix/share/shared/qml/"
    fi
    if [[ -d "$project_dir/widgets" ]]; then
        rm -rf "$prefix/share/kos/default-widgets"
        mkdir -p "$prefix/share/kos/default-widgets"
        cp -rL --no-preserve=mode "$project_dir/widgets/." "$prefix/share/kos/default-widgets/"
    fi
}
