# shellcheck shell=bash

select_package_backend() {
    local -n selected=$1
    local os_release=/etc/os-release
    local id='' version='' codename='' tool
    local -a tools=()
    selected[backend]=manual
    selected[reason]='explicit manual mode'

    if is_nixos; then
        selected[backend]=nix
        selected[reason]='NixOS uses the flake'
        return
    fi
    [[ "${selected[mode]}" == auto ]] || return 0

    if [[ ! -e "$os_release" ]]; then
        os_release=/usr/lib/os-release
    fi
    if [[ -r "$os_release" ]]; then
        IFS='|' read -r id version codename <<< "$(
            ID= VERSION_ID= VERSION_CODENAME=
            # os-release is system-owned and uses shell assignment syntax.
            . "$os_release"
            printf '%s|%s|%s\n' "$ID" "$VERSION_ID" "$VERSION_CODENAME"
        )"
    fi
    selected[id]=$id
    selected[codename]=$codename
    selected[reason]="no package recipe for ${id:-unknown Linux}${version:+ $version}"
    case "$id:$version" in
        arch:*) selected[backend]=arch; tools=(pacman) ;;
        debian:13|debian:13.*|ubuntu:26.04|ubuntu:26.10)
            selected[backend]=debian; tools=(apt-get apt-cache dpkg) ;;
        fedora:44|fedora:45) selected[backend]=fedora; tools=(dnf rpm) ;;
        opensuse-tumbleweed:*) selected[backend]=opensuse; tools=(zypper rpm) ;;
        *) return 0 ;;
    esac
    for tool in "${tools[@]}"; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            selected[backend]=manual
            selected[reason]="required package tool $tool is unavailable on $id"
            return 0
        fi
    done
    selected[reason]="$id${version:+ $version} via ${tools[0]}"
}

# The installed identity records the user's preference across source updates.
read_dependency_mode() {
    local record="${KOS_RELEASE_RECORD:-$prefix/share/kos/release.json}"
    if [[ ! -f "$record" ]]; then
        printf 'auto\n'
        return
    fi
    python3 - "$record" <<'PY'
import json
import sys

try:
    with open(sys.argv[1]) as stream:
        record = json.load(stream)
except (OSError, ValueError) as error:
    sys.exit(f"Cannot read install record {sys.argv[1]}: {error}")
if not isinstance(record, dict):
    sys.exit(f"Invalid install record {sys.argv[1]}: expected a JSON object.")
mode = record.get("dependencyMode", "auto")
if mode not in ("auto", "manual"):
    sys.exit("Invalid dependencyMode in the install record.")
print(mode)
PY
}

# The caller owns one associative array per command. Keep the requested mode
# separate from the effective backend when auto falls back to manual setup.
configure_dependency_mode() {
    local output=$1
    local -n result=$1
    shift
    result[mode]=auto
    result[id]=''
    result[codename]=''
    case "$#:${1:-}" in
        0:)
            if ! is_nixos; then
                result[mode]=$(read_dependency_mode) || {
                    printf 'Select --deps=manual or --deps=auto to override the install record.\n' >&2
                    return 1
                }
            fi
            ;;
        1:--deps=auto|1:--deps=manual) result[mode]=${1#--deps=} ;;
        *) usage >&2; return 2 ;;
    esac
    select_package_backend "$output"
    case "${result[backend]}" in
        manual) printf 'Dependencies: manual (%s). See docs/GettingStarted.md for setup.\n' "${result[reason]}" ;;
        nix) printf 'Dependencies: declarative (%s).\n' "${result[reason]}" ;;
        *) printf 'Dependencies: auto (%s). Use --deps=manual to prepare dependencies yourself.\n' "${result[reason]}" ;;
    esac
}

# Exactly one recipe may supply the package groups for a native install or
# rebuild. The read-only doctor only needs the selection above.
load_dependency_adapter() {
    local file hook
    local -a required_hooks=(adapter_package_installed)
    case "$1" in
        arch) file=arch ;;
        debian) file=debian; required_hooks=(debian_collect_missing debian_install_desktop_dependencies) ;;
        fedora) file=fedora ;;
        opensuse) file=opensuse; required_hooks+=(opensuse_build_dependency_signature) ;;
        *) printf 'Unknown package adapter: %s\n' "$1" >&2; return 1 ;;
    esac
    load_modules "dependencies/$file"
    local path="$project_dir/tools/lib/dependencies/$file.sh"
    if [[ -z ${adapter_core_packages[0]:-} || -z ${adapter_kwin_packages[0]:-} ||
          -z ${adapter_install_command[0]:-} ]] || ! declare -p adapter_fcitx_packages >/dev/null 2>&1; then
        printf 'Incomplete dependency adapter: %s\n' "$path" >&2
        return 1
    fi
    # A missing query function must never be treated as every package missing.
    for hook in "${required_hooks[@]}"; do
        if ! declare -F "$hook" >/dev/null; then
            printf 'Missing %s in dependency adapter: %s\n' "$hook" "$path" >&2
            return 1
        fi
    done
}

# The selected adapter provides either a provider query or APT's batch
# resolver, which takes the distribution identity for repository hints.
install_missing_packages() {
    local -n context=$1
    shift
    local package
    local -a missing_packages=()
    if [[ ${context[backend]} == debian ]]; then
        debian_collect_missing missing_packages "${context[id]}" "${context[codename]}" "$@" || return
    else
        for package in "$@"; do
            adapter_package_installed "$package" || missing_packages+=("$package")
        done
    fi
    if (( ${#missing_packages[@]} )); then
        printf 'KOS build dependencies require administrator permission:\n  %s\n' "${missing_packages[*]}"
        kos_sudo "${adapter_install_command[@]}" "${missing_packages[@]}"
    fi
}

ensure_build_dependencies() {
    local action=$1 package panel_state
    local -n selection=$2
    local -a packages=()
    if [[ ${selection[backend]} == manual ]]; then
        # Revisit failed or optional dependency probes after manual setup.
        invalidate_build_configuration
        return
    fi

    # A working SDK may come from another package or a custom search path.
    if ! command -v python3 >/dev/null || ! panel_state=$(check_build_configuration panel-state 2>/dev/null); then
        panel_state=disabled
        for package in "${adapter_core_packages[@]}"; do
            [[ "$package" == quickshell ]] || packages+=("$package")
        done
        if kwin_plugins_enabled; then
            packages+=("${adapter_kwin_packages[@]}")
        fi
    fi
    if [[ "$panel_state" != enabled ]] && command -v fcitx5 >/dev/null 2>&1; then
        packages+=("${adapter_fcitx_packages[@]}")
    fi
    if [[ "$action" == install && -z "$(resolve_quickshell_bin)" ]]; then
        packages+=(quickshell)
    fi
    if [[ "$action" == install && ${selection[backend]} == debian && ${selection[id]} == debian &&
          ${KOS_DEBIAN13_SETUP:-} == 1 ]]; then
        debian_install_desktop_dependencies "${KOS_BUILD_SPATIAL:-auto}" \
            "${KOS_DEBIAN13_APT_PROXY:-}" "${packages[@]}" || return
        invalidate_build_configuration || return
    elif (( ${#packages[@]} )); then
        install_missing_packages "$2" "${packages[@]}" || return
        invalidate_build_configuration || return
    fi
    if [[ ${selection[backend]} == opensuse ]]; then
        local signature
        signature=$(opensuse_build_dependency_signature) || return
        refresh_build_dependency_signature "$build_dir/opensuse-build-dependencies" "$signature" || return
    fi
}
