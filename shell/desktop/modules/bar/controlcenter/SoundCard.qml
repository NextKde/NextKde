import QtQuick
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../../shared/qml/i18n"

ControlCenterCard {
    id: slotCard7
    objectName: "control-center-soundcard"
    required property var service
    property real volumePreview: 0
    signal pageRequested(string page)
    signal volumePreviewRequested(real value)
    signal draggingVolumeRequested(bool value)
    ControlCenterSelection {
        pointer: soundPagePointer
        cornerRadius: slotCard7.cardRadius
        hovered: soundPagePointer.containsMouse || volumeSlider._hovered
        pressed: soundPagePointer.pressed || volumeSlider._pressed
    }
    Row {
        anchors { left: parent.left; top: parent.top; leftMargin: 15; topMargin: 10 }
        spacing: 4
        GlassText {
            text: I18n.tr("Sound")
            color: ThemeService.foregroundColor
            font { pixelSize: 13; weight: Font.Bold; family: AppearanceTokens.typography.textFamily }
        }
    }
    GlassText {
        anchors { right: parent.right; top: parent.top; rightMargin: 34; topMargin: 11 }
        text: Math.round(slotCard7.volumePreview) + "%"
        color: ThemeService.foregroundColor
        opacity: 0.72
        font { pixelSize: 11; weight: Font.DemiBold; family: AppearanceTokens.typography.textFamily }
    }
    BundledIcon {
        anchors { right: parent.right; top: parent.top; rightMargin: 13; topMargin: 9 }
        name: "audio.details"
        color: ThemeService.foregroundColor
        size: 16
    }
    MouseArea {
        id: soundPagePointer
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 32
        cursorShape: Qt.PointingHandCursor
        hoverEnabled: true
        onClicked: slotCard7.pageRequested("sound")
    }
    ShellVolumeIcon {
        id: volumeGlyph
        anchors { left: parent.left; leftMargin: 13; verticalCenter: volumeSlider.verticalCenter }
        width: 20
        height: 17

        readonly property int volumeLevel: Math.round(slotCard7.volumePreview)
        readonly property bool isMuted: slotCard7.service.audioMuted
        readonly property color ink: AppearanceTokens.content.glassInk()

        level: volumeLevel / 100
        muted: isMuted
        color: ink
    }
    ControlCenterSlider {
        id: volumeSlider
        objectName: "volumeSlider"
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 38; rightMargin: 16; bottomMargin: 9 }
        value: slotCard7.volumePreview / 100
        onPreviewChanged: function(v) {
            const pct = Math.round(v * 100)
            slotCard7.draggingVolumeRequested(true)
            slotCard7.volumePreviewRequested(pct)
            if (typeof slotCard7.service.previewVolume === "function")
                slotCard7.service.previewVolume(pct)
        }
        onCanceled: {
            slotCard7.draggingVolumeRequested(false)
            slotCard7.volumePreviewRequested(slotCard7.service.volumePercent)
        }
        onCommitRequested: function(v) {
            slotCard7.draggingVolumeRequested(false)
            const pct = Math.round(v * 100)
            if (pct > 0 && slotCard7.service.audioMuted)
                slotCard7.service.setMuted(false)
            slotCard7.service.setVolume(pct)
        }
    }
}
