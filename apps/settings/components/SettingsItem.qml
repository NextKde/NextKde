import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Kos.Demo as Demo
import "../../../shared/qml/foundation" as Foundation

// Keep Demo's wrapping, stacking, separators and height calculation.
Demo.SettingsItem {
    titleFont.pixelSize: Foundation.AppTheme.px(12)
    descriptionFont.pixelSize: Foundation.AppTheme.px(10)
    minimumLabelWidth: 120 + 8 * Foundation.AppTheme.extra(12)

    // Keep the row stable while typing. Only the translated hint sets its preferred width.
    component HintField: Demo.LiquidTextField {
        id: field
        implicitWidth: Math.max(180, Math.ceil(hint.implicitWidth) + leftPadding + rightPadding)
        implicitHeight: 24
        Layout.minimumWidth: 80
        Layout.fillWidth: true

        Text {
            id: hint
            visible: false
            text: field.placeholderText
            textFormat: Text.PlainText
            font: field.font
            renderType: field.renderType
        }
        ToolTip.visible: hovered && !text.length && hint.implicitWidth > width - leftPadding - rightPadding
        ToolTip.text: placeholderText
    }
}
