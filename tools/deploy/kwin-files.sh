# shellcheck shell=bash
# Only system utilities run under sudo. Staging, manifest parsing and the
# deployment plan all belong to the unprivileged CLI invocation.

# Accept the Qt layouts used by lib, lib64 and multiarch installations. Match
# whole project paths, including known retired files in older manifests.
kwin_destination() {
    local file=$1 relative resolved directory metadata
    local qt='^lib(64|/[a-zA-Z0-9_]+-[a-zA-Z0-9_-]+)?/qt6/'
    [[ "$file" == "$kwin_system_prefix/"* ]] || return 1
    relative=${file#"$kwin_system_prefix/"}
    if [[ "$relative" =~ $qt ]]; then
        case "${relative#"${BASH_REMATCH[0]}"}" in
            plugins/kwin/effects/plugins/glass.so|plugins/kwin/effects/plugins/kos_bridge.so|\
            plugins/kwin/effects/plugins/kos_context_menu_input.so|plugins/kwin/effects/plugins/kos_dock_window_animation.so|\
            plugins/kwin/effects/plugins/stageanim13.so|plugins/kwin/effects/configs/kwin_glass_config.so|\
            plugins/org.kde.kdecoration3/kos_decoration.so|qml/Kos/SurfaceShape/libkos_surface_shape.so|\
            qml/Kos/SurfaceShape/qmldir) ;;
            plugins/org.kde.kdecoration3/kos_liquid_glass.so|plugins/kwin/effects/kos_bridge.so|\
            plugins/kwin/effects/plugins/quickshell_context_menu_input.so) [[ $2 == previous ]] || return 1 ;;
            *) return 1 ;;
        esac
    elif [[ ! "$relative" =~ ^share/locale/[a-zA-Z0-9_@-]+/LC_MESSAGES/kwin_effects_glass\.mo$ ]]; then
        return 1
    fi
    # Resolve /usr/lib64 -> lib before comparing old and new lists, so an
    # alias cannot turn a freshly installed file into a stale removal.
    resolved=$(realpath -m -- "$file") || return 1
    if [[ "$resolved" != "$file" ]]; then
        [[ "$relative" == lib64/* && "$resolved" == "$kwin_system_prefix/lib/${relative#lib64/}" ]] || return 1
    fi
    [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || return 1
    directory=${resolved%/*}
    while [[ "$directory" != "${kwin_system_prefix%/*}" ]]; do
        [[ ! -L "$directory" ]] || return 1
        if [[ -e "$directory" ]]; then
            [[ -d "$directory" ]] || return 1
            metadata=$(stat -c '%u:%a' -- "$directory") || return 1
            [[ ${metadata%:*} == 0 ]] && (( (8#${metadata#*:} & 0022) == 0 )) || return 1
        fi
        directory=${directory%/*}
    done
    printf '%s\n' "$resolved"
}

read_kwin_manifest() {
    local -n entries=$1
    local entry destination
    [[ -e "$kwin_manifest" || -L "$kwin_manifest" ]] || return 0
    if [[ ! -f "$kwin_manifest" || -L "$kwin_manifest" ]]; then
        printf 'Invalid KWin manifest: %s\n' "$kwin_manifest" >&2
        return 1
    fi
    while IFS= read -r entry || [[ -n "$entry" ]]; do
        [[ -n "$entry" ]] || continue
        if ! destination=$(kwin_destination "$entry" previous); then
            printf 'Refusing unsafe manifest entry: %s\n' "$entry" >&2
            return 1
        fi
        entries["$destination"]=1
    done < "$kwin_manifest"
}

# Pin content and modes before the user deployment and authorization steps.
# These arrays are private to stage_kwin_plugins and publish_kwin_files in
# this process. Never re-read the plan from a user-writable file under sudo.
inspect_kwin_stage() {
    local stage=$1 unsafe paths file destination hash
    local -A seen=()
    kwin_sources=() kwin_destinations=() kwin_digests=() kwin_modes=()
    unsafe=$(find "$stage" \( ! -uid "$EUID" -o -perm /7022 -o -name $'*\n*' \
        -o ! \( -type d -o \( -type f -links 1 \) \) \) -print -quit)
    if [[ -n "$unsafe" ]]; then
        printf 'Unsafe KWin staging owner, permissions or file type: %s\n' "$unsafe" >&2
        return 1
    fi
    paths=$(find "$stage" -type f -printf '/%P\n' | LC_ALL=C sort)
    if [[ -z "$paths" ]]; then
        printf 'KWin plugin staging produced no files\n' >&2
        return 1
    fi
    while IFS= read -r file; do
        if ! destination=$(kwin_destination "$file" staged) || [[ -n "${seen[$destination]:-}" ]]; then
            printf 'Refusing unsafe or duplicate KWin destination: %s\n' "$file" >&2
            return 1
        fi
        seen["$destination"]=1
        hash=$(sha256sum < "$stage$file")
        kwin_sources+=("$stage$file")
        kwin_destinations+=("$destination")
        kwin_digests+=("${hash%% *}")
        if [[ -x "$stage$file" ]]; then kwin_modes+=(755); else kwin_modes+=(644); fi
    done <<< "$paths"
}

stage_kwin_plugins() {
    kwin_plugins_enabled || return 0
    local target stage_dir="$build_dir/system-install-stage"
    local tree header sdk
    target=$(detect_running_kwin_version target)
    for tree in "$build_dir" "$glass_build_dir"; do
        header=$(kwin_sdk_header "$tree")
        sdk=$(detect_kwin_header_version "$header")
        if [[ -z "$target" || -z "$sdk" ]]; then
            printf 'Cannot compare SDK %s (%s) with target KWin %s.\n' "${sdk:-unknown}" "$header" "${target:-unknown}"
        elif [[ "$target" != "$sdk" ]]; then
            printf 'SDK ABI %s (%s) differs from installed KWin %s. Install matching development files.\n' "$sdk" "$header" "$target" >&2
            return 1
        fi
    done
    # Serialise installs and rebuilds sharing this staging directory.
    exec {kwin_lock}>"$build_dir/kwin-install.lock"
    if ! flock -n "$kwin_lock"; then
        printf 'Another KWin installation is in progress.\n' >&2
        return 1
    fi
    rm -rf -- "$stage_dir"
    mkdir -m 0700 -- "$stage_dir"
    (
        umask 022
        export DESTDIR="$stage_dir"
        cmake --install "$build_dir" --prefix "$kwin_system_prefix" --component kwin_plugins
        cmake --install "$build_dir" --prefix "$kwin_system_prefix" --component kwin_decoration
        cmake --install "$glass_build_dir" --prefix "$kwin_system_prefix"
    )
    inspect_kwin_stage "$stage_dir"
    local path abi name
    local -A required=([kos_bridge.so]=1 [kos_decoration.so]=1 [glass.so]=1 [stageanim13.so]=1
        [kos_context_menu_input.so]=1 [kos_dock_window_animation.so]=1 [libkos_surface_shape.so]=1 [qmldir]=1)
    for path in "${kwin_sources[@]}"; do
        name=${path##*/}
        unset 'required[$name]'
        [[ "$path" == */kwin/effects/plugins/*.so ]] || continue
        abi=$(read_kwin_effect_plugin_abi "$path")
        if [[ -n "$abi" && -n "$target" && "$abi" != "$target" ]]; then
            printf '%s was built for KWin %s, installed version is %s. Run kosctl kwin-rebuild.\n' "$name" "$abi" "$target" >&2
            return 1
        fi
    done
    if (( ${#required[@]} )); then
        printf 'Incomplete KWin stage, missing: %s\n' "${!required[*]}" >&2
        return 1
    fi
}

authorize_kwin_files() {
    printf '%s KWin effects in %s requires administrator permission.\n' "$1" "$kwin_system_prefix"
    if ! sudo -n true 2>/dev/null; then
        if ! kos_sudo -v; then
            printf 'sudo authorization failed. KWin plugins were not changed.\n' >&2
            return 1
        fi
    fi
}

# A private temporary inode beside each target protects running mappings.
# Keep hard links to the previous files until the new manifest is in place.
finish_kwin_publication() {
    local status=$? file
    if (( status != 0 )); then
        for file in "${changed[@]}"; do
            if [[ -n ${backups[$file]:-} ]]; then
                # A failed batch removal may have left some old files in place.
                [[ ${backups[$file]} -ef $file ]] && continue
                if ! kos_sudo mv -fT -- "${backups[$file]}" "$file"; then
                    printf 'KWin rollback failed for %s. Backup retained at %s\n' "$file" "${backups[$file]}" >&2
                    unset 'backups[$file]'
                fi
            else
                kos_sudo rm -f -- "$file" || printf 'Could not remove new plugin: %s\n' "$file" >&2
            fi
        done
    fi
    if (( ${#temporaries[@]} + ${#backups[@]} )); then
        kos_sudo rm -f -- "${temporaries[@]}" "${backups[@]}" || true
    fi
    rm -f -- "$manifest_temp"
}

publish_kwin_files() {
    # Wait for the publication subprocess before handling process-group cancellation.
    trap ':' HUP INT TERM
    (
        local entry file directory temp hash i manifest_temp
        local -A previous=() backups=()
        local -a temporaries=() changed=() label=()
        trap - HUP INT TERM
        read_kwin_manifest previous
        mkdir -p -- "${kwin_manifest%/*}"
        manifest_temp=$(mktemp -- "$kwin_manifest.XXXXXXXX")
        trap finish_kwin_publication EXIT
        printf '%s\n' "${kwin_destinations[@]}" > "$manifest_temp"
        # Keep the deployment and sudo calls in one shell. Without a tty the
        # sudo timestamp belongs to the parent PID. An || guard would disable
        # errexit throughout deploy_artifacts.
        if [[ ${1:-} == full ]]; then deploy_artifacts "$build_dir"; fi
        authorize_kwin_files Installing
        # Finish publication after authorization when Settings cancels the process group.
        trap '' HUP INT TERM
        if command -v getenforce >/dev/null 2>&1; then
            case "$(getenforce)" in Enforcing|Permissive) label=(-Z) ;; esac
        fi
        for i in "${!kwin_destinations[@]}"; do
            file=${kwin_destinations[i]}
            unset 'previous[$file]'
            directory=${file%/*}
            if [[ ! -d "$directory" ]]; then
                kos_sudo install -d -m 0755 -- "$directory"
            fi
            temp=$(exec sudo -n mktemp -- "$directory/.kos-XXXXXXXX")
            temporaries+=("$temp")
            # The caller opens the source. Root only sees stdin and a root-owned
            # destination. Never copy home ownership, xattrs or directory modes.
            kos_sudo cp -T --no-preserve=ownership "${label[@]}" -- /dev/stdin "$temp" < "${kwin_sources[i]}"
            kos_sudo chmod "${kwin_modes[i]}" -- "$temp"
            hash=$(sha256sum < "$temp")
            if [[ ${hash%% *} != "${kwin_digests[i]}" ]]; then
                printf 'KWin staging changed during deployment: %s\n' "${kwin_sources[i]}" >&2
                exit 1
            fi
        done
        for file in "${kwin_destinations[@]}" "${!previous[@]}"; do
            [[ -f "$file" ]] || continue
            entry="${file}.kos-${manifest_temp##*.}"
            kos_sudo ln -T -- "$file" "$entry"
            backups["$file"]=$entry
        done
        for i in "${!kwin_destinations[@]}"; do
            file=${kwin_destinations[i]}
            kos_sudo mv -fT -- "${temporaries[i]}" "$file"
            changed+=("$file")
        done
        # cp -Z already labels the temporary file in the target directory. When
        # available, also apply rules specific to the final basename after rename.
        if (( ${#label[@]} )) && command -v restorecon >/dev/null 2>&1; then
            kos_sudo restorecon -- "${kwin_destinations[@]}"
        fi
        if (( ${#previous[@]} )); then
            changed+=("${!previous[@]}")
            kos_sudo rm -f -- "${!previous[@]}"
        fi
        mv -fT -- "$manifest_temp" "$kwin_manifest"
    )
    trap - HUP INT TERM
}
