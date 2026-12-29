{ flake, system ? "x86_64-linux", buildWeather ? false }:

let
  lib = flake.inputs.nixpkgs.lib;
  host = lib.nixosSystem {
    inherit system;
    modules = [
      flake.nixosModules.kos
      {
        services.kos = {
          enable = true;
          weather.enable = buildWeather;
        };
        # A passthru marker does not rebuild KWin, but reveals whether the
        # module actually uses the host's package set rather than self.packages.
        nixpkgs.overlays = [
          (final: prev: {
            kdePackages = prev.kdePackages.overrideScope (kdeFinal: kdePrev: {
              kwin = kdePrev.kwin.overrideAttrs (old: {
                passthru = (old.passthru or {}) // { nextkdeHostPackage = true; };
              });
            });
          })
        ];
      }
    ];
  };
  findPackage = name: lib.findFirst (pkg: lib.getName pkg == name)
    (throw "NixOS module did not install ${name}") host.config.environment.systemPackages;
  kos = findPackage "kos-desktop";
  cli = findPackage "kosctl";
  control = findPackage "kos-ctl";
  services = host.config.systemd.user.services;
  sync = services.kos-shell-init.serviceConfig.ExecStart;
  shell = services.kos-shell.serviceConfig;
  sessionTargets = [ "graphical-session.target" "plasma-workspace-wayland.target" ];
  plugins = with kos.passthru; [
    kwin-dock-window-animation kwin-stage-animation kwin-context-menu-input
    kwin-effects-glass kwin-kos-bridge kwin-kos-decoration
  ];
in
assert kos.system == system;
assert lib.all (unit: lib.all (target:
  builtins.elem target unit.wantedBy && builtins.elem target unit.partOf
) sessionTargets) [ services.kos-platform services.kos-data services.kos-shell ];
assert shell.TimeoutStopSec == "10s";
assert builtins.elem "QML_DISABLE_DISTANCEFIELD=1" shell.Environment;
assert builtins.any (input: input.nextkdeHostPackage or false)
  kos.passthru.kwin-dock-window-animation.buildInputs;
host.pkgs.runCommand "nextkde-nixos-packaging-check" {} ''
  test -x ${kos}/bin/kos-settings
  test -f ${kos}/share/kos/settings/main.qml
  test -f ${kos}/share/kos/settings/pages/FontSettingsPage.qml
  test -f ${kos}/share/kos/settings/components/SettingsSwitch.qml
  test -f ${kos}/share/kos/settings/app-store/ai-services.json
  test -f ${kos}/lib/gtk-3.0/modules/libkos-gtk-window-controls.so
  test -f ${kos}/lib/libkos-gtk4-window-controls.so
  test -x ${kos}/libexec/kos-platform
  test -x ${kos}/libexec/kos-ai-worker
  test -x ${kos}/libexec/kos-data-service
  test -x ${control}/bin/kos-ctl
  # The wrapped CLI runs from its immutable output. Exercise a command that
  # loads the modules as well as the early handlers that bypass them.
  diff -r ${flake}/tools/lib ${cli}/tools/lib
  export HOME="$TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config"
  mkdir -p "$XDG_CONFIG_HOME"
  ${cli}/bin/kosctl nix-status
  KOS_RELEASE_RECORD=${kos}/share/kos/release.json ${cli}/bin/kosctl version > version.log
  grep -F 'Installed: ${kos.version} (' version.log
  ${cli}/bin/kosctl gtk-buttons --help >/dev/null
  ${cli}/bin/kosctl firefox-buttons --help >/dev/null
  ${cli}/bin/kosctl install apps --help >/dev/null
  ${cli}/bin/kosctl install lockscreen
  desktop="$HOME/.local/share/plasma/shells/org.kos.desktop"
  test -w "$desktop/contents/lockscreen/LockFeed.qml"
  ${cli}/bin/kosctl uninstall lockscreen
  test ! -e "$desktop"
  if ${cli}/bin/kosctl update main >update.log 2>&1; then
    echo "Store update unexpectedly succeeded" >&2
    exit 1
  fi
  grep -F 'Nix store sources are immutable' update.log
  ${lib.concatMapStringsSep "\n" (plugin: ''
    test -n "$(find ${plugin}/lib -name '*.so' -print -quit)"
  '') plugins}

  # Simulate a successful IPC reply before the Shell finishes exiting.
  substitute ${shell.ExecStop} "$TMPDIR/stop" \
    --replace-fail '${host.pkgs.quickshell}/bin/quickshell' 'echo'
  sleep 1 &
  pid=$!
  MAINPID=$pid timeout 5 bash "$TMPDIR/stop" > "$TMPDIR/ipc"
  test "$(cat "$TMPDIR/ipc")" = "kill --pid $pid"
  if kill -0 "$pid" 2>/dev/null; then
    echo "ExecStop returned before the Shell exited" >&2
    exit 1
  fi

  # Exercise real deployment, including a second sync over read-only files.
  deployment="$TMPDIR/deployment"
  ${sync} "$deployment"
  chmod -R u-w "$deployment"
  ${sync} "$deployment"
  test -f "$deployment/shell.qml"
  test -f "$deployment/shared/qml/i18n/qmldir"
  test -f "$deployment/shared/qml/colorize/qmldir"
  test -f "$deployment/Kos/Spatial3D/qmldir"
  test -f "$deployment/Kos/SurfaceShape/qmldir"
  test ! -d "$deployment/shared/qml/controls/controls"
  ${if buildWeather then ''
    test -x ${kos}/bin/kos-weather
    test -x ${kos.passthru.weather}/bin/kos-weather-backend
    test ! -e ${kos.passthru.weather}/libexec/kos-data-service
    test ! -e ${kos.passthru.weather}/share/systemd/user/kos-data.service
  '' else ''
    test ! -e ${kos}/bin/kos-weather
  ''}
  touch "$out"
''
