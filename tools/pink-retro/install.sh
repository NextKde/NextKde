#!/usr/bin/env bash
# Install only for the current Plasma user. Run from a graphical session.
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$PWD/.build/pink
data=$HOME/.local/share/pink-retro
desk=$HOME/.local/share/applications/org.kde.dolphin.desktop
service=$HOME/.config/systemd/user/plasma-dolphin.service.d/pink-retro.conf
src=shell/desktop/modules/dock
dock=$HOME/.config/quickshell/kos/desktop/modules/dock
files=(DockInfoCarousel.qml DockWindow.qml DockContainer.qml DockConfigService.qml qmldir)
refresh() {
    systemctl --user daemon-reload
    kbuildsycoca6 --noincremental
    systemctl --user restart kos-shell
}
if [[ ${1:-} == undo ]]; then
    test -d "$data/original"
    for f in "${files[@]}" RetroSurface.qml xp.png classic.png; do
        cmp -s "$dock/$f" "$data/installed/$f" || {
            echo "Dock has changed since installation: $f" >&2
            exit 1
        }
    done
    cmp "$desk" "$data/dolphin.desktop"
    cmp "$service" "$data/pink-retro.conf"
    "$data/pink-animation" "$(cat "$data/previous")"
    for f in "${files[@]}"; do cp "$data/original/$f" "$dock/$f"; done
    rm -- "$dock/RetroSurface.qml" "$dock/xp.png" "$dock/classic.png" "$desk" "$service"
    mv "$data" "$data.backup-$(date +%s)"
    refresh
    exit
fi
[[ ! -e "$desk" && ! -e "$service" && ! -e "$data" ]] || {
    echo "Existing Dolphin override or installation found. Aborting." >&2
    exit 1
}
test -d "$dock"
cmake -S tools/pink-retro -B "$build" -G Ninja
cmake --build "$build" --parallel 2
mkdir -p "$data"/{original,installed,styles} "$(dirname "$desk")" "$(dirname "$service")"
for f in "${files[@]}"; do cp "$dock/$f" "$data/original/"; done
kreadconfig6 --file kwinrc --group Effect-kos_dock_window_animation \
    --key HideAnimationSelection --default scale >"$data/previous"
install -m755 "$build/styles/libpinkglass.so" "$data/styles/"
install -m755 "$build/pink-animation" "$data/"
cat >"$data/launch" <<'EOF'
#!/bin/sh
export QT_PLUGIN_PATH="$HOME/.local/share/pink-retro${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}"
exec /usr/bin/dolphin -style PinkGlass "$@"
EOF
chmod 755 "$data/launch"
sed "s|^Exec=dolphin |Exec=\"$data/launch\" |" /usr/share/applications/org.kde.dolphin.desktop >"$data/dolphin.desktop"
grep -q 'pink-retro/launch' "$data/dolphin.desktop"
desktop-file-validate "$data/dolphin.desktop"
printf '[Service]\nExecStart=\nExecStart="%s/launch" --daemon\n' "$data" >"$data/pink-retro.conf"
cp "$data/dolphin.desktop" "$desk"
cp "$data/pink-retro.conf" "$service"
for f in "${files[@]}" RetroSurface.qml xp.png classic.png; do
    cp "$src/$f" "$data/installed/"
    cp "$src/$f" "$dock/"
done
"$data/pink-animation" genie
refresh
