#!/usr/bin/env bash
# The weather on the lock screen: shown while the desktop keeps LockFeed.qml
# current, gone otherwise. Works on a copy of the theme, because the tests
# rewrite that file.
#
# Usage: ./run.sh <qmltestrunner>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cp -R "$here/../../contents/lockscreen" "$work/lockscreen"
cp -R "$work/lockscreen" "$work/shipped"
cp "$here/tst_weather.qml" "$work/"
QML_XHR_ALLOW_FILE_WRITE=1 "$1" -input "$work/tst_weather.qml"
