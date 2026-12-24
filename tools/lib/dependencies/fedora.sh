# shellcheck shell=bash

# Fedora names for the same default build, checked against Fedora 44. Qt keeps
# QPA private headers in qt6-qtbase-private-devel and QuickPrivate in
# qt6-qtdeclarative-devel. zlib-devel is a virtual
# name provided by zlib-ng-compat-devel, which is why checks go through
# `rpm -q --whatprovides` instead of plain `rpm -q`.
adapter_core_packages=(
    git python3 cmake ninja-build gcc-c++ golang curl patchelf pkgconf-pkg-config
    quickshell
    extra-cmake-modules wayland-devel wayland-protocols-devel libxkbcommon-devel gtk3-devel gtk4-devel flatpak-devel ostree-devel flatpak gnupg2
    qt6-qtbase-devel qt6-qtbase-private-devel qt6-qtdeclarative-devel qt6-qttools qt6-qttools-devel
    fontconfig-devel libarchive-devel
    qt6-qttranslations qt6-qtquick3d-devel qt6-qtsvg-devel qt6-qtwayland-devel
    qt6-qtimageformats qt6-qt5compat-devel
    kf6-kwindowsystem-devel kf6-kiconthemes-devel kf6-kglobalaccel-devel
    kf6-kio-devel kf6-kcmutils-devel kf6-kcalendarcore-devel
    libxcb-devel
)
adapter_fcitx_packages=(
    fcitx5-devel
)
adapter_kwin_packages=(
    kwin-devel libdrm-devel mesa-libgbm-devel libepoxy-devel
    kf6-kconfig-devel kf6-ki18n-devel kf6-kguiaddons-devel
    kf6-kcoreaddons-devel kdecoration-devel libplasma-devel
    gettext vulkan-headers vulkan-loader-devel zlib-devel
)

adapter_package_installed() {
    rpm -q --whatprovides "$1" >/dev/null 2>&1
}

adapter_install_command=(dnf install -y)
