#pragma once

#include <QGuiApplication>
#include <QQuickWindow>

namespace Kos::App {

// Native glyphs are rasterized into device-pixel bitmaps. A later fractional
// scene translation samples that bitmap with a linear filter, so a one-pixel
// stem splits across two pixels and changes weight. Shift stationary text by
// less than one logical pixel onto the device grid. Scaled or rotated text is
// left alone: a local correction is not a device-pixel shift once the axis
// changes.
void installTextPixelSnap(QGuiApplication &application);
void snapTextToDevicePixels(QQuickWindow *window);

} // namespace Kos::App
