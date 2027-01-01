import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../../shared/qml/i18n"
import qs.desktop.modules.platform
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.bar
import "../../../Kos/Ui"
import "InputMethodLabel.mjs" as InputMethodLabel

Item {
    id: root

    property bool dockHosted: false
    property string dockEdge: "bottom"
    property bool verticalDock: false
    property real iconSize: 18

    readonly property string displayLabel: InputMethodLabel.displayLabel(
        InputMethodService.imLabel, InputMethodService.imName, I18n.language)

    rotation: verticalDock ? -90 : 0
    implicitWidth: Math.max(24, badgeText.implicitWidth + 10)
    implicitHeight: 24
    width: implicitWidth
    height: implicitHeight

    readonly property real cellExtraWidth: Math.max(0, implicitWidth - 24)
    readonly property var targetScreen: root.QsWindow?.window?.screen ?? ScreenLifecycle.activeScreen

    property bool menuOpen: false
    // An entry with a menu of its own, such as the schemas of Rime, makes Fcitx
    // send that menu. Its entries then take the place of the main ones.
    property var submenu: []
    Timer {
        id: submenuRequest
        interval: PlatformClient.requestTimeoutMs ?? 30000
    }

    Connections {
        target: PlatformClient
        function onTransportChanged(connected) {
            if (!connected)
                root.menuOpen = false
        }
    }

    readonly property bool showFallback: root.submenu.length === 0
        && (!InputMethodService.properties || InputMethodService.properties.length <= 1)

    Connections {
        target: InputMethodService
        function onMenuReceived(items) {
            if (!root.menuOpen || !submenuRequest.running)
                return
            submenuRequest.stop()
            root.submenu = InputMethodService.copyList(items)
        }
    }

    QtObject {
        id: menuCoordinatorAdapter
        property bool visible: root.menuOpen
        property bool dismissOnGlobalPointerPress: true
        property int globalDismissGraceMs: 150
        function hide() {
            root.menuOpen = false
        }
    }

    onMenuOpenChanged: {
        submenuRequest.stop()
        root.submenu = []
        if (root.menuOpen) {
            ContextMenuCoordinator.open(menuCoordinatorAdapter)
        } else {
            ContextMenuCoordinator.release(menuCoordinatorAdapter)
        }
    }

    Connections {
        target: WindowService
        function onActiveWindowIdChanged() {
            if (root.menuOpen)
                root.menuOpen = false
        }
    }

    Connections {
        target: ContextMenuCoordinator
        function onActiveMenuChanged() {
            if (ContextMenuCoordinator.activeMenu
                    && ContextMenuCoordinator.activeMenu !== menuCoordinatorAdapter
                    && root.menuOpen) {
                root.menuOpen = false
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.menuOpen
        onActivated: root.menuOpen = false
    }

    // Full-screen transparent dismissal catcher on Overlay layer for clicks outside popup
    Variants {
        model: ScreenLifecycle.usableScreens
        delegate: Component {
            PanelWindow {
                id: dismissalCatcher
                required property var modelData
                screen: modelData
                visible: ScreenLifecycle.outputAvailable && modelData !== null && root.menuOpen
                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell-im-status-backdrop"
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.ArrowCursor
                    onPressed: root.menuOpen = false
                }
            }
        }
    }

    SelectionHighlight {
        objectName: "inputmethod-status-selection-highlight"
        anchors.fill: parent
        cornerRadius: 8
        enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
        hovered: hoverArea.containsMouse || hoverArea.activeFocus
        pressed: hoverArea.pressed
        selected: root.menuOpen
        dark: AppearanceTokens.isDarkTheme
        fillStrength: 0.85
    }

    Rectangle {
        anchors.fill: parent
        radius: 8
        visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
            && (hoverArea.containsMouse || root.menuOpen)
        color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.08)
    }

    // Status glyph / Chinese-English badge
    Item {
        anchors.centerIn: parent
        width: badgeText.implicitWidth
        height: root.iconSize

        Text {
            id: badgeText
            anchors.centerIn: parent
            text: root.displayLabel
            renderType: Text.NativeRendering
            font.pixelSize: AppearanceTokens.typography.px(13)
            font.bold: true
            font.family: "Noto Sans CJK SC, sans-serif"
            color: ThemeService.barInk
            style: (AppearanceTokens.isDarkTheme && !AppearanceTokens.bar.macStyle)
                ? Text.Raised : Text.Normal
            styleColor: Qt.rgba(0, 0, 0, 0.40)
            scale: hoverArea.pressed ? 0.90 : hoverArea.containsMouse ? 1.05 : 1
            Behavior on scale {
                NumberAnimation { duration: AppearanceTokens.motion.fastDuration; easing.type: AppearanceTokens.motion.enterCurve }
            }
        }
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor

        onClicked: (mouse) => {
            if (mouse.button === Qt.RightButton) {
                root.menuOpen = !root.menuOpen;
            } else {
                root.menuOpen = false;
                InputMethodService.toggleInputMethod();
            }
        }
    }

    StatusTooltip {
        anchorItem: root
        shown: hoverArea.containsMouse && !root.menuOpen
        dockHosted: root.dockHosted
        dockEdge: root.dockEdge
        primaryText: (InputMethodService.imName || I18n.tr("Input Method")) + " (" + root.displayLabel + ")"
        secondaryText: I18n.tr("Left-click to switch modes, right-click to open the menu")
        minimumWidth: 120
    }

    // Liquid Glass Context Menu Popup
    AnimatedPopupWindow {
        id: menuPopup
        property Item anchorItem: root
        requestedOpen: root.menuOpen
        grabFocus: true
        implicitWidth: Math.max(200, Math.min(480, menuColumn.widestEntry
            + menuColumn.anchors.leftMargin + menuColumn.anchors.rightMargin))
        implicitHeight: menuColumn.implicitHeight + 20
        color: "transparent"
        contentItem.scale: 1

        PopupAnchorBinding { popupAnchor: menuPopup.anchor; sourceItem: root }
        anchor {
            edges: !root.dockHosted ? Edges.Bottom
                : root.dockEdge === "left" ? Edges.Right
                : root.dockEdge === "right" ? Edges.Left : Edges.Top
            gravity: !root.dockHosted ? Edges.Bottom
                : root.dockEdge === "left" ? Edges.Right
                : root.dockEdge === "right" ? Edges.Left : Edges.Top
            adjustment: PopupAdjustment.Slide
            margins.top: root.dockHosted && root.dockEdge === "bottom" ? -6 : 0
            margins.bottom: root.dockHosted ? 0 : -6
        }

        onClosed: root.menuOpen = false

        BackgroundEffect.blurRegion: menuPopup.visible && menuPopup.revealProgress > 0
            && AppearanceTokens.surface.usesKwinBlur ? menuGlass.blurRegion : null

        KosCardShadow {
            cardWidth: menuGlass.width
            cardHeight: menuGlass.height
            cornerRadius: menuGlass.radius
            cornerExponent: menuGlass.cornerExponent
            x: menuGlass.x - margin
            y: menuGlass.y - margin
            offsetX: 0
            offsetY: 6
            softness: 24
            opacity: AppearanceTokens.isDarkTheme ? 0.45 : 0.22
        }

        LiquidGlassPanel {
            id: menuGlass
            anchors.fill: parent
            radius: 12
            cornerExponent: AppearanceTokens.shape.cornerExponent
            blurOverrideEnabled: true
            blurStrength: AppearanceConfigService.globalBlurStrength
            scrimEnabled: true
            scrimLevel: "readable"
            material: "thick"
            baseColor: ThemeService.isDark
                ? Qt.rgba(0.08, 0.09, 0.12, 0.50)
                : Qt.rgba(0.95, 0.95, 0.98, 0.70)
            ambientPrimary: WallpaperColorSource.primary
            ambientSecondary: WallpaperColorSource.secondary
            ambientStrength: 0.35 * AppearanceTokens.glass.ambientMultiplier

            Rectangle {
                anchors.fill: parent
                radius: menuGlass.radius
                color: ThemeService.isDark ? Qt.rgba(0, 0, 0, 0.22) : Qt.rgba(1, 1, 1, 0.28)
            }

            Column {
                id: menuColumn
                anchors.top: parent.top
                anchors.topMargin: 10
                anchors.left: parent.left
                anchors.leftMargin: 8
                anchors.right: parent.right
                anchors.rightMargin: 8
                spacing: 4
                // The entries fill the column, so its own implicit width says nothing.
                readonly property real widestEntry: {
                    let widest = 0;
                    for (let i = 0; i < children.length; ++i)
                        widest = Math.max(widest, children[i].implicitWidth);
                    return Math.ceil(widest);
                }

                // Header
                Item {
                    width: parent.width
                    implicitWidth: headerText.implicitWidth + 12
                    height: 24
                    GlassText {
                        id: headerText
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        width: parent.width - 12
                        elide: Text.ElideRight
                        text: InputMethodService.imName || I18n.tr("Input Method")
                        font.pixelSize: AppearanceTokens.typography.px(12)
                        font.weight: Font.DemiBold
                        opacity: 0.70
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: AppearanceTokens.isDarkTheme ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08)
                }

                // Dynamic Rime Properties list from Fcitx5 Kimpanel
                Repeater {
                    model: {
                        if (root.submenu.length > 0)
                            return root.submenu;
                        const all = InputMethodService.properties;
                        if (!Array.isArray(all)) return [];
                        return all.filter(p => p && p.id !== "/Fcitx/im" && (p.label || p.shortText));
                    }

                    delegate: MenuItemDelegate {
                        readonly property var prop: modelData
                        text: prop.text || (prop.label ? (prop.label + (prop.shortText ? " (" + prop.shortText + ")" : "")) : prop.shortText)
                        iconName: prop.icon || "system-run"
                        onTriggered: {
                            // ExecMenu carries no request id. Allow one outstanding submenu.
                            const propertyId = prop.id;
                            if (prop.isMenu) {
                                if (submenuRequest.running)
                                    return;
                                submenuRequest.start();
                            } else {
                                root.menuOpen = false;
                            }
                            InputMethodService.triggerProperty(propertyId);
                        }
                    }
                }

                // If no dynamic properties loaded yet, show core Rime fallback actions
                MenuItemDelegate {
                    visible: root.showFallback
                    text: I18n.tr("Redeploy (Rime)")
                    iconName: "system-run"
                    onTriggered: {
                        root.menuOpen = false;
                        InputMethodService.triggerProperty("/Fcitx/fcitx-rime-deploy");
                    }
                }

                MenuItemDelegate {
                    visible: root.showFallback
                    text: I18n.tr("Toggle Simplified/Traditional Chinese")
                    iconName: "character-set"
                    onTriggered: {
                        root.menuOpen = false;
                        InputMethodService.triggerProperty("/Fcitx/chttrans");
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: AppearanceTokens.isDarkTheme ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08)
                }

                MenuItemDelegate {
                    text: I18n.tr("Input Method Settings...")
                    iconName: "configure"
                    onTriggered: {
                        root.menuOpen = false;
                        InputMethodService.configure();
                    }
                }

                MenuItemDelegate {
                    text: I18n.tr("Reload Input Method Configuration")
                    iconName: "view-refresh"
                    onTriggered: {
                        root.menuOpen = false;
                        InputMethodService.reloadConfig();
                    }
                }
            }
        }
    }

    component MenuItemDelegate: Item {
        id: mi
        property string text: ""
        property string iconName: ""
        signal triggered()

        width: parent ? parent.width : 160
        implicitWidth: visible ? miText.implicitWidth + 16 : 0
        height: visible ? 28 : 0
        implicitHeight: visible ? 28 : 0

        Rectangle {
            anchors.fill: parent
            radius: 6
            color: miMouse.containsMouse
                ? (AppearanceTokens.isDarkTheme ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.06))
                : "transparent"
        }

        GlassText {
            id: miText
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 8
            width: parent.width - 16
            elide: Text.ElideRight
            text: mi.text
            font.pixelSize: AppearanceTokens.typography.px(13)
        }

        MouseArea {
            id: miMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: mi.triggered()
        }
    }
}
