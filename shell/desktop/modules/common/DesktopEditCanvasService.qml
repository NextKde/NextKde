pragma Singleton

import QtQuick

// DesktopEditCanvasService — cross-window transform for the edit-mode desktop
// canvas.
//
// Entering widget editing zooms the desktop into the free area beside the
// floating left-side widget gallery. The desktop content lives in
// DeskCenterWindow, but the wallpaper is a separate surface
// (SpatialWallpaperWindow) that must
// apply the exact same transform or the canvas splits in two. DeskCenterWindow
// owns the zoom math and publishes its *animated* transform here; the
// wallpaper window of the same output reads it back and paints the wallpaper
// into the same rect. At rest the values are the identity transform.
QtObject {
    // Output whose desktop is zoomed; other outputs keep the resting desktop.
    property string screenName: ""
    property real scale: 1
    property real x: 0
    property real y: 0
}
