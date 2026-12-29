# shellcheck shell=bash

# Arch ships the optional panel headers in the fcitx5 runtime package.
adapter_core_packages=(
    git python quickshell cmake ninja gcc qt6-base qt6-declarative qt6-tools qt6-translations qt6-quick3d qt6-svg qt6-imageformats qt6-5compat qt6-wayland go curl
    extra-cmake-modules wayland wayland-protocols gtk3 gtk4 pkgconf flatpak ostree gnupg libarchive
    kwindowsystem kiconthemes kglobalaccel kguiaddons kio kcmutils patchelf libxcb
)
adapter_kwin_packages=(
    kwin kconfig ki18n
    kcoreaddons kdecoration gettext vulkan-headers
)
adapter_fcitx_packages=()

adapter_package_installed() {
    pacman -Q "$1" >/dev/null 2>&1
}

adapter_install_command=(pacman -S --needed --)
