# shellcheck shell=bash

# openSUSE Tumbleweed package names. Keep optional Fcitx5 headers
# separate from the core and KWin recipes.
adapter_core_packages=(
    git python313 cmake ninja gcc-c++ go curl patchelf
    pkgconf-pkg-config gettext-tools
    quickshell
    flatpak-devel libostree-devel libarchive-devel
    qt6-base-common-devel qt6-declarative-devel qt6-declarative-imports
    qt6-tools-devel qt6-linguist-devel qt6-translations
    qt6-quick3d-devel qt6-quick3d-imports qt6-svg-devel qt6-imageformats
    qt6-wayland-devel qt6-wayland-imports
    qt6-qt5compat-devel qt6-qt5compat-imports
    qt6-base-private-devel qt6-declarative-private-devel
    kf6-extra-cmake-modules
    wayland-devel wayland-protocols-devel
    gtk3-devel gtk4-devel
    libxkbcommon-devel libxkbcommon-x11-devel
    kf6-kwindowsystem-devel kf6-kiconthemes-devel kf6-kglobalaccel-devel
    kf6-kio-devel kf6-kcalendarcore-devel kf6-kcmutils-devel
    libxcb-devel
)
adapter_fcitx_packages=(
    fcitx5-devel
)
adapter_kwin_packages=(
    kf6-kconfig-devel kf6-ki18n-devel kf6-kguiaddons-devel
    kf6-kcoreaddons-devel kwin6-devel kdecoration6-devel libplasma6-devel
    libdrm-devel libgbm-devel libepoxy-devel libX11-devel
    vulkan-devel zlib-devel
)

adapter_package_installed() {
    rpm -q "$1" >/dev/null 2>&1
}

adapter_install_command=(zypper --non-interactive install --)

opensuse_build_dependency_signature() {
    local package
    local -a required_packages=("${adapter_core_packages[@]}")
    if kwin_plugins_enabled; then
        required_packages+=("${adapter_kwin_packages[@]}")
    fi
    for package in "${required_packages[@]}"; do
        rpm -q --qf '%{NAME}=%{VERSION}-%{RELEASE}\n' "$package" 2>/dev/null \
            || printf '%s=missing\n' "$package"
    done
}
