import QtQuick
import Kos.Demo as Demo
import "../../../shared/qml/foundation" as Foundation

Demo.SettingsTextField {
    font.pixelSize: Foundation.AppTheme.px(12)
    implicitHeight: 24 + Foundation.AppTheme.extra(12)
}
