# shellcheck shell=bash
# Check desktop prerequisites and user services using the KWin session probes.

session_bus_reachable() (
    export DBUS_SESSION_BUS_ADDRESS
    DBUS_SESSION_BUS_ADDRESS=$(session_bus_address)
    [[ -n "$DBUS_SESSION_BUS_ADDRESS" ]] || return 1
    if command -v dbus-send >/dev/null; then
        timeout 5 dbus-send --session --type=method_call --print-reply --reply-timeout=2000 \
            --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.GetId >/dev/null 2>&1
        return
    fi
    local qdbus_bin
    qdbus_bin=$(resolve_qdbus_bin)
    [[ -n "$qdbus_bin" ]] || return 1
    timeout 5 "$qdbus_bin" org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.GetId >/dev/null 2>&1
)

qt_runtime_version() {
    local qtpaths
    for qtpaths in qtpaths6 qtpaths-qt6 /usr/lib64/qt6/bin/qtpaths /usr/lib/qt6/bin/qtpaths; do
        if command -v "$qtpaths" >/dev/null 2>&1; then
            timeout 5 "$qtpaths" --qt-version 2>/dev/null || true
            return
        fi
    done
}

# Check the desktop used by install and start. Standalone build never calls this.
check_desktop_runtime() {
    local operation=$1 qs_bin=$2 failed=0 needs_session=0 plasma qt quickshell target session_info session_mode
    if [[ "$operation" == start || ( "$operation" == install && "${KOS_SKIP_SYSTEMD:-0}" != 1 ) ]]; then
        needs_session=1
    fi
    printf '\nDesktop runtime\n'
    plasma=$(LC_ALL=C QT_QPA_PLATFORM=offscreen timeout 5 plasmashell --version 2>/dev/null \
        | sed -nE 's/^plasmashell ([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' || true)
    if [[ "$plasma" == 6.* ]]; then
        printf 'ok   %-14s %s (plasmashell --version)\n' plasma "$plasma"
    else
        printf 'fail %-14s %s (KDE Plasma 6 Wayland required)\n' plasma "${plasma:-plasmashell unavailable}"
        failed=1
    fi

    qt=$(qt_runtime_version)
    if [[ "$qt" =~ ^6\.([0-9]+)\. ]] && (( 10#${BASH_REMATCH[1]} >= 6 )); then
        printf 'ok   %-14s %s (Qt 6 qtpaths)\n' qt "$qt"
    elif [[ -n "$qt" ]]; then
        printf 'fail %-14s %s (Qt 6.6+ required)\n' qt "$qt"
        failed=1
    else
        printf 'info %-14s runtime version unchecked (Qt 6 qtpaths unavailable)\n' qt
    fi

    quickshell=''
    if [[ -n "$qs_bin" ]]; then
        quickshell=$(LC_ALL=C QT_QPA_PLATFORM=offscreen timeout 5 "$qs_bin" --version 2>&1 \
            | sed -n '/^Quickshell /p' || true)
    fi
    if [[ "$quickshell" =~ ^Quickshell\ 0\.3\.[0-9]+ ]]; then
        printf 'ok   %-14s %s (%s --version)\n' quickshell "$quickshell" "$qs_bin"
    else
        printf 'fail %-14s %s (Quickshell 0.3.x required)\n' quickshell "${quickshell:-executable or version unavailable}"
        failed=1
    fi

    target=$(detect_kwin_target_version)
    if [[ "$target" =~ ^6\.([0-9]+)\. ]] && (( 10#${BASH_REMATCH[1]} >= 6 )); then
        printf 'ok   %-14s %s (kwin_wayland --version)\n' kwin-target "$target"
    elif [[ -n "$target" || ! -x "$(kwin_target_binary)" ]]; then
        printf 'fail %-14s %s (KWin Wayland 6.6+ required)\n' kwin-target "${target:-kwin_wayland unavailable}"
        failed=1
    else
        printf 'info %-14s target version unchecked (kwin_wayland --version failed)\n' kwin-target
    fi

    if ! command -v systemctl >/dev/null; then
        printf 'fail %-14s systemd --user required (systemctl unavailable)\n' user-services
        failed=1
    elif timeout 5 systemctl --user show-environment >/dev/null 2>&1; then
        printf 'ok   %-14s systemd --user manager reachable\n' user-services
    elif [[ -d /run/systemd/system || "$(< /proc/1/comm)" == systemd ]]; then
        printf 'info %-14s systemd --user unchecked (user manager unreachable). Retry from a logged-in session.\n' user-services
        (( ! needs_session )) || failed=1
    else
        printf 'fail %-14s systemd --user unavailable (no reachable user manager or systemd system)\n' user-services
        failed=1
    fi

    if session_bus_reachable; then
        printf 'ok   %-14s session bus reachable\n' session-bus
        session_info=$(kwin_session_info || true)
        session_mode=$(sed -n 's/^Operation Mode: //p' <<< "$session_info")
        case "$session_mode" in
            Wayland*) printf 'ok   %-14s compositor reports %s (KWin D-Bus)\n' plasma-session "$session_mode" ;;
            X11*) printf 'fail %-14s compositor reports %s. Log out and choose Plasma Wayland.\n' plasma-session "$session_mode"; failed=1 ;;
            *) printf 'info %-14s live Wayland session unchecked (KWin D-Bus unavailable)\n' plasma-session ;;
        esac
    else
        printf 'info %-14s unchecked (session D-Bus unreachable). Retry from a logged-in session.\n' session-bus
        (( ! needs_session )) || failed=1
    fi
    return "$failed"
}

# Unit names whose process is still running an executable that was replaced
# underneath it, one per line. Linux refuses to write a running executable
# (ETXTBSY), so an in-place deploy cannot keep the inode alive and
# /proc/<pid>/exe reads "<path> (deleted)". KWin resolves an application's
# restricted D-Bus interfaces by exactly that path -- it matches the .desktop
# whose Exec= names it and reads X-KDE-DBUS-Restricted-Interfaces -- so a stale
# kos-platform silently loses org.kde.KWin.ScreenShot2 and every window
# thumbnail fails with "The process is not authorized to take a screenshot"
# until the unit is restarted. Read-only: it never restarts anything.
stale_kos_units() {
    command -v systemctl >/dev/null 2>&1 || return 0
    local unit pid exe
    for unit in "${KOS_USER_UNITS[@]}"; do
        pid=$(systemctl --user show -p MainPID --value "$unit" 2>/dev/null || true)
        if [[ -z "$pid" || "$pid" == "0" ]]; then
            continue
        fi
        exe=$(readlink "/proc/$pid/exe" 2>/dev/null || true)
        if [[ "$exe" == *"(deleted)"* ]]; then
            printf '%s\n' "$unit"
        fi
    done
}
