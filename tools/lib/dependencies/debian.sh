# shellcheck shell=bash

# Debian and Ubuntu names for the same default build. The two families differ
# most around KWin: Arch's `kwin` hard-depends on the Wayland, libdrm and libepoxy
# development files, but Debian's `kwin-dev` only pulls libepoxy-dev. libdrm-dev
# and libgbm-dev therefore have to be named explicitly or CMake stops with
# "Could NOT find Libdrm". The xcb extension headers are the same story:
# kwin-dev does not pull them and the KWinX11 export needs them.
adapter_core_packages=(
    git python3 cmake ninja-build g++ golang-go curl patchelf pkg-config libflatpak-dev libostree-dev flatpak gpgv
    quickshell
    extra-cmake-modules libwayland-dev wayland-protocols libxkbcommon-dev libgtk-3-dev libgtk-4-dev
    qt6-base-dev qt6-base-private-dev libfontconfig-dev libarchive-dev
    qt6-declarative-dev qt6-tools-dev qt6-l10n-tools qt6-translations-l10n qt6-quick3d-dev qt6-svg-dev qt6-wayland-dev
    qt6-image-formats-plugins qt6-5compat-dev libqt6svg6
    qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts
    qml6-module-qtquick-dialogs qml6-module-qtquick-window qml6-module-qtquick-effects
    qml6-module-qtqml-models qml6-module-qtqml-workerscript
    qml6-module-qt5compat-graphicaleffects
    libkf6windowsystem-dev libkf6iconthemes-dev libkf6globalaccel-dev
    libkf6kio-dev libkf6kcmutils-dev libkf6calendarcore-dev
    libxcb1-dev
)
adapter_fcitx_packages=(
    libfcitx5core-dev fcitx5-modules-dev
)
adapter_kwin_packages=(
    kwin-dev libdrm-dev libgbm-dev libepoxy-dev
    libxkbcommon-x11-dev
    libkf6config-dev libkf6i18n-dev libkf6guiaddons-dev
    libkf6coreaddons-dev libkdecorations3-dev libplasma-dev
    gettext libvulkan-dev zlib1g-dev
    libxcb-composite0-dev libxcb-randr0-dev libxcb-res0-dev
    libxcb-shm0-dev libxcb-sync-dev libxcb-xfixes0-dev libxcb-damage0-dev
    libxcb-render0-dev libxcb-shape0-dev libxcb-cursor-dev libxcb-keysyms1-dev
    libxcb-icccm4-dev libxcb-image0-dev libxcb-util-dev
)
# The X11 Xlib headers are deliberately absent: the glass effect is configured
# with -DGLASS_X11=OFF and looks for X11 with QUIET, so no Xlib-xcb bridge header
# is ever compiled. Listing them would only make `doctor` report a false miss.

# Prints the first name apt actually knows about. Each element may list alternatives.
debian_resolve_package() {
    local candidate
    local -a candidates
    # `read -ra` splits on whitespace without performing pathname expansion, so
    # an element that happens to contain a glob character can never be replaced
    # by a matching file in the current directory the way an unquoted `$1` would.
    read -ra candidates <<< "$1"
    for candidate in "${candidates[@]}"; do
        if apt-cache show "$candidate" >/dev/null 2>&1; then
            printf '%s' "$candidate"
            return 0
        fi
    done
    printf '%s' "${candidates[0]:-}"
    return 1
}

# `apt-cache show` can only answer for packages the local lists already know, so
# on a freshly installed system that has never run `apt-get update` every single
# lookup fails and the whole dependency list is reported as missing. Detecting
# that up front turns 60+ bogus `miss` lines into one actionable warning.
debian_apt_lists_ready() {
    compgen -G '/var/lib/apt/lists/*_Packages*' >/dev/null 2>&1
}

# Quickshell 0.3.x is in neither the Debian stable archives nor Ubuntu main, so
# the build cannot rely on apt alone. The advice has to be per-distribution:
# Debian ships it in trixie-backports, which needs no third-party source, while
# an Ubuntu user must use a PPA (or build it) — telling them to add a Debian
# backports suite would push them onto a foreign archive by mistake.
debian_quickshell_hint() {
    local id=$1 codename=$2
    printf 'info %-12s Quickshell 0.3.x is not in the %s archive\n' \
        quickshell "${codename:-${id:-Debian}}"
    if [[ "${id:-debian}" == ubuntu ]]; then
        printf '     %-12s options: the PPA named in README.md, or build it from source\n' ''
    elif [[ -n "$codename" ]]; then
        printf '     %-12s options: enable %s-backports (no third-party source), or build it from source\n' '' "$codename"
    else
        printf '     %-12s options: the backports suite, or build it from source\n' ''
    fi
    printf '     %-12s see README.md for the exact commands\n' ''
}

adapter_install_command=(env DEBIAN_FRONTEND=noninteractive apt-get install -y)

# Resolve each candidate immediately before querying its installed state.
debian_collect_missing() {
    local -n missing=$1
    local id=$2 codename=$3
    shift 3
    local package resolved
    local -a unavailable=()
    local -A seen=()
    if ! debian_apt_lists_ready; then
        printf 'The apt package lists are empty. Run sudo apt-get update and retry.\n' >&2
        return 1
    fi
    for package in "$@"; do
        if resolved=$(debian_resolve_package "$package"); then
            [[ -z "${seen[$resolved]:-}" ]] || continue
            seen[$resolved]=1
            dpkg -s "$resolved" >/dev/null 2>&1 || missing+=("$resolved")
        else
            unavailable+=("$package")
            if [[ "$package" == quickshell ]]; then
                debian_quickshell_hint "$id" "$codename"
            fi
        fi
    done
    if (( ${#unavailable[@]} )); then
        printf 'Not in the configured apt repositories:\n  %s\n' "${unavailable[*]}"
    fi
}

# The Debian 13 one-command installer also requests desktop integrations.
# Ordinary kosctl installs only request providers identified by the probes.
debian_runtime_packages=(
    network-manager wireplumber bluez brightnessctl
    wl-clipboard cliphist xdg-utils kde-spectacle
    libqt6sql6-sqlite qml6-module-qtquick-dialogs
    "libglib2.0-0t64 libglib2.0-0"
)

debian_install_desktop_dependencies() {
    local spatial=$1 proxy=$2
    shift 2
    local -a requested=("$@" "${debian_runtime_packages[@]}") missing_packages=()
    if [[ "${spatial,,}" != off ]]; then
        requested+=(libopencv-dev)
    fi
    debian_collect_missing missing_packages debian trixie "${requested[@]}" || return
    (( ${#missing_packages[@]} )) || return 0

    local -a apt=(env DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none
                  NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 apt-get)
    if kos_sudo "${apt[@]}" install -y "${missing_packages[@]}"; then
        return 0
    fi
    [[ -n "$proxy" ]] || return 1
    printf 'Retrying the Debian dependency installation via the configured proxy.\n' >&2
    kos_sudo "${apt[@]}" -o "Acquire::http::Proxy=$proxy" -o "Acquire::https::Proxy=$proxy" \
        install -y "${missing_packages[@]}"
}

# Tags predating the manager cannot supply the CMake probe results.
debian_install_legacy_dependencies() {
    local package
    local -a wanted=()
    for package in "${adapter_core_packages[@]}"; do
        [[ "$package" == quickshell ]] || wanted+=("$package")
    done
    wanted+=("${adapter_kwin_packages[@]}")
    if command -v fcitx5 >/dev/null; then
        wanted+=("${adapter_fcitx_packages[@]}")
    fi
    debian_install_desktop_dependencies "$1" "$2" "${wanted[@]}"
}
