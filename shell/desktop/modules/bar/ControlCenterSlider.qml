import QtQuick
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../shared/qml/controls" as LiquidControls

// One visual language for every slider inside Control Center. Feature rows
// provide only geometry, value, and behavior; track/thumb styling lives here.
//
// The form belongs to the shell, not to the row: a tonal shell gets the
// Material 3 slider (scheme colours on its own track and handle), a glass shell
// keeps the liquid thumb over the translucent track. Rows never choose.
LiquidControls.LiquidSlider {
    id: root
    height: 30
    materialForm: AppearanceTokens.surface.paintInQml
    reduceMotion: AppearanceConfigService.reduceMotion
    trackHeight: 14
    thumbWidth: 26
    thumbHeight: 22
    chromaticAberration: false
    wobbleEnabled: false

    // macOS contrast model:
    // In dark mode: substantial translucent track, bright solid active progress.
    // In light mode: substantial translucent dark track, solid ink active progress.
    trackColor: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.surfaceContainerHighest,
        AppearanceTokens.isDarkTheme ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.12))
    accentColor: AppearanceTokens.surface.pick(
        AppearanceTokens.colors.primary,
        AppearanceTokens.isDarkTheme ? Qt.rgba(1, 1, 1, 0.96) : Qt.rgba(0, 0, 0, 0.82))
    thumbColor: AppearanceTokens.isDarkTheme
        ? Qt.rgba(1, 1, 1, 0.92)
        : Qt.rgba(1, 1, 1, 0.96)
    thumbBorderColor: AppearanceTokens.isDarkTheme
        ? Qt.rgba(1, 1, 1, 0.55)
        : Qt.rgba(0, 0, 0, 0.20)
}
