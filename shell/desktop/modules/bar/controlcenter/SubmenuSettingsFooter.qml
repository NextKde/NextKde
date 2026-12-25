import QtQuick
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock

// Shared footer action row for Control Center submenu pages (Wi-Fi, Bluetooth,
// Display Brightness, Sound). Keeps the selection highlight inset inside the
// card's rounded bottom corners so it never protrudes past the glass rim or
// collides with the divider above.
Item {
    id: root

    property string text: ""
    property string iconName: ""
    signal clicked()

    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    height: 44

    Rectangle {
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 12; rightMargin: 12 }
        height: 1
        color: AppearanceTokens.surface.pick(
            AppearanceTokens.colors.surfaceContainerHigh,
            ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.06))
    }

    Rectangle {
        id: footerButton
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            leftMargin: 8
            rightMargin: 8
            topMargin: 5
            bottomMargin: 7
        }
        radius: 14
        color: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
            && footerMouse.containsMouse
            ? AppearanceTokens.surface.pick(
                AppearanceTokens.colors.surfaceContainerHigh,
                ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.06))
            : "transparent"
        Behavior on color {
            ColorAnimation {
                duration: AppearanceTokens.motion.instant.duration
                easing.type: AppearanceTokens.motion.enterCurve
            }
        }

        GlassText {
            anchors { left: parent.left; leftMargin: 8; right: trailingIcon.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            text: root.text
            elide: Text.ElideRight
            color: AppearanceTokens.content.glassInk()
            font { pixelSize: AppearanceTokens.typography.px(11); weight: Font.DemiBold; family: AppearanceTokens.typography.textFamily }
        }

        BundledIcon {
            id: trailingIcon
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            name: root.iconName
            color: AppearanceTokens.content.glassInk()
            size: 13
        }

        ControlCenterSelection {
            pointer: footerMouse
            cornerRadius: footerButton.radius
        }

        MouseArea {
            id: footerMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.clicked()
        }
    }
}
