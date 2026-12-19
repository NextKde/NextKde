# shellcheck shell=bash
# A source checkout owns the flake result. The system configuration owns KWin.

nix_deploy_artifacts() {
    local result_dir="$project_dir/result" file unit
    if [[ ! -L "$result_dir" || ! -d "$result_dir" ]]; then
        printf 'result symlink not found. Run ./tools/kosctl nix build first.\n' >&2
        return 1
    fi
    # Keep all copies and executable links on one output even if a later
    # "nix build" repoints result. Check Nix-only inputs before user backup.
    result_dir=$(realpath -e -- "$result_dir")
    local -a inputs=(share/kos/release.json share/kos/settings/main.qml
        share/kos/platform/kwin/window-bridge.js share/applications/kos-settings.desktop
        share/applications/org.kos.Platform.desktop share/applications/org.kos.Shell.desktop)
    for unit in "${KOS_USER_UNITS[@]}"; do
        inputs+=("lib/systemd/user/$unit")
    done
    for file in "${inputs[@]}"; do
        if [[ ! -f "$result_dir/$file" ]]; then
            printf 'Missing build artifact: %s/%s\n' "$result_dir" "$file" >&2
            return 1
        fi
    done
    deploy_artifacts "$result_dir" nix
    install -m 0644 "$result_dir/share/kos/release.json" "$prefix/share/kos/release.json"
}

require_nix_checkout() {
    if ! command -v nix >/dev/null 2>&1; then
        printf 'nix is not installed. Install it first:\n'
        printf '  curl -L https://nixos.org/nix/install | sh\n'
        return 1
    fi
    if [[ ! -f "$project_dir/flake.nix" ]]; then
        printf 'flake.nix not found in %s\n' "$project_dir" >&2
        return 1
    fi
}

nix_build() {
    printf '==> Building KOS via flake.nix...\n'
    nix build --impure "$project_dir#packages.x86_64-linux.kos-desktop" \
        --out-link "$project_dir/result"
}

nix_install() {
    nix_build
    printf '==> Deploying KOS user-space components from Nix store...\n'
    nix_deploy_artifacts
    printf '\n'
    if is_nixos; then
        printf '  KWin plugins are managed declaratively by your NixOS configuration.\n'
        printf '  Ensure the following is in your configuration.nix:\n'
        printf '    imports = [ inputs.kos.nixosModules.kos ];\n'
        printf '    services.kos.enable = true;\n'
        printf '  Then run: sudo nixos-rebuild switch\n'
        printf '  (or re-login for user-space changes to take effect)\n'
    else
        printf '  Run ./tools/kosctl start to apply changes.\n'
    fi
    printf '\n'
}

nix_shell() {
    printf '==> Entering Nix development shell...\n'
    nix develop "$project_dir" --impure
}

nix_status() {
    if ! command -v nix >/dev/null 2>&1; then
        printf 'miss nix          Nix package manager not installed\n'
        return 0
    fi
    printf 'ok   %-12s %s\n' nix "$(command -v nix)"
    if [[ -L "$project_dir/result" ]]; then
        local result_target
        if result_target=$(realpath -e -- "$project_dir/result" 2>/dev/null) && [[ -d "$result_target" ]]; then
            printf 'ok   %-12s %s -> %s\n' "result" "$project_dir/result" "$result_target"
        else
            printf 'miss %-12s broken build result (run ./tools/kosctl nix build)\n' result
        fi
    else
        printf 'info %-12s no build result (run ./tools/kosctl nix build)\n' "result"
    fi
    local unit
    for unit in "${KOS_USER_UNITS[@]}"; do
        if [[ -f "$runtime_unit_dir/$unit" ]]; then
            printf 'ok   %-12s %s\n' "$unit" "deployed"
        else
            printf 'miss %-12s %s\n' "$unit" "not deployed"
        fi
    done
}

nix_uninstall_hint() {
    printf '\n'
    printf '  On NixOS, system-level components (KWin plugins, binaries in PATH)\n'
    printf '  are managed by your NixOS configuration. To remove them:\n'
    printf '    1. Remove or disable: services.kos.enable = false;\n'
    printf '    2. Run: sudo nixos-rebuild switch\n'
    printf '\n'
}
