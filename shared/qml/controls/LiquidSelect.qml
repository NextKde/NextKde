pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "../foundation" as Foundation

// A plain rounded select dropdown, shared by the settings apps. Deliberately
// not a platform-styled ComboBox and not a glass material: a flat rounded
// field whose choices live in a small rounded sheet shared by settings rows.
Item {
    id: root
    property var motionPolicy: LiquidStyle.motionFor(root.materialForm)

    // Width follows the content: left pad + label + gap + glyph + right pad.
    // The floor keeps a placeholder-only field from collapsing.
    implicitWidth: Math.max(72, 13 + label.implicitWidth + 9 + chevron.implicitWidth + 12)
    implicitHeight: 34 + Foundation.AppTheme.extra(13)

    property var model: []
    property string textRole: ""
    property int currentIndex: 0
    property string placeholder: ""
    property string appearanceMode: "system"
    // App accent for the selection highlight; bind it at the call site, like
    // LiquidGlassSwitch. SystemPalette.highlight would follow the desktop
    // colour scheme (often pink) instead of the app's accent.
    property color accentColor: "#0a84ff"
    property color textColor: darkAppearance ? "#f5f5f7" : "#1d1d1f"
    property color mutedTextColor: darkAppearance ? "#98989d" : "#6e6e73"
    property color sheetColor: darkAppearance ? "#262b31" : "#f6f8fb"
    property color outlineColor: darkAppearance ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.12)
    // Material 3 hosts draw the full-radius outlined dropdown; everything
    // else gets the plain rounded field. Follows the application-wide form.
    property bool materialForm: ControlForm.materialForm

    readonly property real fieldRadius: height / 2

    // Fired when the user picks a row. Owners update their persistent state
    // through IPC and write currentIndex back; the visual result is drawn
    // optimistically and rolled back below if that acknowledgement never
    // arrives (same contract as LiquidSegmentedControl).
    signal activated(int index)

    readonly property bool darkAppearance: {
        if (root.appearanceMode === "dark") return true
        if (root.appearanceMode === "light") return false
        // Same dark decision as the rest of the family (LiquidSurface,
        // LiquidTextField, …): the app-wide AppTheme.dark, which also falls
        // back to light when the system palette itself is unusable.
        return Foundation.AppTheme.dark
    }

    property bool _hovered: false
    // §5 Disabled：整体 α .38；hover/按键由 MouseArea（enabled 绑定）与 openMenu 关断。
    opacity: enabled ? 1 : 0.38
    // §4.1 输入框：Hover=边框 α .14，不改填充（液态 rim 的 hover 另行外推记账）。
    readonly property color _fieldBorder: root._hovered
        ? Qt.rgba(root.outlineColor.r, root.outlineColor.g, root.outlineColor.b, 0.14)
        : root.outlineColor
    // Optimistic visual selection, confirmed or rolled back by
    // confirmationTimer once the owner's async write lands (or doesn't).
    property int _visualIndex: 0

    readonly property int safeIndex: clampedIndex(currentIndex)

    function clampedIndex(index) {
        return model.length > 0
            ? Math.max(0, Math.min(model.length - 1, index)) : 0
    }

    function labelAt(index) {
        if (index < 0 || index >= model.length) return ""
        const value = model[index]
        return textRole ? String(value[textRole] || "") : String(value)
    }

    onCurrentIndexChanged: {
        _visualIndex = clampedIndex(currentIndex)
        confirmationTimer.stop()
    }
    onModelChanged: _visualIndex = clampedIndex(currentIndex)
    Component.onCompleted: _visualIndex = safeIndex

    Timer {
        id: confirmationTimer
        interval: 420
        repeat: false
        // Roll the highlight back only if the externally-owned state did not
        // acknowledge this optimistic selection.
        onTriggered: root._visualIndex = root.safeIndex
    }

    function openMenu() {
        if (!enabled || menu.opened) return
        const overlay = Overlay.overlay
        if (!overlay) return
        const origin = root.mapToItem(overlay, 0, 0)
        const openUp = origin.y + root.height + menu.implicitHeight + 5
            > overlay.height - 12
        menu.x = Math.max(12, Math.min(overlay.width - menu.width - 12,
            origin.x + root.width - menu.width)) - origin.x
        menu.y = openUp ? -menu.implicitHeight - 5 : root.height + 5
        menu.open()
    }

    function toggleMenu() {
        if (menu.opened) menu.close()
        else openMenu()
    }

    function select(index) {
        if (index < 0 || index >= model.length) return
        // Draw the result first. The owner may update its persistent state
        // through IPC, but that round trip must not consume the first click.
        _visualIndex = index
        activated(index)
        confirmationTimer.restart()
        menu.close()
    }

    // ── Closed field ─────────────────────────────────────────────────────

    Accessible.role: Accessible.ComboBox
    Accessible.name: placeholder || labelAt(safeIndex)
    Accessible.focusable: enabled
    Accessible.focused: activeFocus
    Accessible.onPressAction: root.toggleMenu()

    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up
                || event.key === Qt.Key_Space
                || event.key === Qt.Key_Enter || event.key === Qt.Key_Return) {
            toggleMenu()
            event.accepted = true
        }
    }

    Rectangle {
        id: field
        anchors.fill: parent
        radius: root.fieldRadius
        // Liquid rim: a gradient-drawn border -- a bright hairline at the top
        // easing down to a faint one, like light catching the upper edge of a
        // glass pill. Tonal (M3) hosts get a solid border instead: both stops
        // share one colour, accent while focused.
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop {
                position: 0
                color: root.materialForm
                    ? (menu.opened ? root.accentColor : root._fieldBorder)
                    : (root.darkAppearance
                       ? Qt.rgba(1, 1, 1, root._hovered || menu.opened ? 0.75 : 0.65)
                       : Qt.rgba(1, 1, 1, 1.0))
            }
            GradientStop {
                position: 1
                color: root.materialForm
                    ? (menu.opened ? root.accentColor : root._fieldBorder)
                    : (root.darkAppearance ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(0, 0, 0, 0.18))
            }
        }

        // Translucent grey fill, one pixel inside the rim, deliberately flat --
        // all the highlight lives on the edge, so the pill's silhouette stays
        // readable. §4.1：hover 不加深填充（只动边框）；menu.opened 深化为弹层开合态。
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: root.fieldRadius - 1
            color: root.darkAppearance
                ? Qt.rgba(1, 1, 1, menu.opened ? 0.12 : 0.06)
                : Qt.rgba(0, 0, 0, menu.opened ? 0.08 : 0.04)
            Behavior on color { ColorAnimation { duration: root.motionPolicy.base.duration; easing.type: root.motionPolicy.enterCurve } }
        }

        // Specular glint parked in the upper-left arc, like the LiquidGlassButton
        // highlight scaled down for the pill. Brightens on hover/open.
        Rectangle {
            anchors.top: parent.top
            anchors.topMargin: parent.height * 0.10
            anchors.left: parent.left
            anchors.leftMargin: parent.width * 0.06
            width: Math.min(parent.width * 0.42, parent.height * 1.6)
            height: parent.height * 0.32
            radius: width / 2
            opacity: root._hovered || menu.opened ? 1.0 : 0.7
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop {
                    position: 0
                    color: Qt.rgba(1, 1, 1, root.darkAppearance ? 0.16 : 0.32)
                }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0.0) }
            }
            Behavior on opacity { NumberAnimation { duration: root.motionPolicy.base.duration; easing.type: root.motionPolicy.enterCurve } }
        }

        Text {
            id: label
            objectName: "select-label"
            x: 13
            width: Math.max(0, chevron.x - x - 9)
            elide: Text.ElideRight
            anchors.verticalCenter: parent.verticalCenter
            text: root.labelAt(root._visualIndex) || root.placeholder
            color: root.labelAt(root._visualIndex).length > 0
                ? root.textColor : root.mutedTextColor
            font.pixelSize: Foundation.AppTheme.px(13)
            font.weight: Font.Medium
        }

        Text {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: "↕"
            color: root.mutedTextColor
            font.pixelSize: 13
        }
    }

    MouseArea {
        id: pointer
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onEntered: root._hovered = true
        onExited: root._hovered = false
        onPressed: root.forceActiveFocus()
        onClicked: root.toggleMenu()
    }

    // §5 Focus：仅一层外环，2px accent、距外缘留白 2（margins -4 扣除描边 2），
    // 圆角 = 基准 +2；accent 无彩/明度越界时回退 focusFallback。
    Rectangle {
        anchors.fill: parent
        anchors.margins: -4
        radius: root.fieldRadius + 2
        border.width: 2
        border.color: LiquidStyle.focusColor(root.accentColor)
        color: "transparent"
        visible: root.activeFocus && root.enabled
    }

    // ── Choice sheet ─────────────────────────────────────────────────────

    Popup {
        id: menu
        objectName: "select-menu"
        width: Math.max(188, root.width + 34)
        implicitHeight: Math.min(360, choices.implicitHeight + 12)
        padding: 6
        modal: false
        focus: true
        // Not CloseOnPressOutside: that closes on the pill press itself, and
        // the pill's click would then toggle straight back open. Outside
        // presses close here; the pill toggles through its own MouseArea.
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        onOpened: scroller.focusCurrent()
        enter: Transition {
            ParallelAnimation {
                // Ordinary feedback follows the shared motion policy.
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: root.motionPolicy.base.duration; easing.type: root.motionPolicy.enterCurve }
                NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: root.motionPolicy.base.duration; easing.type: root.motionPolicy.enterCurve }
            }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; to: 0; duration: root.motionPolicy.instant.duration; easing.type: root.motionPolicy.exitCurve }
        }
        background: Rectangle {
            radius: 12
            color: root.sheetColor
            border.width: 1
            border.color: root.outlineColor
        }
        contentItem: Flickable {
            id: scroller
            clip: true
            contentHeight: choices.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}

            function focusCurrent() {
                const target = choiceRepeater.itemAt(root.safeIndex)
                if (target) target.forceActiveFocus()
            }

            Column {
                id: choices
                Repeater {
                    id: choiceRepeater
                    model: root.model
                    delegate: Item {
                        id: choiceDelegate

                        required property var modelData
                        required property int index
                        width: menu.width - 12
                        height: 28 + Foundation.AppTheme.extra(13)
                        enabled: root.enabled
                        activeFocusOnTab: false

                        Accessible.role: Accessible.MenuItem
                        Accessible.name: root.labelAt(choiceDelegate.index)
                        Accessible.focusable: true
                        Accessible.focused: activeFocus
                        Accessible.onPressAction: root.select(choiceDelegate.index)

                        Keys.onPressed: function(event) {
                            if (event.key === Qt.Key_Down) {
                                const next = choiceRepeater.itemAt(Math.min(root.model.length - 1, choiceDelegate.index + 1))
                                if (next) next.forceActiveFocus()
                            } else if (event.key === Qt.Key_Up) {
                                const prev = choiceRepeater.itemAt(Math.max(0, choiceDelegate.index - 1))
                                if (prev) prev.forceActiveFocus()
                            } else if (event.key === Qt.Key_Home) {
                                const first = choiceRepeater.itemAt(0)
                                if (first) first.forceActiveFocus()
                            } else if (event.key === Qt.Key_End) {
                                const last = choiceRepeater.itemAt(root.model.length - 1)
                                if (last) last.forceActiveFocus()
                            } else if (event.key === Qt.Key_Space
                                       || event.key === Qt.Key_Enter
                                       || event.key === Qt.Key_Return) {
                                root.select(choiceDelegate.index)
                            } else {
                                return
                            }
                            event.accepted = true
                        }

                        // Keep the highlighted row visible while navigating.
                        onActiveFocusChanged: {
                            if (!activeFocus) return
                            const yTop = choiceDelegate.mapToItem(scroller, 0, 0).y
                            if (yTop < 0)
                                scroller.contentY = Math.max(0, scroller.contentY + yTop)
                            else if (yTop + height > scroller.height)
                                scroller.contentY = Math.min(
                                    scroller.contentHeight - scroller.height,
                                    scroller.contentY + yTop + height - scroller.height)
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: choiceDelegate.index === root._visualIndex
                                ? Qt.rgba(root.accentColor.r, root.accentColor.g,
                                          root.accentColor.b, root.darkAppearance ? 0.22 : 0.13)
                                : (hit.containsMouse
                                   ? (root.darkAppearance ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.06))
                                   : "transparent")
                            // Ordinary feedback follows the shared motion policy.
                            Behavior on color { ColorAnimation { duration: root.motionPolicy.base.duration; easing.type: root.motionPolicy.enterCurve } }
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            objectName: "select-option-" + choiceDelegate.index
                            text: root.labelAt(choiceDelegate.index)
                            color: choiceDelegate.index === root._visualIndex
                                ? root.accentColor : root.textColor
                            font.pixelSize: Foundation.AppTheme.px(13)
                            font.weight: choiceDelegate.index === root._visualIndex
                                ? Font.DemiBold : Font.Normal
                        }
                        VectorIcon {
                            anchors.right: parent.right
                            anchors.rightMargin: 13
                            anchors.verticalCenter: parent.verticalCenter
                            visible: choiceDelegate.index === root._visualIndex
                            name: "check"
                            color: root.accentColor
                            size: 13
                        }
                        MouseArea {
                            id: hit
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.select(parent.index)
                        }
                    }
                }
            }
        }
    }
}
