#pragma once

#include <KDecoration3/DecorationShadow>
#include <QMetaType>
#include <memory>

Q_DECLARE_METATYPE(std::shared_ptr<KDecoration3::DecorationShadow>)

namespace KOS::WindowAppearance
{
// Resolved logical radii, in KWin order (TL, TR, BR, BL). The bridge owns
// policy; the decoration consumes the result without loading another config.
inline constexpr char DecorationControlsProperty[] = "_kos_native_decoration_controls";
inline constexpr char DecorationBridgePaintedControlsProperty[] = "_kos_bridge_painted_decoration_controls";
inline constexpr char DecorationRadiiProperty[] = "_kos_window_appearance_radii";
inline constexpr char DecorationShadowProperty[] = "_kos_window_appearance_shadow";
// QVariantList of opaque QColor samples across the client's top edge.
// Missing/empty means the decoration must fall back to the window palette.
inline constexpr char DecorationContentColorsProperty[] = "_kos_titlebar_content_colors";
inline constexpr char DecorationAppearanceSupportedProperty[] = "_kos_window_appearance_supported";
}
