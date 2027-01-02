#!/bin/bash
# Run the window-farewell functional test in an isolated nested KWin.
#
#   BUILD=/tmp/kos-farewell-build   standalone effect build (cmake -S kwin/window-farewell ...)
#   DAEMON=/tmp/kos-platform-build/kos-platform   optional-but-checked platform daemon target
#   MODE=virtual (default) headless virtual output: deterministic frame pacing
#   MODE=window           nested compositor as a window in the live session (integration smoke)
#
# The daemon binary is built with:
#   cmake -S platform -B /tmp/kos-platform-build -G Ninja -DBUILD_TESTING=OFF
#   ninja -C /tmp/kos-platform-build kos-platform
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
STAGE="${STAGE:-/tmp/kos-farewell-stage}"
BUILD="${BUILD:-/tmp/kos-farewell-build}"
DAEMON="${DAEMON:-/tmp/kos-platform-build/kos-platform}"
MODE="${MODE:-virtual}"
if [[ ! -f "$BUILD/kos_farewell.so" ]]; then
    echo "missing $BUILD/kos_farewell.so; build it with:" >&2
    echo "  cmake -S $(dirname "$HERE") -B $BUILD -G Ninja && ninja -C $BUILD" >&2
    exit 2
fi
if [[ ! -x "$DAEMON" ]]; then
    echo "missing platform daemon $DAEMON; build it with:" >&2
    echo "  cmake -S platform -B /tmp/kos-platform-build -G Ninja -DBUILD_TESTING=OFF" >&2
    echo "  ninja -C /tmp/kos-platform-build kos-platform" >&2
    exit 2
fi

rm -rf "$STAGE"
mkdir -p "$STAGE"/{config,runtime,state,data,cache,plugins/kwin/effects/plugins}
chmod 700 "$STAGE/runtime"
cp "$BUILD/kos_farewell.so" "$STAGE/plugins/kwin/effects/plugins/"
cat > "$STAGE/config/kwinrc" <<'KRC'
[Plugins]
kos_farewellEnabled=true
KRC

# The nested compositor is a client of the live session. Its XDG_RUNTIME_DIR is
# the staging dir (private socket/config), so the outer display is addressed by
# its absolute path.
OUTER_RUNTIME="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
OUTER_DISPLAY="${WAYLAND_DISPLAY:-}"
if [[ -z "$OUTER_DISPLAY" && -S "$OUTER_RUNTIME/wayland-0" ]]; then
    OUTER_DISPLAY="$OUTER_RUNTIME/wayland-0"
elif [[ -n "$OUTER_DISPLAY" && "$OUTER_DISPLAY" != /* ]]; then
    OUTER_DISPLAY="$OUTER_RUNTIME/$OUTER_DISPLAY"
fi

BACKEND=(--width 1280 --height 800)
INNER_WAYLAND=""
if [[ "$MODE" == window ]]; then
    if [[ -z "$OUTER_DISPLAY" ]]; then
        echo "MODE=window needs a Wayland session; none detected" >&2
        exit 2
    fi
    BACKEND+=(--wayland-display "$OUTER_DISPLAY")
    INNER_WAYLAND="$OUTER_DISPLAY"
else
    BACKEND+=(--virtual --output-count 1)
fi

env -u DISPLAY -u WAYLAND_DISPLAY -u QT_QPA_PLATFORM \
    XDG_RUNTIME_DIR="$STAGE/runtime" \
    XDG_CONFIG_HOME="$STAGE/config" \
    XDG_DATA_HOME="$STAGE/data" \
    XDG_STATE_HOME="$STAGE/state" \
    XDG_CACHE_HOME="$STAGE/cache" \
    QT_PLUGIN_PATH="$STAGE/plugins:/usr/lib/x86_64-linux-gnu/qt6/plugins" \
    QT_FORCE_STDERR_LOGGING=1 \
    WAYLAND_DISPLAY="$INNER_WAYLAND" \
    KOS_KWIN_LOG="$STAGE/kwin.log" \
    KOS_PLATFORM_DAEMON="$DAEMON" \
    dbus-run-session -- kwin_wayland \
        "${BACKEND[@]}" \
        --socket kos-farewell-nested \
        --no-lockscreen --no-global-shortcuts --no-kactivities \
        --exit-with-session "$HERE/session.sh" \
        > "$STAGE/kwin.log" 2>&1
STATUS=$?
echo "KWIN_EXIT_CODE=$STATUS"
echo "--- crash markers ---"
grep -nE "Segmentation fault|SIGSEGV|ASSERT|Fatal|crash|KCrash|Aborted|terminate called" "$STAGE/kwin.log" || echo "(none)"
echo "--- kwin log tail ---"
tail -20 "$STAGE/kwin.log"
exit $STATUS
