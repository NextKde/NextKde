{
  lib,
  stdenv,
  src,
  bash,
  makeWrapper,
  coreutils,
  systemd,
  kdePackages,
  quickshell,
  python3,
}:

stdenv.mkDerivation {
  pname = "kosctl";
  version = lib.removeSuffix "\n" (builtins.readFile "${src}/VERSION");
  inherit src;

  dontBuild = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    cp tools/kosctl $out/bin/kosctl
    chmod +x $out/bin/kosctl
    # Keep the relative paths used by both the module loader and early commands.
    mkdir -p $out/tools/{release,deploy,integration} $out/shared/{firefox,gtk}
    cp -r tools/lib $out/tools/
    cp tools/release/source-release.py $out/tools/release/
    cp tools/integration/{firefox_buttons.py,gtk-window-buttons.py} $out/tools/integration/
    cp shared/firefox/window-buttons.css $out/shared/firefox/
    cp shared/gtk/gtk-*.css $out/shared/gtk/
    cp tools/install-apps.sh tools/app-installer.py $out/tools/
    mkdir -p $out/apps/lockscreen
    cp -r apps/lockscreen/{metadata.json,contents} $out/apps/lockscreen/
    cp tools/deploy/deploy-runtime.py tools/deploy/deploy-shell-qml.py tools/deploy/deploy-fcitx-panel.py $out/tools/deploy/
    mkdir -p $out/platform/fcitx-panel $out/packaging/desktop
    cp platform/fcitx-panel/nextkde-inputpanel.conf $out/platform/fcitx-panel/
    cp packaging/desktop/kos-app-updates.desktop.in $out/packaging/desktop/
    cp VERSION $out/VERSION
    # The control tool's version is not proof that the desktop is installed.
    # Read the core package's system-profile record; standalone wrappers report
    # unknown unless KOS_RELEASE_RECORD explicitly selects another deployment.
    # Wrap with runtime dependencies so kosctl works from any PATH
    wrapProgram $out/bin/kosctl \
      --set-default KOS_RELEASE_RECORD "/run/current-system/sw/share/kos/release.json" \
      --prefix PATH : ${lib.makeBinPath [
        coreutils
        python3
        quickshell
        systemd
        kdePackages.kconfig
      ]}

    runHook postInstall
  '';

  meta = with lib; {
    description = "KOS Desktop Shell control tool";
    homepage = "https://gitee.com/xiaoyintx_ciallo/test";
    license = licenses.gpl3;
    platforms = platforms.linux;
  };
}
