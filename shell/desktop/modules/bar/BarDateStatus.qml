import Quickshell
import QtQuick
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock

// The host chooses the drop targets and commits the preview on release.
Item {
    id: root

    property bool movable: false
    readonly property real timeWidth: timeText.implicitWidth
    readonly property real dragCenter: pointer.dragCenter
    readonly property bool dragging: Number.isFinite(dragCenter)
    signal dropped()

    // Keep the preferred size independent of elision on a crowded Bar.
    implicitWidth: timeText.implicitWidth + content.spacing + dateText.implicitWidth
    implicitHeight: content.implicitHeight

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    MouseArea {
        id: pointer
        anchors.centerIn: parent
        width: parent.width
        height: root.parent.height
        enabled: root.movable
        acceptedButtons: Qt.LeftButton
        hoverEnabled: true
        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.ArrowCursor
        property real pressX: 0
        property real startCenter: 0
        property real dragCenter: NaN

        onPressed: mouse => {
            mouse.accepted = (mouse.modifiers & Qt.AltModifier) !== 0
            if (!mouse.accepted)
                return
            pressX = mapToItem(root.parent, mouse.x, mouse.y).x
            startCenter = root.x + width / 2
        }
        onPositionChanged: mouse => {
            if (!pressed)
                return
            // Measure in the fixed Bar as the clock moves under the grab.
            const dx = mapToItem(root.parent, mouse.x, mouse.y).x - pressX
            if (root.dragging || Math.abs(dx) >= Qt.styleHints.startDragDistance)
                dragCenter = startCenter + dx
        }
        onReleased: mouse => {
            if (root.dragging && mouse.y >= 0 && mouse.y < height)
                root.dropped()
            dragCenter = NaN
        }
        onCanceled: dragCenter = NaN
    }

    StatusTooltip {
        anchorItem: root
        shown: pointer.containsMouse && !pointer.pressed
        primaryText: I18n.tr("Alt-drag to move the clock")
        secondaryText: root.width < root.implicitWidth ? dateText.text : ""
    }

    Row {
        id: content
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        GlassText {
            id: timeText
            width: Math.min(implicitWidth, root.width)
            elide: Text.ElideRight
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDateTime(clock.date, "h:mm")
            // With the mac-style ground on, the clock takes the strip's own
            // ink and the readability edge goes away with it.
            color: ThemeService.barInk
            outlineEnabled: !AppearanceTokens.bar.macStyle
            renderType: Text.NativeRendering
            font {
                family: AppearanceTokens.typography.displayFamily
                pixelSize: AppearanceTokens.typography.px(14)
                weight: Font.Medium
            }
        }

        GlassText {
            id: dateText
            width: Math.max(0, root.width - timeText.width - content.spacing)
            elide: Text.ElideRight
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.fmt(clock.date, I18n.tr("dddd, MMMM d"))
            color: ThemeService.barInk
            outlineEnabled: !AppearanceTokens.bar.macStyle
            renderType: Text.NativeRendering
            font {
                family: AppearanceTokens.typography.displayFamily
                pixelSize: AppearanceTokens.typography.px(14)
                weight: Font.Medium
            }
        }
    }
}
