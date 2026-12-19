# shellcheck shell=bash
# Configure and compile source artifacts without provisioning or deploying them.

# A clean plugin build and a full build share one configure / ABI decision.
# Keep the version and clean flag local so neither leaks into a later build.
build() {
    local scope=${1:-all} clean=0 abi
    if kwin_plugins_enabled; then
        abi=$(kwin_build_abi)
        # Ninja may still reference the previous libkwin path after an upgrade.
        if [[ "$scope" == plugins ]] || kwin_abi_changed "$abi"; then
            invalidate_build_configuration
            clean=1
        fi
    fi
    configure_build
    if kwin_plugins_enabled; then
        # A fresh configure can select a different SDK from the cached path.
        # Its declaration controls the build stamp and the separate Glass tree.
        abi=$(kwin_build_abi)
        if kwin_abi_changed "$abi"; then
            printf 'KWin plugin API is %s; rebuilding KWin effects for this ABI.\n' "$abi"
            clean=1
        fi
    fi
    if (( clean )); then
        cmake --build "$build_dir" --target clean
    fi

    if [[ "$scope" == plugins ]]; then
        build_kwin_targets
    else
        cmake --build "$build_dir" --parallel "$(kos_build_jobs)"
    fi
    if kwin_plugins_enabled; then
        build_kwin_glass "$clean"
        record_kwin_plugin_api_version "$abi"
    fi
    [[ "$scope" != plugins ]] || return 0

    mkdir -p "$build_dir/bin"
    (
        cd "$project_dir/services/data-service"
        # Use a reachable default mirror while preserving the standard
        # GOPROXY override for CI, downstream packagers, and offline caches.
        # -buildvcs=false matches services/data-service/CMakeLists.txt: Go's
        # VCS stamping shells out to git, which fails on checkouts git refuses
        # to read (dubious ownership, tarball exports) and aborts the build.
        GOPROXY="${GOPROXY:-https://goproxy.cn,direct}" \
            go build -trimpath -buildvcs=false \
                -o "$build_dir/bin/kos-data-service" .
    )
    python3 "$project_dir/tools/release/source-release.py" --root "$project_dir" stamp "$build_dir/release.json"
}
