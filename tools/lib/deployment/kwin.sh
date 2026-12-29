# shellcheck shell=bash

# KOS is the first-install default. Settings saves the previous decoration
# before selecting it and preserves later opt-outs across upgrades.
# KWin reads it from this legacy config group even though KDecoration3 plugins
# install into an `org.kde.kdecoration3` directory.
kwin_decoration_group=org.kde.kdecoration2

declare -gra KOS_KWIN_EFFECTS=(kos_bridge kos_dock_window_animation kos_context_menu_input glass)

remember_blur_state() {
    [[ -e "$kwin_effect_state" ]] && return 0
    local blur_enabled temp
    # Preserve the configured preference even when the current session has
    # not loaded blur (e.g. because the GPU does not support it).
    if command -v kreadconfig6 >/dev/null 2>&1; then
        blur_enabled=$(kreadconfig6 --file kwinrc --group Plugins --key blurEnabled --default true)
    else
        blur_enabled=$(kwin_session_dbus /Effects org.kde.kwin.Effects.isEffectLoaded blur || true)
    fi
    if [[ "$blur_enabled" != true && "$blur_enabled" != false ]]; then
        printf 'Could not determine the previous KWin blur setting.\n' >&2
        return 1
    fi
    mkdir -p -- "${kwin_effect_state%/*}"
    temp=$(mktemp -- "$kwin_effect_state.XXXXXXXX")
    printf 'blurEnabled=%s\n' "$blur_enabled" > "$temp"
    mv -fT -- "$temp" "$kwin_effect_state"
}

# Omit --notify entirely. It is a flag, so giving it a value of false
# still sends ConfigChanged to the running compositor.
enable_kwin_effects() {
    if [[ ! -x "$prefix/bin/kos-settings" ]]; then
        printf 'KOS decoration defaults require the installed kos-settings backend.\n' >&2
        return 1
    fi
    remember_blur_state
    kwriteconfig6 --file kwinrc --group Plugins --key blurEnabled --type bool false
    local effect
    for effect in "${KOS_KWIN_EFFECTS[@]}"; do
        # An explicit opt-out in KDE System Settings survives start and upgrades.
        # kreadconfig6 --type bool reports its result via the exit status.
        if [[ "$effect" == kos_dock_window_animation ]] && command -v kreadconfig6 >/dev/null 2>&1 \
                && ! kreadconfig6 --file kwinrc --group Plugins --key "${effect}Enabled" --default true --type bool; then
            continue
        fi
        kwriteconfig6 --file kwinrc --group Plugins --key "${effect}Enabled" --type bool true
    done
    "$prefix/bin/kos-settings" --install-window-defaults
    printf 'KWin effects enabled in kwinrc for the next KWin/session start.\n'
}

# Warn if a failed restoration leaves the removed decoration selected.
warn_kos_decoration_selected() {
    command -v kreadconfig6 >/dev/null 2>&1 || return 0
    [[ "$(kreadconfig6 --file kwinrc --group "$kwin_decoration_group" \
            --key library --default '')" == kos_decoration ]] || return 0
    printf 'kwinrc still selects kos_decoration, whose plugin is being removed.\n'
    printf 'Choose another one in System Settings > Window Decorations.\n'
}

# The Liquid Glass decoration is gone from the tree, so its plugin file is
# removed as a stale entry. A kwinrc that still names it would then point at
# nothing, and this is the only place that knows the name it used to have.
warn_replaced_decoration_selected() {
    command -v kreadconfig6 >/dev/null 2>&1 || return 0
    [[ "$(kreadconfig6 --file kwinrc --group "$kwin_decoration_group" \
            --key library --default '')" == kos_liquid_glass ]] || return 0
    printf 'kwinrc still selects kos_liquid_glass, which no longer exists.\n'
    printf 'Choose KOS or another one in System Settings > Window Decorations.\n'
}

install_kwin_plugins() {
    kwin_plugins_enabled || return 0

    publish_kwin_files
    enable_kwin_effects
    printf 'Installed and enabled KOS Bridge, Dock Animation, Context Menu Input, and Glass.\n'
    printf 'KOS decoration is the first-install default; later choices are preserved.\n'
    printf 'Manage window appearance and animations in kos-settings.\n'
    warn_replaced_decoration_selected
}

uninstall_kwin_plugins() {
    # A standalone rebuild writes a manifest but has no settings to restore.
    # A user-only installation owns neither.
    if [[ ! -e "$kwin_effect_state" ]]; then
        remove_kwin_files
        rm -f -- "$kwin_manifest"
        return 0
    fi
    local effect saved
    saved=$(head -n 1 -- "$kwin_effect_state")
    case "$saved" in
        blurEnabled=true|blurEnabled=false) ;;
        # Older offline installs used kreadconfig6 --type bool. A true value
        # exited successfully with no text, leaving exactly this record.
        blurEnabled=) saved=blurEnabled=true ;;
        *) printf 'Invalid saved blur setting in %s.\n' "$kwin_effect_state" >&2; return 1 ;;
    esac
    if [[ -x "$prefix/bin/kos-settings" ]]; then
        "$prefix/bin/kos-settings" --restore-window-defaults || return 1
    fi
    # Keep these overrides and the saved preference on a failed removal.
    for effect in "${KOS_KWIN_EFFECTS[@]}"; do
        kwriteconfig6 --file kwinrc --group Plugins --key "${effect}Enabled" --type bool false
    done
    kwriteconfig6 --file kwinrc --group Plugins --key blurEnabled --type bool "${saved#*=}"
    remove_kwin_files
    for effect in "${KOS_KWIN_EFFECTS[@]}"; do
        kwriteconfig6 --file kwinrc --group Plugins --key "${effect}Enabled" --delete
    done
    rm -f -- "$kwin_manifest" "$kwin_effect_state"
    warn_kos_decoration_selected
}
