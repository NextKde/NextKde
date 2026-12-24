# shellcheck shell=bash
# Manage the three systemd user units without changing compositor settings.

install_user_units() {
    local artifact_root=$1 nix_artifact=$2 qs_bin_now=$3
    mkdir -p "$runtime_unit_dir"
    if [[ "$nix_artifact" == true ]]; then
        local unit
        for unit in "${KOS_USER_UNITS[@]}"; do
            install -m 0644 "$artifact_root/lib/systemd/user/$unit" "$runtime_unit_dir/"
        done
    else
        sed "s|%h/.local|$prefix|g" \
            "$project_dir/packaging/systemd/kos-platform.service" \
            > "$runtime_unit_dir/kos-platform.service"
        # Single source of truth: the unit template lives next to the service
        # it starts (services/data-service/systemd/kos-data.service.in). The
        # apps install (tools/install-apps.sh) generates the same template
        # through CMake configure_file, so a second copy under packaging/
        # meant two writers for ~/.config/systemd/user/kos-data.service --
        # whichever install ran last silently won.
        sed "s|@CMAKE_INSTALL_FULL_LIBEXECDIR@|$prefix/libexec|g" \
            "$project_dir/services/data-service/systemd/kos-data.service.in" \
            > "$runtime_unit_dir/kos-data.service"
        sed "s|@QS_EXEC@|$qs_bin_now|g" \
            "$project_dir/packaging/systemd/kos-shell.service.in" \
            > "$runtime_unit_dir/kos-shell.service"
    fi
    chmod 0644 "$runtime_unit_dir/kos-platform.service" \
        "$runtime_unit_dir/kos-data.service" \
        "$runtime_unit_dir/kos-shell.service"
}

enable_user_services() {
    # Both paths enable without --now. Only explicit start restarts the units.
    systemctl --user daemon-reload
    systemctl --user enable "${KOS_USER_UNITS[@]}"
}

register_user_services() {
    if [[ "${KOS_SKIP_SYSTEMD:-0}" != "1" ]] && command -v systemctl >/dev/null 2>&1; then
        enable_user_services
    fi

    # `install` deliberately leaves the session alone, but a replaced binary
    # does not merely wait for a restart here: the running kos-platform loses
    # its KWin screenshot permission and every window thumbnail fails. Say so
    # explicitly rather than leaving it to look like a permissions bug.
    local stale_units
    stale_units=$(stale_kos_units)
    if [[ -n "$stale_units" ]]; then
        printf '\n'
        printf '  ⚠️  仍在运行刚被替换掉的旧二进制：%s\n' "${stale_units//$'\n'/, }"
        printf '     Still running the replaced binary: %s\n' "${stale_units//$'\n'/, }"
        printf '     症状：dock 预览与窗口缩略图报 The process is not authorized to take a screenshot\n'
        printf '     Symptom: window thumbnails fail with that KWin authorization error.\n'
        printf '  ⚡ 立即生效：./tools/kosctl start\n'
        printf '     Apply now: ./tools/kosctl start\n'
    fi
}

# Verifies that the running kos-platform is executing the binary that is
# currently on disk. A deploy that replaced the file without restarting the
# process (interrupted install, or any path that copies without the restart
# step) leaves /proc/PID/exe pointing at a "(deleted)" inode. KWin's
# screenshot sandbox resolves the caller's authorization by matching that
# executable path against the .desktop Exec entry of org.kos.Platform
# (X-KDE-DBUS-Restricted-Interfaces), so the stale-exe state silently rejects
# every window-thumbnail capture -- the Stage sidebar then shows no previews
# at all (v91 field report: 97/97 captures failed over 13 minutes). Restarting
# is idempotent and costs a few hundred milliseconds, so the check simply
# restarts when it detects the mismatch.
verify_platform_binary_currentness() {
    local pid exe
    pid=$(systemctl --user show -p MainPID --value kos-platform.service 2>/dev/null || true)
    [[ -n "$pid" && "$pid" != "0" ]] || return 0
    exe=$(readlink "/proc/$pid/exe" 2>/dev/null || true)
    [[ "$exe" == *"(deleted)"* ]] || return 0
    printf 'warn: kos-platform runs from a replaced binary (%s); restarting it' "$exe" >&2
    printf ' so KWin screenshot authorization recovers\n' >&2
    systemctl --user restart kos-platform.service
}

start_user_services() {
    if ! command -v systemctl >/dev/null 2>&1; then
        echo "systemctl is unavailable; cannot start KOS services" >&2
        return 1
    fi
    if [[ ! -x "$prefix/libexec/kos-platform" ]]; then
        echo "kos-platform is not installed; run ./tools/kosctl install first" >&2
        return 1
    fi
    if [[ ! -e "$runtime_unit_dir/kos-shell.service" ]]; then
        echo "KOS systemd units are not installed; run ./tools/kosctl install first" >&2
        return 1
    fi
    local qs_bin
    qs_bin=$(resolve_quickshell_bin)
    check_desktop_runtime start "$qs_bin"
    # Replace a manually launched `kos` instance so systemd becomes its sole
    # supervisor; the unit's --no-duplicate would otherwise exit repeatedly
    # while that instance is alive.
    if [[ -n "$qs_bin" ]]; then
        "$qs_bin" -c kos kill >/dev/null 2>&1 || true
    fi
    local proxy_name
    local -a proxy_names=()
    for proxy_name in http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY; do
        [[ -z "${!proxy_name:-}" ]] || proxy_names+=("$proxy_name")
    done
    if (( ${#proxy_names[@]} )); then
        systemctl --user import-environment "${proxy_names[@]}"
    fi
    enable_user_services
    systemctl --user restart "${KOS_USER_UNITS[@]}"
    verify_platform_binary_currentness
}

disable_user_services() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user disable --now kos-shell.service \
            kos-platform.service kos-data.service 2>/dev/null || true
    fi
}

remove_user_units() {
    rm -f "$runtime_unit_dir/kos-shell.service" \
        "$runtime_unit_dir/kos-platform.service" \
        "$runtime_unit_dir/kos-data.service"
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user daemon-reload || true
    fi
}
