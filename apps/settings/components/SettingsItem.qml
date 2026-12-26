import QtQuick
import Kos.Demo as Demo
import "../../../shared/qml/foundation" as Foundation

// Keep Demo's wrapping, stacking, separators and height calculation.
Demo.SettingsItem {
    titleFont.pixelSize: Foundation.AppTheme.px(12)
    descriptionFont.pixelSize: Foundation.AppTheme.px(10)
    minimumLabelWidth: 120 + 8 * Foundation.AppTheme.extra(12)
}
