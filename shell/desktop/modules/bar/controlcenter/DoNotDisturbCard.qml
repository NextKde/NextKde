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
        width: 36; height: 36; radius: 18
        anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
        color: dndCard.active
            ? ThemeService.tileActiveFill
            : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.05))
        opacity: dndPointer.containsMouse && !dndPointer.pressed ? 1.0 : 0.92
        Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.base.duration; easing.type: AppearanceTokens.motion.enterCurve } }

        BundledIcon {
            anchors.centerIn: parent
            width: 20; height: 20
            name: "controlCenter.doNotDisturb"
            color: dndCard.active ? ThemeService.tileActiveGlyph : ThemeService.tileGlyph
        }
    }
    GlassText {
        anchors { left: dndDisc.right; leftMargin: 10; right: parent.right; rightMargin: 10; top: parent.top; topMargin: 9 }
        text: I18n.tr("Do Not Disturb")
        elide: Text.ElideRight
        color: ThemeService.foregroundColor
        font { pixelSize: 13; weight: Font.Bold; family: AppearanceTokens.typography.textFamily }
    }
    GlassText {
        anchors { left: dndDisc.right; leftMargin: 10; right: parent.right; rightMargin: 10; bottom: parent.bottom; bottomMargin: 8 }
        elide: Text.ElideRight
        text: dndCard.active ? I18n.tr("On") : I18n.tr("Off")
        color: dndCard.active ? ThemeService.tileActiveGlyph : ThemeService.foregroundColor
        opacity: dndCard.active ? 0.92 : 0.65
        font { pixelSize: 11; weight: Font.Medium; family: AppearanceTokens.typography.textFamily }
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
