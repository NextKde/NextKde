{
  lib,
  stdenv,
  cmake,
  kdePackages,
  src,
}:

stdenv.mkDerivation {
  pname = "kwin-window-farewell";
  version = lib.removeSuffix "\n" (builtins.readFile "${src}/VERSION");
  # Keep the sibling plugin sources available; the effect directory is the root.
  inherit src;
  sourceRoot = "source/kwin/window-farewell";

  nativeBuildInputs = [
    cmake
    kdePackages.extra-cmake-modules
  ];

  buildInputs = [
    kdePackages.kwin
    kdePackages.qtbase
  ];

  cmakeFlags = [ "-DCMAKE_BUILD_TYPE=Release" ];
  dontWrapQtApps = true;

  meta = with lib; {
    description = "Staggered window fade-out used by the KOS shutdown farewell";
    homepage = "https://gitee.com/xiaoyintx_ciallo/test";
    license = licenses.gpl3;
    platforms = platforms.linux;
  };
}
