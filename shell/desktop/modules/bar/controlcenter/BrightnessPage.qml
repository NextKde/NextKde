import QtQuick
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../../shared/qml/i18n"

Item {
    id: brightnessSubmenuView
    objectName: "control-center-brightnesspage"
    required property var service
    signal settingsRequested(string module)
    ListView {
        id: brightnessDisplayList
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            leftMargin: 14
            rightMargin: 14
            bottomMargin: 46
        }
        spacing: 4
        clip: true
        model: brightnessSubmenuView.service.brightnessDisplays

        delegate: Item {
                id: displayBrightnessRow
                required property var modelData
                required property int index
                width: brightnessDisplayList.width
                height: 82
                property real preview: Number(modelData.percent || 0)
                function showConfirmed() {
                    preview = Qt.binding(() => Number(displayBrightnessRow.modelData.percent || 0))
                }
                // Nothing else changes the row when the display refuses.
                Connections {
                    target: brightnessSubmenuView.service
                    function onBrightnessChangeInProgressChanged() {
                        if (!brightnessSubmenuView.service.brightnessChangeInProgress)
                            displayBrightnessRow.showConfirmed()
                    }
                }

                GlassText {
                    anchors { left: parent.left; right: displayBrightnessPercent.left; top: parent.top; rightMargin: 8 }
                    text: modelData.label || modelData.id || I18n.tr("Display")
                    elide: Text.ElideRight
                    color: AppearanceTokens.content.glassInk()
                    font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold; family: AppearanceTokens.typography.textFamily }
                }
                GlassText {
                    id: displayBrightnessPercent
                    anchors { right: parent.right; top: parent.top }
                    text: Math.round(displayBrightnessRow.preview) + "%"
                    color: AppearanceTokens.content.glassInk()
                    font { pixelSize: AppearanceTokens.typography.px(10); family: AppearanceTokens.typography.textFamily }
                }
                GlassText {
                    anchors { left: parent.left; top: parent.top; topMargin: 20 }
                    text: modelData.isInternal
                        ? I18n.tr("Built-in display") : I18n.tr("External display")
                    color: AppearanceTokens.content.glassInk()
                    font { pixelSize: AppearanceTokens.typography.px(9); family: AppearanceTokens.typography.textFamily }
                }
                ControlCenterSlider {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 3 }
                    value: displayBrightnessRow.preview / 100
                    enabled: !brightnessSubmenuView.service.brightnessChangeInProgress
                    onPreviewChanged: function(v) {
                        displayBrightnessRow.preview = Math.round(v * 100)
                    }
                    onCanceled: displayBrightnessRow.showConfirmed()
                    onCommitRequested: function(v) {
                        brightnessSubmenuView.service.setDisplayBrightness(
                            displayBrightnessRow.modelData.id, Math.round(v * 100))
                    }
                }
        }
    }

    GlassText {
        anchors.centerIn: parent
        visible: brightnessSubmenuView.service.brightnessDisplays.length === 0
        text: I18n.tr("No brightness-adjustable displays found")
        color: AppearanceTokens.content.glassInk()
        font { pixelSize: AppearanceTokens.typography.px(11); family: AppearanceTokens.typography.textFamily }
    }

    SubmenuSettingsFooter {
        id: brightnessFooter
        text: I18n.tr("Display settings…")
        iconName: "brightness.settings"
        onClicked: brightnessSubmenuView.settingsRequested("kcm_kscreen")
    }
}
