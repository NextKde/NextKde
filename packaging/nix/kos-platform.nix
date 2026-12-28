{
    lib,
    stdenv,
    cmake,
    pkg-config,
    wayland,
    wayland-scanner,
    wayland-protocols,
    flatpak,
    libxcb,
    fcitx5,
    kdePackages,
    opencv,
    onnxruntime,
    src,
}:

stdenv.mkDerivation {
    pname = "kos-platform";
    version = lib.removeSuffix "\n" (builtins.readFile "${src}/VERSION");
    src = "${src}/platform";

    # The standalone AI library lives at `services/ai/` in the source
    # tree, while this derivation builds the platform subdirectory alone.
    postPatch = ''
      mkdir -p services
      cp -r ${src}/services/ai services/ai
    '';

    nativeBuildInputs = [
        cmake
        pkg-config
        wayland-scanner
        kdePackages.extra-cmake-modules
    ];

    buildInputs = [
        flatpak
        libxcb
        wayland
        wayland-protocols
        fcitx5
        kdePackages.qtbase
        kdePackages.qtdeclarative
        kdePackages.kiconthemes
        kdePackages.kglobalaccel
        kdePackages.kguiaddons
        kdePackages.kio
        kdePackages.kconfig
        opencv
        onnxruntime
    ];

    cmakeFlags = [
        "-DCMAKE_BUILD_TYPE=Release"
        "-DKOS_SPATIAL_ENABLED=ON"
        "-DKOS_PLATFORM_KWIN_SCRIPT_SOURCE=${src}/kwin/window-bridge.js"
        "-DBUILD_TESTING=OFF"
    ];
    dontWrapQtApps = true;

    meta = with lib; {
        description = "KOS platform integration daemon (D-Bus bridge for KWin, network, audio, etc.)";
        homepage = "https://gitee.com/xiaoyintx_ciallo/test";
        license = licenses.gpl3;
        platforms = platforms.linux;
    };
}
