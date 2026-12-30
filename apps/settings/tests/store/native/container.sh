#!/bin/bash
# Only for the disposable CI container. The desktop installer never invokes it.
set -euo pipefail
test -e /.dockerenv
test "$(uname -m)" = "$1"
export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=3 update
apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
    build-essential cmake ninja-build python3 gnupg gpgv util-linux passwd libarchive-dev openssl \
    pkg-config libflatpak-dev libostree-dev qt6-wayland \
    qt6-base-dev qt6-declarative-dev qt6-declarative-dev-tools libqt6svg6 qt6-svg-plugins qt6-qpa-plugins \
    fonts-dejavu-core fonts-noto-cjk qml6-module-qttest qml6-module-qtcore qml6-module-qtqml \
    qml6-module-qtqml-models qml6-module-qtqml-workerscript qml6-module-qtquick \
    qml6-module-qtquick-controls qml6-module-qtquick-dialogs qml6-module-qtquick-effects \
    qml6-module-qtquick-layouts qml6-module-qtquick-shapes qml6-module-qtquick-templates \
    qml6-module-qtquick-window qml6-module-qt5compat-graphicaleffects qml6-module-qt-labs-folderlistmodel
useradd -m storetest
runuser -u storetest -- bash -euo pipefail <<'CHECKS'
cd "$HOME"
export QT_QUICK_BACKEND=software QT_QPA_PLATFORM=offscreen QT_QPA_OFFSCREEN_NO_GLX=1
export QT_QUICK_CONTROLS_STYLE=Basic LANG=C.UTF-8
export NATIVE_TEST_NOEXEC_DIR=/native-noexec
cmake -S /src/apps/settings/tests/store/native -B build -GNinja \
    -DCMAKE_BUILD_TYPE=Release -DQT_QML_NO_CACHEGEN=ON -DLEGACY_TREE=/legacy -DBASELINE_TREE=/baseline
cmake --build build --parallel 3
ctest --test-dir build --output-on-failure --parallel 2
CHECKS
