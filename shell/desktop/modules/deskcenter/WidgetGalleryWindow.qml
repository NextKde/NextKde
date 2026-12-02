import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Wayland
import qs.desktop.modules.common
import "../../../shared/qml/i18n"

// Independent Overlay-layer surface for the widget gallery panel and the
// desktop edit toolbar. Pulled out of DeskCenterWindow (WlrLayer.Bottom) so
// both can float above the Dock and the desktop's own icons/widgets instead
// of sharing their stacking plane. DeskCenterWindow still owns the desktop
// grid, drop-preview highlighting and placement logic; every cross-window
// interaction (open state, edit session, catalog, add requests, geometry)
// goes through WidgetGalleryService instead of a shared item tree, since
// mapToGlobal is unreliable for layer-shell surfaces on Wayland (see
// DockIcon.qml).
//
// The gallery and the edit session are separate states: closing the gallery
// with × keeps this window mapped so the toolbar can stay above the scaled
// desktop, and Add Widgets reopens the very same gallery instance with its
// search, category and scroll position intact.
PanelWindow {
    id: root

    WlrLayershell.namespace: "quickshell-widgetgallery"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors { top: true; left: true; right: true; bottom: true }
    implicitWidth: screen?.width ?? 1920
    implicitHeight: screen?.height ?? 1080

    // Set by the instantiator (DeskCenter.qml): whether this screen should
    // currently host the gallery/edit toolbar (output availability +
    // active-screen restriction). The window's actual `visible` also stays
    // mapped while the open/close animations finish.
    property bool shouldShow: false

    // Gallery open animation. The window itself outlives it during editing,
    // so this only drives the panel's slide/fade and its input region.
    property real openProgress: WidgetGalleryService.open ? 1 : 0
    Behavior on openProgress {
        NumberAnimation { duration: 260; easing.type: Easing.OutCubic }
    }
    // Toolbar fade for entering/leaving the edit session.
    property real editProgress: WidgetGalleryService.editSessionActive ? 1 : 0
    Behavior on editProgress {
        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
    }

    visible: root.shouldShow || root.openProgress > 0.001
        || root.editProgress > 0.001

    readonly property real fullWidth: Math.max(1, WidgetGalleryService.galleryWidth)
    readonly property real fullHeight: Math.max(1, WidgetGalleryService.galleryHeight)
    readonly property real toolbarGap: 8
    // Actual laid-out toolbar height (it wraps on very narrow outputs); the
    // desktop canvas geometry reads the published value so the toolbar never
    // overlaps the scaled desktop once the gallery is closed.
    readonly property real toolbarHeight: Math.max(44, toolbarFlow.implicitHeight + 12)
    // Space reserved for the toolbar above the gallery. It collapses to zero
    // when the gallery is opened from the Dock without an edit session.
    readonly property real toolbarSpace: root.editProgress
        * (root.toolbarHeight + root.toolbarGap)
    readonly property real galleryAreaY: WidgetGalleryService.galleryY
        + root.toolbarSpace
    readonly property real galleryAreaHeight: Math.max(1,
        root.fullHeight - root.toolbarSpace)
    readonly property real targetWidth: WidgetGalleryService.minimized
        ? Math.min(root.fullWidth, 420) : root.fullWidth
    readonly property real targetHeight: WidgetGalleryService.minimized
        ? 56 : root.galleryAreaHeight
    readonly property real targetX: WidgetGalleryService.galleryX
        + (root.fullWidth - root.targetWidth) / 2
    readonly property real targetY: WidgetGalleryService.minimized
        ? root.galleryAreaY + root.galleryAreaHeight - root.targetHeight
        : root.galleryAreaY

    function _applyRequestedCategory() {
        const category = String(WidgetGalleryService.requestedCategory || "")
        if (category.length === 0)
            return
        gallery.selectedCategory = category
        WidgetGalleryService.requestedCategory = ""
    }

    // Input is restricted to the currently interactive toolbar and gallery
    // rects. The gallery's region disappears the instant it is closed (while
    // its fade-out still runs) so clicks pass through to the desktop below.
    mask: root.visible ? windowInputRegion : emptyInputRegion
    Region { id: toolbarInputRegion; item: editToolbar }
    Region { id: galleryInputRegion; item: gallery }
    Region {
        id: windowInputRegion
        regions: {
            const result = []
            if (root.editProgress > 0.001)
                result.push(toolbarInputRegion)
            if (WidgetGalleryService.open)
                result.push(galleryInputRegion)
            return result
        }
    }
    Region { id: emptyInputRegion }

    // The toolbar floats in the gallery's left column, directly above the
    // scaled desktop. Its rounded glass matches the gallery panel.
    Rectangle {
        id: editToolbar
        objectName: "widget-edit-toolbar"
        x: WidgetGalleryService.galleryX
        y: WidgetGalleryService.galleryY
        width: Math.max(1, root.fullWidth)
        height: root.toolbarHeight
        radius: Math.min(
            AppearanceTokens.surface.pick(AppearanceTokens.shape.extraLarge, 28),
            height / 2)
        color: "transparent"
        visible: root.editProgress > 0.001
        opacity: root.editProgress
        readonly property var blurRegion: toolbarGlass.blurRegion || null

        Keys.onEscapePressed: function(event) {
            WidgetGalleryService.handleEscape()
            event.accepted = true
        }

        LiquidGlassPanel {
            id: toolbarGlass
            objectName: "widget-edit-toolbar-glass"
            anchors.fill: parent
            blurAnchor: editToolbar
            radius: editToolbar.radius
            cornerExponent: 2.35
            blurSigma: tonal ? -1
                : Math.max(6, 18 * AppearanceConfigService.effectiveLauncherBlur)
            materialDepth: 1
            tonalOpacity: AppearanceTokens.isMaterial ? 0.90 : -1
            tonalColorOverride: AppearanceTokens.isMaterial
                ? (AppearanceTokens.isDarkTheme
                    ? AppearanceTokens.colors.background
                    : AppearanceTokens.colors.surfaceContainerHighest)
                : "transparent"
            baseColor: Qt.rgba(0, 0, 0, 0.22)
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: "transparent"
            scrimOpacity: 1
        }

        Flow {
            id: toolbarFlow
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 6
            }
            spacing: 6

            Controls.Button {
                id: addWidgetsButton
                objectName: "widget-edit-add-button"
                height: 32
                width: Math.max(112, implicitWidth)
                activeFocusOnTab: true
                hoverEnabled: true
                text: I18n.tr("Add Widgets")
                Accessible.name: text
                contentItem: Text {
                    text: addWidgetsButton.text
                    textFormat: Text.PlainText
                    color: "white"
                    font { pixelSize: 12; weight: Font.DemiBold }
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }
                background: Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: height / 2
                    color: addWidgetsButton.down ? Qt.rgba(1, 1, 1, 0.22)
                        : (addWidgetsButton.hovered ? Qt.rgba(1, 1, 1, 0.14)
                            : (addWidgetsButton.activeFocus
                                ? Qt.rgba(0.0, 0.48, 1.0, 0.55) : Qt.rgba(0.32, 0.32, 0.35, 0.72)))
                    border.width: addWidgetsButton.activeFocus ? 2 : 1
                    border.color: addWidgetsButton.activeFocus
                        ? "#007aff" : Qt.rgba(1, 1, 1, 0.14)
                }
                onClicked: {
                    if (WidgetGalleryService.open) {
                        if (WidgetGalleryService.minimized) {
                            WidgetGalleryService.setMinimized(false)
                            // The sidebar only becomes visible next frame;
                            // focus the search once it can take focus.
                            Qt.callLater(function() { gallery.focusSearch() })
                        } else {
                            gallery.focusSearch()
                        }
                    } else {
                        WidgetGalleryService.show(WidgetGalleryService.triggerScreen)
                    }
                }
            }

            // Flexible spacer: pushes Exit Edit Mode to the right edge when
            // both labels fit on one line, and collapses to zero so Flow can
            // wrap on very narrow outputs.
            Item {
                id: toolbarSpacer
                width: Math.max(0, toolbarFlow.width - addWidgetsButton.width
                    - exitEditButton.width - toolbarFlow.spacing * 2)
                height: 1
            }

            Controls.Button {
                id: exitEditButton
                objectName: "widget-edit-exit-button"
                height: 32
                width: Math.max(120, implicitWidth)
                activeFocusOnTab: true
                hoverEnabled: true
                text: I18n.tr("Exit Edit Mode")
                Accessible.name: text
                contentItem: Text {
                    text: exitEditButton.text
                    textFormat: Text.PlainText
                    color: "white"
                    font { pixelSize: 12; weight: Font.DemiBold }
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }
                background: Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: height / 2
                    color: exitEditButton.down ? Qt.rgba(1, 1, 1, 0.22)
                        : (exitEditButton.hovered ? Qt.rgba(1, 1, 1, 0.14)
                            : (exitEditButton.activeFocus
                                ? Qt.rgba(0.0, 0.48, 1.0, 0.55) : Qt.rgba(0.32, 0.32, 0.35, 0.72)))
                    border.width: exitEditButton.activeFocus ? 2 : 1
                    border.color: exitEditButton.activeFocus
                        ? "#007aff" : Qt.rgba(1, 1, 1, 0.14)
                }
                onClicked: WidgetGalleryService.requestEditExit()
            }
        }
    }

    WidgetGallery {
        id: gallery
        objectName: "widget-gallery-panel"
        property real baseY: root.targetY
        x: root.targetX - (1 - root.openProgress) * 24
        // The panel floats just inside the left edge, so it slides in from
        // outside that edge (KDE's Add Widgets feel) rather than rising from
        // the Dock.
        y: gallery.baseY
        opacity: root.openProgress
        width: root.targetWidth
        height: root.targetHeight
        Behavior on x { enabled: root.visible && root.openProgress > 0.95; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on baseY { enabled: root.visible && root.openProgress > 0.95; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on width { enabled: root.visible && root.openProgress > 0.95; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: root.visible && root.openProgress > 0.95; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        visible: root.openProgress > 0.001
        minimized: WidgetGalleryService.minimized
        placementEnabled: true
        catalog: WidgetGalleryService.catalog
        invalidPackages: WidgetGalleryService.invalidPackages
        trippedPackages: WidgetGalleryService.trippedPackages
        missingInstances: WidgetGalleryService.missingInstances
        loading: WidgetGalleryService.loading
        feedback: WidgetGalleryService.feedback
        onVisibleChanged: if (visible) {
            root._applyRequestedCategory()
            begin()
        }
        onCloseRequested: WidgetGalleryService.hide()
        onMinimizeToggled: WidgetGalleryService.toggleMinimized()
        onOpenPluginStoreRequested: {
            WidgetGalleryService.openPluginStore()
            // Outside an edit session the gallery must get out of Settings'
            // way immediately; while editing, the external-application
            // activation watcher in DeskCenterWindow ends the session (and
            // closes the gallery) once Settings actually takes the
            // foreground.
            if (!WidgetGalleryService.editSessionActive)
                WidgetGalleryService.hide()
        }
        onAddRequested: (entry, size) => WidgetGalleryService.addRequested(entry, size)
        onReEnableRequested: packageId => WidgetGalleryService.reEnableRequested(packageId)
        onRemoveRetiredInstanceRequested: instanceId => WidgetGalleryService.removeRetiredInstanceRequested(instanceId)
    }

    Connections {
        target: WidgetGalleryService
        function onRequestedCategoryChanged() { root._applyRequestedCategory() }
        function onOpenChanged() {
            // The × closed the gallery but editing continues: hand keyboard
            // focus to Add Widgets so Tab/Enter and Escape keep working.
            if (!WidgetGalleryService.open && WidgetGalleryService.editSessionActive)
                Qt.callLater(function() { addWidgetsButton.forceActiveFocus() })
        }
    }

    // Publish the laid-out toolbar height for DeskCenterWindow's canvas
    // geometry. Gated to the active screen, the only one that hosts editing.
    Binding {
        target: WidgetGalleryService
        property: "toolbarHeight"
        value: root.toolbarHeight
        when: root.screen?.name === ScreenLifecycle.activeScreen?.name
    }
    // Escape precedence state shared with DeskCenterWindow. Published while
    // this screen hosts the panel; the service only consults it while the
    // gallery is open.
    Binding {
        target: WidgetGalleryService
        property: "gallerySearchText"
        value: gallery.searchText
        when: root.shouldShow
    }
    Binding {
        target: WidgetGalleryService
        property: "galleryMenuOpen"
        value: gallery.categoryMenuOpen
        when: root.shouldShow
    }

    // Combine toolbar and gallery blur regions; either can be absent while
    // the other is visible.
    readonly property var liveBlurRegions: {
        const result = []
        if (root.editProgress > 0.01 && editToolbar.blurRegion)
            result.push(editToolbar.blurRegion)
        if (root.openProgress > 0.01 && gallery.blurRegion)
            result.push(gallery.blurRegion)
        return result
    }
    Region { id: overlayBlurRegion; regions: root.liveBlurRegions }

    // Legacy transport for compositors without the v8 declaration. Matches
    // AppLauncherWindow's own BackgroundEffect publishing policy.
    BackgroundEffect.blurRegion: (AppearanceTokens.surface.usesKwinBlur && root.visible
        && root.liveBlurRegions.length > 0)
        ? overlayBlurRegion
        : null
}
