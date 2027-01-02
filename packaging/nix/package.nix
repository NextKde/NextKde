{
  lib,
  stdenv,
  pkgs,
  src,
  quickshell ? pkgs.quickshell,
  buildWeather ? false,
}:

let
  shell-data-service = pkgs.callPackage ./shell-data-service.nix { inherit src; };
  kos-settings = pkgs.callPackage ./kos-settings.nix {
    inherit src;
    quickshell = if quickshell != null then quickshell else pkgs.quickshell;
  };
  kos-platform = pkgs.callPackage ./kos-platform.nix { inherit src; };
  kos-surface-shape = pkgs.callPackage ./kos-surface-shape.nix { inherit src; };
  kos-spatial3d = pkgs.callPackage ./kos-spatial3d.nix { inherit src; };
  kwin-dock-window-animation = pkgs.callPackage ./kwin-dock-window-animation.nix { inherit src; };
  kwin-window-farewell = pkgs.callPackage ./kwin-window-farewell.nix { inherit src; };
  kwin-stage-animation = pkgs.callPackage ./kwin-stage-animation.nix { inherit src; };
  kwin-context-menu-input = pkgs.callPackage ./kwin-context-menu-input.nix { inherit src; };
  kwin-effects-glass = pkgs.callPackage ./kwin-effects-glass.nix { inherit src; };
  kwin-kos-bridge = pkgs.callPackage ./kwin-kos-bridge.nix { inherit src; };
  kosctl = pkgs.callPackage ./kosctl.nix { inherit src; };
  kwin-kos-decoration = pkgs.callPackage ./kwin-kos-decoration.nix { inherit src; };
  # Independent application archive: this is a flat download hash, not a
  # fetchFromGitHub unpacked-source hash. Never reuse core src as app source.
  kos-weather = if buildWeather then pkgs.callPackage ./kos-weather.nix {
    version = "0.2.0";
    src = pkgs.fetchurl {
      name = "kos-apps-76068d787af68a1d5f759146787c00e8a71a8d1c.tar.gz";
      url = "https://codeload.github.com/NextKde/kos-apps/tar.gz/76068d787af68a1d5f759146787c00e8a71a8d1c";
      hash = "sha256-viGWmVEV0+7xUeD+erUn+LEH8TYxlFrdNWV/Su+WQGE=";
    };
  } else null;

  qs_bin = if quickshell != null then "${quickshell}/bin/quickshell" else "/run/current-system/sw/bin/quickshell";

  patched-platform-service = stdenv.mkDerivation {
    name = "kos-platform.service";
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/systemd/user
      sed -e 's|%h/.local/libexec/kos-platform|${kos-platform}/libexec/kos-platform|g' \
          -e 's|%h/.local/share/kos/platform/kwin/window-bridge.js|${kos-platform}/share/kos/platform/kwin/window-bridge.js|g' \
        ${src}/packaging/systemd/kos-platform.service \
        > $out/lib/systemd/user/kos-platform.service
      runHook postInstall
    '';
  };

  patched-data-service = shell-data-service.passthru.patched-service;

  patched-shell-service = stdenv.mkDerivation {
    name = "kos-shell.service";
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/systemd/user
      sed 's|@QS_EXEC@|${qs_bin}|g' \
        ${src}/packaging/systemd/kos-shell.service.in \
        > $out/lib/systemd/user/kos-shell.service
      sed -i 's|^Environment=QML2_IMPORT_PATH=.*|Environment=QML2_IMPORT_PATH=%h/.config/quickshell/kos:${kos-spatial3d}/lib/qt6/qml:${pkgs.kdePackages.qtquick3d}/lib/qt-6/qml:${pkgs.kdePackages.qt5compat}/lib/qt-6/qml|' $out/lib/systemd/user/kos-shell.service
      sed -i '/^Environment=QML2_IMPORT_PATH=/a Environment=QT_PLUGIN_PATH=${pkgs.kdePackages.qtsvg}/lib/qt-6/plugins:${pkgs.kdePackages.qtimageformats}/lib/qt-6/plugins' $out/lib/systemd/user/kos-shell.service
      runHook postInstall
    '';
  };
in
stdenv.mkDerivation {
  pname = "kos-desktop";
  version = lib.removeSuffix "\n" (builtins.readFile "${src}/VERSION");
  inherit src;

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    # --- Binaries ---
    mkdir -p $out/libexec
    ln -s ${kos-platform}/libexec/kos-platform $out/libexec/kos-platform
    ln -s ${kos-platform}/libexec/kos-ai-worker $out/libexec/kos-ai-worker
    mkdir -p $out/lib/fcitx5 $out/share/fcitx5/addon
    ln -s ${kos-platform}/lib/fcitx5/libnextkde-inputpanel.so $out/lib/fcitx5/libnextkde-inputpanel.so
    ln -s ${kos-platform}/share/fcitx5/addon/nextkde-inputpanel.conf $out/share/fcitx5/addon/nextkde-inputpanel.conf
    ln -s ${shell-data-service}/libexec/kos-data-service $out/libexec/kos-data-service

    mkdir -p $out/bin
    ln -s ${kos-settings}/bin/kos-settings $out/bin/kos-settings
    ln -s ${kos-settings}/bin/kos-apps $out/bin/kos-apps
    ln -s ${kos-settings}/bin/kos-app-update-agent $out/bin/kos-app-update-agent
    if [ -x ${kos-settings}/bin/kos-flatpak-worker ]; then
      ln -s ${kos-settings}/bin/kos-flatpak-worker $out/bin/kos-flatpak-worker
    fi
    mkdir -p $out/etc/xdg/autostart
    cp ${kos-settings}/etc/xdg/autostart/kos-app-updates.desktop $out/etc/xdg/autostart/
    mkdir -p $out/lib/gtk-3.0/modules
    ln -s ${kos-settings}/lib/gtk-3.0/modules/libkos-gtk-window-controls.so $out/lib/gtk-3.0/modules/libkos-gtk-window-controls.so
    ln -s ${kos-settings}/lib/libkos-gtk4-window-controls.so $out/lib/libkos-gtk4-window-controls.so

    # --- Weather app (optional) ---
    ${lib.optionalString buildWeather ''
      ln -s ${kos-weather}/bin/kos-weather $out/bin/kos-weather
    ''}

    # --- Shared QML / Shell ---
    mkdir -p $out/share/kos-desktop
    cp -r shell/ $out/share/kos-desktop/
    cp -r shared/ $out/share/kos-desktop/
    cp shell/shell.qml $out/share/kos-desktop/shell.qml
    cp -r shell/desktop $out/share/kos-desktop/desktop

    # --- Settings QML (for reference; kos-settings binary embeds path) ---
    mkdir -p $out/share/kos/settings
    cp apps/settings/*.qml $out/share/kos/settings/
    cp -r apps/settings/icons $out/share/kos/settings/

    # --- Official default widget packages ---
    if [ -d widgets ]; then
      mkdir -p $out/share/kos/default-widgets
      cp -r widgets/. $out/share/kos/default-widgets/
    fi
    mkdir -p $out/qml/Kos
    ln -s ${kos-spatial3d}/lib/qt6/qml/Kos/Spatial3D $out/qml/Kos/Spatial3D
    ln -s ${kos-surface-shape}/lib/qt6/qml/Kos/SurfaceShape $out/qml/Kos/SurfaceShape

    # --- KWin bridge script ---
    mkdir -p $out/share/kos/platform/kwin
    ln -s ${kos-platform}/share/kos/platform/kwin/window-bridge.js \
      $out/share/kos/platform/kwin/window-bridge.js

    # --- Shared QML ---
    # The whole tree, not just controls/: apps/settings is a separate process and
    # resolves `import "../../shared/qml/<dir>"` against its own installed
    # location, so controls/ alone leaves the colorize/ import unresolvable and
    # the window dies in QQmlApplicationEngine before it is ever shown. Build
    # files and tests must never reach the installed tree.
    mkdir -p $out/share/shared/qml
    cp -r shared/qml/. $out/share/shared/qml/
        cp -r shared/Icons $out/share/shared/Icons
        rm -f $out/share/shared/Icons/CMakeLists.txt
    find $out/share/shared/qml -maxdepth 1 \
        -name CMakeLists.txt -o -name 'test_*.mjs' | xargs -r rm -f

    # --- Desktop entries ---
    mkdir -p $out/share/applications
    substitute packaging/desktop/kos-settings.desktop.in \
      $out/share/applications/kos-settings.desktop \
      --replace-fail 'kos-settings' "${kos-settings}/bin/kos-settings"
    substitute packaging/desktop/org.kos.Platform.desktop.in \
      $out/share/applications/org.kos.Platform.desktop \
      --replace-fail '@KOS_PLATFORM_EXEC@' "${kos-platform}/libexec/kos-platform"
    # KWin compares Exec's canonical path to the running executable.
    kos_shell_exec=$(readlink -f ${qs_bin})
    substitute packaging/desktop/org.kos.Shell.desktop.in \
      $out/share/applications/org.kos.Shell.desktop \
      --replace-fail '@KOS_SHELL_EXEC@' "$kos_shell_exec"

    # --- Systemd user services ---
    mkdir -p $out/lib/systemd/user
    cp ${patched-platform-service}/lib/systemd/user/kos-platform.service \
      $out/lib/systemd/user/
    cp ${patched-data-service}/lib/systemd/user/kos-data.service \
      $out/lib/systemd/user/
    cp ${patched-shell-service}/lib/systemd/user/kos-shell.service \
      $out/lib/systemd/user/

    mkdir -p $out/share/kos
    cat > $out/share/kos/release.json <<'RELEASE_JSON'
    ${builtins.toJSON {
      version = lib.removeSuffix "\n" (builtins.readFile "${src}/VERSION");
      revision = if builtins.isAttrs src then src.rev or (src.dirtyRev or "unknown") else "unknown";
      dirty = if !builtins.isAttrs src then null else if src ? rev then false else if src ? dirtyRev then true else null;
      tag = "";
    }}
    RELEASE_JSON

    runHook postInstall
  '';

  passthru = {
    inherit shell-data-service kos-settings kos-platform kos-spatial3d kos-surface-shape kosctl
            kwin-dock-window-animation kwin-window-farewell kwin-stage-animation kwin-context-menu-input kwin-effects-glass
            kwin-kos-bridge kwin-kos-decoration;
    inherit patched-platform-service patched-shell-service;
    weather = if buildWeather then kos-weather else null;
  };

  meta = with lib; {
    description = "KOS Desktop Shell - iPadOS-style desktop for KDE Plasma 6";
    homepage = "https://gitee.com/xiaoyintx_ciallo/test";
    license = licenses.gpl3;
    platforms = platforms.linux;
  };
}
