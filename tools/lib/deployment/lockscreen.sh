# shellcheck shell=bash

lockscreen_installed() {
    [[ -f "$shells_dir/contents/lockscreen/LockScreen.qml" ]]
}

# The core install's unit layout is what `uninstall lockscreen` distinguishes
# a full revert from a skin strip: with the units present, the shells/ root
# belongs to the desktop takeover and must stay.
core_install_present() {
    [[ -e "$runtime_unit_dir/kos-shell.service" ]]
}

install_lockscreen() {
    install_theme_root "$shells_dir"
    install_theme_root "$laf_dir"
    switch_plasma_shell
    printf 'Lock screen installed (plasma/shells + look-and-feel, ShellPackage=%s).\n' \
        "$kos_shell_id"
}

# `uninstall lockscreen` while the core desktop takeover is installed cannot
# drop the shells/ root: plasmashell runs it as its shell. Strip the skin
# instead -- a shell package without contents/lockscreen falls back to
# org.kde.plasma.desktop's lock screen (greeterapp.cpp verifyPackageApi does
# exactly that, see apps/lockscreen/tests/theme-resolution/pkgprobe.cpp) --
# and keep the takeover intact. Without the core install, revert fully.
remove_lockscreen() {
    if core_install_present; then
        # Deleting a path inside the shells root would follow a developer's
        # symlink at the checkout (apps/lockscreen/README) into the source
        # tree, so a symlinked root is left alone.
        rm -rf "$laf_dir"
        if [[ ! -L "$shells_dir" && ! -L "$shells_dir/contents" ]]; then
            rm -rf -- "$shells_dir/contents/lockscreen"
        fi
        printf 'Lock screen removed; kscreenlocker falls back to the default skin.\n'
        printf 'The desktop takeover keeps the shells/ package (./tools/kosctl uninstall reverts it).\n'
    else
        remove_plasma_packages
        printf 'Lock screen removed (ShellPackage key reverted).\n'
    fi
}
