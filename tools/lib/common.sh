# shellcheck shell=bash

# Core never manages the independent Calendar or PIM services.
readonly -a KOS_USER_UNITS=(kos-platform.service kos-data.service kos-shell.service)
readonly -a KOS_KWIN_INSTALL_TOOLS=(sudo kwriteconfig6)

# Only the entry point and adapter switch select module names. Never pass
# CLI or os-release values as paths. Load modules before the first write.
load_modules() {
    local module path
    for module in "$@"; do
        path="$project_dir/tools/lib/$module.sh"
        if [[ ! -f "$path" || ! -r "$path" || ! -s "$path" ]]; then
            printf 'Missing, empty or unreadable kosctl module: %s\n' "$path" >&2
            return 1
        fi
        source "$path"
    done
}

# Shared paths live for one CLI invocation. The entry point sets project_dir.
init_kos_paths() {
    build_dir=${KOS_BUILD_DIR:-"$project_dir/.build/kosctl"}
    prefix=${KOS_PREFIX:-"$HOME/.local"}
    config_dir=${XDG_CONFIG_HOME:-"$HOME/.config"}
    runtime_unit_dir="$config_dir/systemd/user"
    glass_build_dir="$build_dir/kwin-effects-glass"
    kwin_system_prefix=/usr
    kwin_manifest="$prefix/share/kos/kwin-system-files.manifest"
    kwin_effect_state="$prefix/share/kos/kwin-effect-state"
    kos_shell_id=org.kos.desktop
    shells_dir="$prefix/share/plasma/shells/$kos_shell_id"
    laf_dir="$prefix/share/plasma/look-and-feel/$kos_shell_id"
    plasma_shell_state="$prefix/share/kos/plasma-shell-state"
}

# Both compiler front-ends dump scratch into $TMPDIR, and on many systems that
# is /tmp -- here a 10 MB tmpfs. Two moderately parallel translation units are
# enough to fill it and fail the build with "设备上没有空间" partway through,
# which is what makes raising the job count look unsafe. Redirect everything
# into the build tree instead, where there is room. Any caller-supplied TMPDIR
# still wins, so `TMPDIR=/big/disk ./tools/kosctl install` behaves as asked.
prepare_kos_scratch() {
    export TMPDIR="${TMPDIR:-$build_dir/tmp}"
    export GOTMPDIR="${GOTMPDIR:-$build_dir/tmp}"
    mkdir -p -- "$build_dir/tmp"
}

# How many compile jobs to ask for.
#
# The two cmake invocations below defaulted to two jobs, so an 18-thread machine
# built with an effective parallelism of about 2.3 and a first `kosctl install`
# took close to two minutes. nproc is the right basis, but not unbounded: past
# roughly twelve the parallel steps contend for memory bandwidth and the wall
# clock climbs back (measured -j8 59.7s, -j12 49.6s, -j16 53.2s), so cap rather
# than matching a large machine. CMAKE_BUILD_PARALLEL_LEVEL overrides entirely.
kos_build_jobs() {
    local jobs=${CMAKE_BUILD_PARALLEL_LEVEL:-}
    if [[ -z "$jobs" ]]; then
        jobs=$(nproc 2>/dev/null || printf '4')
        (( jobs > 12 )) && jobs=12
    fi
    printf '%s' "$jobs"
}

resolve_quickshell_bin() {
    command -v qs || command -v quickshell || true
}

resolve_qdbus_bin() {
    command -v qdbus6 2>/dev/null \
        || command -v qdbus-qt6 2>/dev/null \
        || { [[ -x /usr/lib64/qt6/bin/qdbus ]] && printf '/usr/lib64/qt6/bin/qdbus\n'; } \
        || { [[ -x /usr/lib/qt6/bin/qdbus ]] && printf '/usr/lib/qt6/bin/qdbus\n'; } \
        || command -v qdbus 2>/dev/null \
        || true
}

is_nixos() {
    [[ -f /etc/NIXOS ]]
}

kwin_plugins_enabled() {
    case "${KOS_BUILD_KWIN_PLUGINS:-ON}" in
        0|OFF|off|FALSE|false|NO|no) return 1 ;;
        *) return 0 ;;
    esac
}

session_bus_address() {
    local socket="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus"
    if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
        printf '%s\n' "$DBUS_SESSION_BUS_ADDRESS"
    elif [[ -S "$socket" ]]; then
        printf 'unix:path=%s\n' "$socket"
    fi
}
