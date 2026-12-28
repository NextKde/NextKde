import QtQuick
import QtQuick.Controls
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import "../../../../shared/qml/i18n"

// Do Not Disturb as a labelled toggle. It used to be an unlabelled moon among
// the quick-action squares, next to Night Light's sun -- easy to switch on by
// accident and hard to recognise as the reason banners stopped appearing.
ControlCenterCard {
    id: dndCard
    objectName: "control-center-donotdisturbcard"
    required property var service
    readonly property bool active: dndCard.service.doNotDisturbEnabled
    ControlCenterSelection {
        pointer: dndPointer
        cornerRadius: dndCard.cardRadius
        selected: dndCard.active
    }
    Rectangle {
        id: dndDisc
        width: 34; height: 34; radius: 17
        anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter }
        color: dndCard.active
            ? ThemeService.tileActiveFill
            : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.05))
        opacity: dndPointer.containsMouse && !dndPointer.pressed ? 1.0 : 0.92
        Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }

        BundledIcon {
            anchors.centerIn: parent
            width: 18; height: 18
            name: "controlCenter.doNotDisturb"
            color: dndCard.active ? ThemeService.tileActiveGlyph : ThemeService.tileGlyph
        }
    }
    GlassText {
        anchors { left: dndDisc.right; leftMargin: 8; right: parent.right; rightMargin: 8; top: parent.top; topMargin: 8 }
        text: I18n.tr("Do Not Disturb")
        elide: Text.ElideRight
        // A little smaller before anything is cut off.
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: 9
        color: ThemeService.foregroundColor
        font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
    }
    GlassText {
        anchors { left: dndDisc.right; leftMargin: 8; right: parent.right; rightMargin: 8; bottom: parent.bottom; bottomMargin: 7 }
        elide: Text.ElideRight
        text: dndCard.active ? I18n.tr("On") : I18n.tr("Off")
        color: dndCard.active ? ThemeService.tileActiveGlyph : ThemeService.foregroundColor
        opacity: dndCard.active ? 0.9 : 0.5
        font { pixelSize: AppearanceTokens.typography.px(11); family: AppearanceTokens.typography.textFamily }
    }
    ToolTip.visible: dndPointer.containsMouse
    ToolTip.delay: 500
    ToolTip.text: I18n.tr("Silences banners and sounds; new notifications still go to the list")
    Accessible.name: I18n.tr("Do Not Disturb")
    Accessible.description: dndCard.active ? I18n.tr("On") : I18n.tr("Off")
    Accessible.role: Accessible.CheckBox
    Accessible.checkable: true
    Accessible.checked: dndCard.active
    Accessible.onPressAction: dndCard.service.toggleDoNotDisturb()
    MouseArea {
        id: dndPointer
        objectName: "dndPointer"
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: dndCard.service.toggleDoNotDisturb()
    }
}
