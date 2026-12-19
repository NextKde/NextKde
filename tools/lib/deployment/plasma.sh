# shellcheck shell=bash

# The greeter and plasmashell both resolve the selected shells/ package.
install_theme_root() (
    local destination=$1 work
    mkdir -p -- "${destination%/*}"
    work=$(mktemp -d -- "${destination%/*}/.kos-theme.XXXXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    # The store tree is read-only. The user must be able to update LockFeed.qml
    # and replace or remove the staged package on subsequent installs.
    cp -R --no-preserve=mode -- "$project_dir/apps/lockscreen" "$work/package"
    rm -rf -- "$work/package/tests"
    rm -f -- "$work/package/README.md" "$work/package/README.zh-CN.md"
    if [[ ${2:-} == desktop-only ]]; then
        rm -rf -- "$work/package/contents/lockscreen"
    fi
    if [[ -e "$destination" || -L "$destination" ]]; then
        mv -T -- "$destination" "$work/previous"
    fi
    if ! mv -T -- "$work/package" "$destination"; then
        if [[ -e "$work/previous" || -L "$work/previous" ]]; then
            if ! mv -T -- "$work/previous" "$destination"; then
                trap - EXIT
                printf 'Could not restore %s. Previous package saved in %s/previous.\n' "$destination" "$work" >&2
            fi
        fi
        return 1
    fi
)

# Without the KDE utilities, edit only the Shell group. Preserve other groups,
# comments and unrelated keys, including keys with the same name.
plasma_shell_key_fallback() {
    local rc="$config_dir/plasmashellrc"
    if [[ ! -e "$rc" && ! -L "$rc" ]]; then rc=/dev/null; fi
    awk -v action="$1" -v value="${2:-}" '
        /^[[:space:]]*\[/ {
            shell = ($0 ~ /^[[:space:]]*\[Shell\][[:space:]]*$/)
            if (shell && action == "write" && !written && value != "--delete") {
                print
                print "ShellPackage=" value
                written = 1
                next
            }
        }
        shell && /^[[:space:]]*ShellPackage[[:space:]]*=/ {
            sub(/^[^=]*=[[:space:]]*/, "")
            previous = $0
            next
        }
        action == "write" { print }
        END {
            if (action == "read") print previous
            else if (!written && value != "--delete") print "[Shell]\nShellPackage=" value
        }
    ' "$rc"
}

previous_plasma_shell() {
    if command -v kreadconfig6 >/dev/null 2>&1; then
        kreadconfig6 --file plasmashellrc --group Shell --key ShellPackage
    else
        plasma_shell_key_fallback read
    fi
}

write_shell_package_key() (
    if command -v kwriteconfig6 >/dev/null 2>&1; then
        kwriteconfig6 --file plasmashellrc --group Shell --key ShellPackage "$1" || return 1
    else
        local temp
        mkdir -p -- "$config_dir" || return 1
        temp=$(mktemp -- "$config_dir/.plasmashellrc.XXXXXXXX") || return 1
        trap 'rm -f -- "$temp"' EXIT
        plasma_shell_key_fallback write "$1" > "$temp" || return 1
        mv -T -- "$temp" "$config_dir/plasmashellrc" || return 1
    fi
    local selected
    selected=$(previous_plasma_shell) || return 1
    if [[ "$1" == --delete ]]; then
        [[ "$selected" != "$kos_shell_id" ]]
    else
        [[ "$selected" == "$1" ]]
    fi
)

# plasmashell names its appletsrc after the shell package, so switching shells
# starts containment config from an empty file and the wallpaper resets to
# the default. Seed the org.kos file from the previous shell's instead:
# desktop containments are carried over, rewritten to the wallpaper-only
# plugin so no folder view survives the switch; panels are left behind
# because KOS ships its own bar and dock.
migrate_plasma_appletsrc() {  # $1: previous shell id
    local from="$config_dir/plasma-$1-appletsrc"
    local to="$config_dir/plasma-$kos_shell_id-appletsrc"
    [[ -s "$from" && ! -e "$to" ]] || return 0
    awk '
        function is_desktop_plugin(p) {
            return p == "org.kde.plasma.folder" || p == "org.kde.desktopcontainment"
        }
        function remember() {
            if (base && is_desktop_plugin(plugin))
                keep[id] = 1
        }
        FNR == 1 && NR != FNR && !pass2 {   # pass 1 just ended
            remember()
            pass2 = 1
        }
        FNR == NR {                         # pass 1: learn desktop ids
            if ($0 ~ /^\[Containments\]\[[0-9]+\]$/) {
                remember()
                tmp = $0
                sub(/^\[Containments\]\[/, "", tmp)
                sub(/\]$/, "", tmp)
                id = tmp
                base = 1
                plugin = ""
            } else if ($0 ~ /^\[/) {
                remember()
                base = 0
            } else if (base && $0 ~ /^plugin=/) {
                plugin = substr($0, 8)
            }
            next
        }
        # pass 2: copy the kept sections, rewriting only the base plugin
        /^\[/ {
            want = 0
            isbase = 0
            if ($0 ~ /^\[Containments\]\[[0-9]+\]/) {
                tmp = $0
                sub(/^\[Containments\]\[/, "", tmp)
                sub(/\].*$/, "", tmp)
                if (tmp in keep) {
                    want = 1
                    isbase = ($0 ~ /^\[Containments\]\[[0-9]+\]$/)
                }
            }
            if (want)
                print
            next
        }
        {
            if (!want)
                next
            if (isbase && $0 ~ /^plugin=/)
                $0 = "plugin=org.kde.desktopcontainment"
            print
        }
    ' "$from" "$from" > "$to" || { rm -f "$to"; return 0; }
    printf 'Desktop containments migrated from plasma-%s-appletsrc to plasma-%s-appletsrc.\n' \
        "$1" "$kos_shell_id"
}

switch_plasma_shell() {
    local previous
    previous=$(previous_plasma_shell)
    [[ "$previous" != "$kos_shell_id" ]] || return 0
    mkdir -p -- "${plasma_shell_state%/*}"
    printf '%s\n' "$previous" > "$plasma_shell_state"
    migrate_plasma_appletsrc "${previous:-org.kde.plasma.desktop}"
    if ! write_shell_package_key "$kos_shell_id"; then
        printf 'Could not select %s in plasmashellrc.\n' "$kos_shell_id" >&2
        return 1
    fi
}

restore_plasma_shell() {
    local current previous='' qdbus_bin
    current=$(previous_plasma_shell) || return 1
    [[ "$current" == "$kos_shell_id" ]] || return 0
    if [[ -s "$plasma_shell_state" ]]; then
        previous=$(head -n 1 -- "$plasma_shell_state") || return 1
    fi
    [[ "$previous" != "$kos_shell_id" ]] || return 1
    write_shell_package_key "${previous:---delete}" || return 1
    qdbus_bin=$(resolve_qdbus_bin)
    if [[ -n "$qdbus_bin" ]]; then
        "$qdbus_bin" org.kde.plasmashell /PlasmaShell \
            org.kde.PlasmaShell.changeShell "${previous:-org.kde.plasma.desktop}" \
            >/dev/null 2>&1 || true
    fi
    if [[ -n "$previous" ]]; then
        printf 'plasmashellrc ShellPackage restored to %s.\n' "$previous"
    else
        printf 'plasmashellrc ShellPackage key removed.\n'
    fi
}

remove_plasma_packages() {
    if ! restore_plasma_shell; then
        printf 'Could not verify Plasma restoration. Keeping %s and its saved selection.\n' "$kos_shell_id" >&2
        return 1
    fi
    rm -rf -- "$shells_dir" "$laf_dir"
    rm -f -- "$plasma_shell_state"
}

take_over_plasma_desktop() {
    if lockscreen_installed; then
        install_theme_root "$shells_dir"
    else
        install_theme_root "$shells_dir" desktop-only
    fi
    switch_plasma_shell
    printf 'Plasma desktop taken over: plasmashell will run the %s shell (wallpaper only).\n' \
        "$kos_shell_id"
}
