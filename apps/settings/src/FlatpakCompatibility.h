#pragma once

#include <QVariantMap>

namespace FlatpakCompatibility {
// Run only in an isolated kos-flatpak-worker child process.
int probeBundleCleanup();
QVariantMap checkBundleCleanup();
}
