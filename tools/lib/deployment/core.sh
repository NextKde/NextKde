# shellcheck shell=bash
# User-owned artifacts only. Keep deployment calls unguarded so copy errors stop installation.

# Check required scripts and templates before deploy-runtime.py invalidates
# the old record. Nix supplies its own units, desktop entries and QML.
check_deployment_inputs() {
    local input
    local -a inputs=(
        tools/deploy/deploy-runtime.py tools/deploy/deploy-fcitx-panel.py
        packaging/desktop/kos-app-updates.desktop.in
    )
    if [[ "$1" == source ]]; then
        inputs+=(
            apps/settings/main.qml apps/lockscreen/metadata.json apps/lockscreen/contents/defaults
            kwin/window-bridge.js
            packaging/desktop/kos-settings.desktop.in
            packaging/desktop/org.kos.Platform.desktop.in packaging/desktop/org.kos.Shell.desktop.in
            packaging/systemd/kos-platform.service packaging/systemd/kos-shell.service.in
            services/data-service/systemd/kos-data.service.in
        )
    fi
    for input in "${inputs[@]}"; do
        if [[ ! -f "$project_dir/$input" || ! -r "$project_dir/$input" || ! -s "$project_dir/$input" ]]; then
            printf 'Missing or unreadable deployment input: %s/%s\n' "$project_dir" "$input" >&2
            return 1
        fi
    done
}

# Accept the source build tree or a Nix result. Link Nix executables to
# their store paths and copy editable QML, unit and desktop files.
deploy_artifacts() {
    local artifact_root=$1 layout=$2 qs_bin=${3:-} nix_artifact=false
    case "$layout" in
        source) ;;
        nix) nix_artifact=true ;;
        *) printf 'Unknown artifact layout: %s\n' "$layout" >&2; return 1 ;;
    esac
    if [[ ! -d "$artifact_root" ]]; then
        printf 'Artifact root not found: %s\n' "$artifact_root" >&2
        return 1
    fi

    local required flatpak_worker
    local optional_artifacts="$artifact_root/kos-optional-artifacts"
    local -a required_files
    if [[ "$nix_artifact" == true ]]; then
        flatpak_worker=bin/kos-flatpak-worker
        required_files=(
            libexec/kos-platform libexec/kos-data-service bin/kos-settings
            bin/kos-apps bin/kos-app-update-agent
            lib/gtk-3.0/modules/libkos-gtk-window-controls.so lib/libkos-gtk4-window-controls.so
        )
    else
        flatpak_worker=apps/settings/kos-flatpak-worker
        required_files=(
            platform/kos-platform bin/kos-data-service apps/settings/kos-settings
            apps/settings/kos-apps apps/settings/kos-app-update-agent
            apps/settings/gtk-module/libkos-gtk-window-controls.so
            apps/settings/gtk4-observer/libkos-gtk4-window-controls.so
        )
    fi
    # A previous build may have left optional artifacts on disk. Follow the
    # current CMake targets, or use the installed files from a Nix package.
    if [[ -f "$optional_artifacts" ]]; then
        grep -qx 'flatpak=ON' "$optional_artifacts" || flatpak_worker=''
    else
        [[ -e "$artifact_root/$flatpak_worker" ]] || flatpak_worker=''
    fi
    [[ -z "$flatpak_worker" ]] || required_files+=("$flatpak_worker")
    for required in "${required_files[@]}"; do
        [[ -f "$artifact_root/$required" && -x "$artifact_root/$required" ]] || {
            printf 'Missing build artifact: %s/%s\n' "$artifact_root" "$required" >&2
            return 1
        }
    done

    validate_fcitx_panel_artifact "$artifact_root" "$nix_artifact" || return 1

    # Validate canonical content before backing up/removing a working runtime.
    # Checkout aliases may have become empty directories or link-text files.
    local shell_qml_src="$project_dir/shell"
    local shared_qml_src="$project_dir/shared/qml"
    if [[ "$nix_artifact" == true ]]; then
        shell_qml_src="$artifact_root/share/kos-desktop/shell"
        shared_qml_src="$artifact_root/share/shared/qml"
    fi
    python3 "$project_dir/tools/deploy/deploy-shell-qml.py" check \
        --shell "$shell_qml_src" --shared "$shared_qml_src" || return 1
    check_deployment_inputs "$layout"

    # Replace managed runtime trees rather than overlaying versions. Back up
    # local runtime edits and kos settings before removing stale QML/plugins.
    python3 "$project_dir/tools/deploy/deploy-runtime.py" \
        --prefix "$prefix" --config "$config_dir" \
        --state "${XDG_STATE_HOME:-$HOME/.local/state}"
    mkdir -p "$prefix/libexec" "$prefix/bin" "$prefix/lib" \
        "$prefix/share/kos/platform/kwin" "$prefix/share/kos/settings" \
        "$prefix/share/shared/qml" "$prefix/share/applications"
    deploy_gtk_modules "$artifact_root" "$nix_artifact"
    deploy_fcitx_panel_artifact "$artifact_root" "$nix_artifact" "$prefix"
    local ai_installed_record="${KOS_AI_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/kos/ai}/installed.json"
    deploy_user_binaries "$artifact_root" "$nix_artifact" "$flatpak_worker" "$ai_installed_record"
    deploy_runtime_qml "$artifact_root" "$nix_artifact" "$shell_qml_src" "$shared_qml_src" "$ai_installed_record"

    # Source installs use the executable checked by the runtime probe. Nix
    # ships units and desktop entries with the store executable already set.
    install_user_units "$artifact_root" "$nix_artifact" "$qs_bin"
    deploy_desktop_entries "$artifact_root" "$nix_artifact" "$qs_bin"
    register_user_services
}

deploy_gtk_modules() {
    local artifact_root=$1 nix_artifact=$2
    mkdir -p "$prefix/lib/gtk-3.0/modules"
    if [[ "$nix_artifact" == true ]]; then
        ln -sfn "$artifact_root/lib/gtk-3.0/modules/libkos-gtk-window-controls.so" "$prefix/lib/gtk-3.0/modules/libkos-gtk-window-controls.so"
    else
        # Replace the directory entry, never overwrite a library mapped by GTK.
        install -m 0755 "$artifact_root/apps/settings/gtk-module/libkos-gtk-window-controls.so" "$prefix/lib/gtk-3.0/modules/.libkos-gtk-window-controls.so.new"
        mv -f "$prefix/lib/gtk-3.0/modules/.libkos-gtk-window-controls.so.new" "$prefix/lib/gtk-3.0/modules/libkos-gtk-window-controls.so"
    fi
    if [[ "$nix_artifact" == true ]]; then
        ln -sfn "$artifact_root/lib/libkos-gtk4-window-controls.so" "$prefix/lib/libkos-gtk4-window-controls.so"
    else
        # The preloaded GTK 4 observer; safe to replace while the old copy is mapped.
        install -m 0755 "$artifact_root/apps/settings/gtk4-observer/libkos-gtk4-window-controls.so" "$prefix/lib/.libkos-gtk4-window-controls.so.new"
        mv -f "$prefix/lib/.libkos-gtk4-window-controls.so.new" "$prefix/lib/libkos-gtk4-window-controls.so"
    fi
}

deploy_user_binaries() {
    local artifact_root=$1 nix_artifact=$2 flatpak_worker=$3 ai_installed_record=$4
    # Preserve Settings-managed AI binaries once installed.json exists;
    # otherwise clean up legacy kosctl-deployed AI binaries once.
    if [[ ! -f "$ai_installed_record" ]]; then
        rm -f "$prefix/libexec/kos-ai-worker" \
            "$prefix/lib/libonnxruntime.so" "$prefix/lib/libonnxruntime.so.1" \
            "$prefix/lib/libonnxruntime.so.1.30.0" \
            "$prefix/lib/libonnxruntime_providers_shared.so"
    fi
    rm -f "$prefix/libexec/kos-platform" \
        "$prefix/libexec/kos-data-service" "$prefix/bin/kos-settings" "$prefix/bin/kos-apps" "$prefix/bin/kos-flatpak-worker" "$prefix/bin/kos-app-update-agent"
    if [[ "$nix_artifact" == true ]]; then
        ln -s "$artifact_root/libexec/kos-platform"    "$prefix/libexec/kos-platform"
        ln -s "$artifact_root/libexec/kos-data-service" "$prefix/libexec/kos-data-service"
        ln -s "$artifact_root/bin/kos-settings"          "$prefix/bin/kos-settings"
        ln -s "$artifact_root/bin/kos-apps"              "$prefix/bin/kos-apps"
        if [[ -n "$flatpak_worker" ]]; then
            ln -s "$artifact_root/$flatpak_worker" "$prefix/bin/kos-flatpak-worker"
        fi
        ln -s "$artifact_root/bin/kos-app-update-agent"   "$prefix/bin/kos-app-update-agent"
    else
        install -m 0755 "$artifact_root/platform/kos-platform"    "$prefix/libexec/kos-platform"
        install -m 0755 "$artifact_root/bin/kos-data-service"     "$prefix/libexec/kos-data-service"
        install -m 0755 "$artifact_root/apps/settings/kos-settings" "$prefix/bin/kos-settings"
        install -m 0755 "$artifact_root/apps/settings/kos-apps"     "$prefix/bin/kos-apps"
        if [[ -n "$flatpak_worker" ]]; then
            install -m 0755 "$artifact_root/$flatpak_worker" "$prefix/bin/kos-flatpak-worker"
        fi
        install -m 0755 "$artifact_root/apps/settings/kos-app-update-agent" "$prefix/bin/kos-app-update-agent"
        if command -v patchelf >/dev/null 2>&1; then
            patchelf --set-rpath '$ORIGIN/../lib' "$prefix/libexec/kos-platform"
        fi
    fi
    if [[ -f "$project_dir/tools/ai/kos-ai-agent.py" ]]; then
        install -m 0755 "$project_dir/tools/ai/kos-ai-agent.py" "$prefix/libexec/kos-ai-agent.py"
    fi
    if [[ -f "$project_dir/apps/settings/app-store/ai-services.json" ]]; then
        mkdir -p "$prefix/share/kos/ai"
        install -m 0644 "$project_dir/apps/settings/app-store/ai-services.json" \
            "$prefix/share/kos/ai/ai-services.json"
    fi

    # --- KWin bridge script ---
    if [[ "$nix_artifact" == true ]]; then
        ln -sf "$artifact_root/share/kos/platform/kwin/window-bridge.js" \
            "$prefix/share/kos/platform/kwin/window-bridge.js"
    else
        install -m 0644 "$project_dir/kwin/window-bridge.js" \
            "$prefix/share/kos/platform/kwin/window-bridge.js"
    fi
}

deploy_desktop_entries() {
    local artifact_root=$1 nix_artifact=$2 qs_bin_now=$3
    # Session updater owns metadata checks independently of the Settings window.
    mkdir -p "$config_dir/autostart"
    sed "s|@CMAKE_INSTALL_PREFIX@|$prefix|g" \
        "$project_dir/packaging/desktop/kos-app-updates.desktop.in" \
        > "$config_dir/autostart/kos-app-updates.desktop"

    # --- Desktop entries ---
    if [[ "$nix_artifact" == true ]]; then
        install -m 0644 "$artifact_root/share/applications/kos-settings.desktop"   "$prefix/share/applications/"
        install -m 0644 "$artifact_root/share/applications/org.kos.Platform.desktop" "$prefix/share/applications/"
        install -m 0644 "$artifact_root/share/applications/org.kos.Shell.desktop" "$prefix/share/applications/"
    else
        sed "s|^Exec=.*|Exec=$prefix/bin/kos-settings|" \
            "$project_dir/packaging/desktop/kos-settings.desktop.in" \
            > "$prefix/share/applications/kos-settings.desktop"
        rm -f "$prefix/share/applications/kos-platform.desktop"
        sed "s|@KOS_PLATFORM_EXEC@|$prefix/libexec/kos-platform|g" \
            "$project_dir/packaging/desktop/org.kos.Platform.desktop.in" \
            > "$prefix/share/applications/org.kos.Platform.desktop"
        # KWin matches the canonical /proc/<pid>/exe to desktop Exec. A
        # distro's generic Quickshell entry may have no Exec or declaration.
        local qs_real_exec
        qs_real_exec=$(readlink -f "$qs_bin_now")
        sed "s|@KOS_SHELL_EXEC@|$qs_real_exec|g" \
            "$project_dir/packaging/desktop/org.kos.Shell.desktop.in" \
            > "$prefix/share/applications/org.kos.Shell.desktop"
    fi
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        kbuildsycoca6 --noincremental >/dev/null
    fi
}

remove_user_artifacts() {
    rm -f "$prefix/lib/gtk-3.0/modules/libkos-gtk-window-controls.so" \
        "$prefix/lib/libkos-gtk4-window-controls.so"
    remove_fcitx_panel_artifact
    rm -f "$prefix/share/kos/release.json"
    rm -f "$prefix/libexec/kos-platform" "$prefix/libexec/kos-ai-worker" \
        "$prefix/libexec/kos-data-service" "$prefix/bin/kos-settings" "$prefix/bin/kos-apps" "$prefix/bin/kos-flatpak-worker" "$prefix/bin/kos-app-update-agent"
    rm -f "$prefix/lib/libonnxruntime.so" "$prefix/lib/libonnxruntime.so.1" \
        "$prefix/lib/libonnxruntime.so.1.30.0" \
        "$prefix/lib/libonnxruntime_providers_shared.so"
    rm -f "$prefix/share/kos/platform/kwin/window-bridge.js" \
        "$prefix/share/kos/settings/main.qml" \
        "$config_dir/autostart/kos-app-updates.desktop" \
        "$prefix/share/applications/kos-settings.desktop" \
        "$prefix/share/applications/org.kos.Platform.desktop" \
        "$prefix/share/applications/org.kos.Shell.desktop" \
        "$prefix/share/applications/kos-platform.desktop"
    rm -rf "$prefix/share/kos/settings" "$prefix/share/kos/default-widgets" "$prefix/share/shared/qml" "$prefix/share/shared/Icons"
    rm -rf "$config_dir/quickshell/kos"
}

# org.freedesktop.Notifications goes to whoever claims it first, and the shell
# cannot take the name back afterwards. plasmashell is not a contender while it
# runs KOS's shell package: that package has no panel, so nothing ever
# instantiates its notification applet and it never creates its server. A
# third-party daemon is a contender -- autostarted at login, or activated by a
# notification sent before the shell is up. Report these and nothing else: the
# files are the user's, and disabling them is their call.
warn_notification_claimers() {
    local -a found=()
    local name
    for name in dunst mako swaync fnott; do
        if command -v "$name" >/dev/null 2>&1; then
            found+=("$(command -v "$name") 已安装 / installed")
        fi
    done
    # An activation file for the name starts its daemon on the first
    # notification request (including during login, before the shell is up).
    # KDE ships one for the same name in /usr/share, but its Exec is
    # plasma_waitforname, which serves nothing -- skip it instead of warning
    # every KDE user about a stock file.
    local IFS=:
    local -a data_dirs=("${XDG_DATA_HOME:-$HOME/.local/share}")
    local dir file exec_line
    for dir in ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do
        data_dirs+=("$dir")
    done
    for dir in "${data_dirs[@]}"; do
        for file in "$dir"/dbus-1/services/*.service; do
            [[ -e "$file" ]] || continue
            grep -qs '^Name=org\.freedesktop\.Notifications$' "$file" || continue
            # grep -m1 rather than `sed | head`: under `set -o pipefail` a
            # SIGPIPE from a closed pipe would fail the assignment and abort
            # the whole install over a file it only wanted to read.
            exec_line=$(grep -m1 '^Exec=' "$file" || true)
            exec_line=${exec_line#Exec=}
            if [[ "$exec_line" == *plasma_waitforname* ]]; then
                continue
            fi
            # A leftover file for a daemon that is no longer installed cannot
            # claim anything, so say so instead of alarming the user about it.
            local exec_bin="${exec_line%% *}"
            if [[ "$exec_bin" != /* ]]; then
                exec_bin=$(command -v "$exec_bin" 2>/dev/null || true)
            fi
            local note=""
            if [[ -z "$exec_bin" || ! -x "$exec_bin" ]]; then
                note=" （未安装 / not installed）"
            fi
            found+=("$file → ${exec_line:-?}$note")
        done
    done
    if (( ${#found[@]} == 0 )); then
        return 0
    fi
    printf '\n'
    printf '  ⚠️  检测到第三方通知服务，它可能先占住 org.freedesktop.Notifications：\n'
    printf '     Third-party notification services found; they may claim the name first:\n'
    for name in "${found[@]}"; do
        printf '       %s\n' "$name"
    done
    printf '     被它们先占住的话，KOS 收不到通知，也无法抢回；请停用或卸载\n'
    printf '     If one claims it first, KOS gets no notifications and cannot take it back.\n'
}

# The final, bilingual summary is the last thing `install` prints, so the user
# always sees it as the takeaway — after all build/stage/kwin output above it.
print_install_summary() {
    local shell_config="$config_dir/quickshell/kos"
    printf '\n'
    printf '  ✅ KOS 已安装（未打断当前会话）\n'
    printf '     KOS installed — your running session was left untouched.\n'
    printf '\n'
    printf '  🔄 要生效：注销并重新登录，或重启系统\n'
    printf '     To apply: log out and back in, or reboot.\n'
    printf '\n'
    printf '  ⚡ 不想注销、立即生效：./tools/kosctl start\n'
    printf '     Apply now without logging out: ./tools/kosctl start\n'
    printf '\n'
    printf '  ⚠️  注意：KWin 特效与桌面接管（plasmashell 换 shell）要到下次登录才生效\n'
    printf '     Note: KWin effects and the desktop takeover apply at your next login.\n'
    printf '\n'
    printf '  📦 安装位置：%s\n' "$prefix"
    printf '     (shell 配置：%s)\n' "$shell_config"
    printf '\n'
}
