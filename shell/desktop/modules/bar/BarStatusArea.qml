import QtQuick
import Quickshell
import qs.desktop.modules.common

// Reusable system-status cluster. Popup panels stay anchored to the same
// visual items whether this component lives in BarWindow or inside Dock.
Item {
    id: root

    implicitWidth: statusArea.implicitWidth
    implicitHeight: 24
    width: implicitWidth
    height: implicitHeight
    property bool dockHosted: false
    property bool handlesGlobalShortcut: true
    readonly property var hostScreen: QsWindow.window?.screen ?? null
    readonly property string outputName: hostScreen?.name || ""
    property string dockEdge: "bottom"
    readonly property bool contextualEditingAvailable: !dockHosted
    readonly property bool verticalDock: dockHosted && dockEdge !== "bottom"
    // DockContainer uses this stable, single-row maximum for its width solver.
    // The visible tray may then fold to two rows without feeding a discrete
    // row-count change back into the Dock height calculation.
    readonly property real layoutMaximumWidth: cpuSlot.width
        + systemTray.singleRowImplicitWidth
        + (cpuSlot.visible ? statusArea.spacing : 0)

    // The shell-owned cells, paired with the component that renders each one.
    // One table feeds both the rendered components and their reorder keys, so a
    // hidden cell can never desynchronise the two lists. Reading the persisted
    // hidden set here is what makes the Settings switch take effect live.
    readonly property var trailingCells: [
        { key: "network", component: networkQuickControl },
        { key: "battery", component: batteryQuickControl },
        { key: "settings", component: settingsQuickControl },
        { key: "controlcenter", component: controlCenterQuickControl }
    ]
    readonly property var visibleTrailingCells: trailingCells.filter(
        entry => !AppearanceConfigService.isStatusCellHidden(entry.key))

    property bool controlCenterLoaded: false
    property bool _controlCenterTogglePending: false
    readonly property var controlCenter: controlCenterLoader.item
    readonly property bool controlCenterOpen: controlCenter?.isOpen ?? false
    readonly property bool anyPanelOpen: (networkPanel?.requestedOpen ?? false)
        || (bluetoothPanel?.requestedOpen ?? false) || root.controlCenterOpen

    // Report panel visibility into the service singleton so its fast refresh
    // only runs while a panel is actually showing the data. A count (not a
    // flag) keeps multiple BarStatusArea instances — standalone Bar plus
    // Dock host, or several outputs — from releasing each other's panels.
    property bool _panelOpenRegistered: false
    onAnyPanelOpenChanged: {
        if (anyPanelOpen === _panelOpenRegistered)
            return
        _panelOpenRegistered = anyPanelOpen
        ControlCenterService.notePanelOpen(anyPanelOpen)
    }
    Component.onDestruction: {
        ControlCenterService.unregisterPopupHost(root)
        if (_panelOpenRegistered)
            ControlCenterService.notePanelOpen(false)
    }

    function toggleControlCenter(anchorItem) {
        controlCenterUnloadTimer.stop()
        if (controlCenterOpen || _controlCenterTogglePending) {
            closeControlCenter()
            return
        }
        _controlCenterTogglePending = true
        controlCenterLoaded = true
        Qt.callLater(function() {
            if (_controlCenterTogglePending && controlCenterLoaded && controlCenter
                    && !controlCenter.isOpen) {
                _controlCenterTogglePending = false
                controlCenter.toggle(anchorItem || root)
            } else {
                _controlCenterTogglePending = false
            }
        })
    }

    function toggleControlCenterFromShortcut() {
        bluetoothPanel.close()
        if (!root.controlCenterOpen)
            networkPanel.close()
        root.toggleControlCenter(root.controlCenterAnchor() || root)
    }

    function controlCenterState() {
        const position = controlCenter?.visible
            ? controlCenter.contentItem.mapToGlobal(0, 0) : Qt.point(0, 0)
        return { outputName: root.outputName, host: dockHosted ? "dock" : "bar",
            eligible: handlesGlobalShortcut, loaded: controlCenterLoaded,
            queued: _controlCenterTogglePending, open: controlCenterOpen,
            visible: controlCenter?.visible ?? false,
            targetOutput: controlCenter?.targetScreen?.name || "",
            actualOutput: controlCenter?.screen?.name || "",
            x: position.x, y: position.y,
            width: controlCenter?.width || 0, height: controlCenter?.height || 0,
            lastCloseReason: controlCenter?.lastCloseReason || "" }
    }

    Component.onCompleted: ControlCenterService.registerPopupHost(root)

    function closeControlCenter() {
        _controlCenterTogglePending = false
        if (controlCenter)
            controlCenter.close()
        if (controlCenterLoaded)
            controlCenterUnloadTimer.restart()
    }

    // Both panels anchor by cell key, never by rendered index: hiding a cell
    // shifts the indices of everything after it, so an index-based lookup would
    // anchor the WiFi popup to the battery glyph once network was hidden.
    // A hidden cell yields null, and every caller already handles an absent
    // anchor by falling back to a fixed position.
    function networkStatusAnchor() {
        return systemTray.trailingItemForKey("network")?.control ?? null
    }

    function controlCenterAnchor() {
        return systemTray.trailingItemForKey("controlcenter")?.control ?? null
    }

    Component {
        id: networkQuickControl
        Item {
            readonly property alias control: networkStatus
            // The transfer-rate readout lives inside the network cell, left of
            // the Wi-Fi glyph, so native tray icons never come between them.
            // Exposing the overflow lets the grid widen this one cell (single
            // row only); the integrated Dock keeps its cell uniform because
            // the readout hides there per the cpuSlot visibility rule.
            readonly property real cellExtraWidth: networkTraffic.visible
                ? networkTraffic.implicitWidth + networkCell.spacing : 0
            Row {
                id: networkCell
                anchors.centerIn: parent
                spacing: 6
                NetworkStatus {
                    id: networkStatus
                    anchors.verticalCenter: parent.verticalCenter
                    // The Wi-Fi glyph is a thin arc fan and the battery glyph is
                    // a flat capsule; both read visually smaller than the filled
                    // control-center mark at the same nominal box size, so they
                    // get a bit more room within the shared tray slot.
                    iconSize: systemTray.iconSize + 3
                    dockHosted: root.dockHosted
                    dockEdge: root.dockEdge
                    verticalDock: root.verticalDock
                    sharedPanelOpen: networkPanel.requestedOpen
                        || bluetoothPanel.requestedOpen || root.controlCenterOpen
                    onPanelToggleRequested: {
                        bluetoothPanel.close()
                        if (!networkPanel.requestedOpen)
                            root.closeControlCenter()
                        networkPanel.toggle(networkStatus)
                    }
                }
                NetworkTraffic {
                    id: networkTraffic
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !root.dockHosted && NetworkService.available
                        && NetworkService.deviceState === "connected"
                    onPanelToggleRequested: networkStatus.panelToggleRequested()
                }
            }
        }
    }

    Component {
        id: batteryQuickControl
        Item {
            Battery {
                anchors.centerIn: parent
                iconSize: systemTray.iconSize + 3
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                verticalDock: root.verticalDock
            }
        }
    }

    Component {
        id: settingsQuickControl
        Item {
            SettingsButton {
                anchors.centerIn: parent
                iconSize: systemTray.iconSize
                dockHosted: root.dockHosted
                verticalDock: root.verticalDock
            }
        }
    }

    Component {
        id: controlCenterQuickControl
        Item {
            readonly property alias control: controlCenterToggle
            ControlCenterToggle {
                id: controlCenterToggle
                anchors.centerIn: parent
                iconSize: systemTray.iconSize
                panelOpen: root.controlCenterOpen
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                verticalDock: root.verticalDock
                onPanelToggleRequested: {
                    bluetoothPanel.close()
                    if (!root.controlCenterOpen)
                        networkPanel.close()
                    root.toggleControlCenter(controlCenterToggle)
                }
            }
        }
    }

    Timer {
        id: controlCenterUnloadTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!root.controlCenterOpen)
                root.controlCenterLoaded = false
        }
    }

    Row {
        id: statusArea
        anchors.centerIn: parent
        spacing: 10

        Item {
            id: cpuSlot
            // In integrated mode the permanent Dock carousel temperature page
            // is the single compact entry. The standalone top Bar keeps this
            // summary and both views still consume MetricsService.
            visible: !root.dockHosted
            width: visible ? cpuTemperature.implicitWidth : 0
            height: root.height
            CpuTemperature {
                id: cpuTemperature
                anchors.centerIn: parent
                dockHosted: root.dockHosted
            }
        }
        Item {
            id: traySlot
            width: systemTray.implicitWidth
            height: root.height
            SysTray {
                id: systemTray
                anchors.centerIn: parent
                iconSize: 18
                visualYOffset: 0
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                verticalDock: root.verticalDock
                availableHeight: root.height
                trailingComponents: root.visibleTrailingCells.map(entry => entry.component)
                trailingKeys: root.visibleTrailingCells.map(entry => entry.key)
            }
        }
    }

    TapHandler {
        acceptedButtons: Qt.RightButton
        gesturePolicy: TapHandler.ReleaseWithinBounds
        enabled: root.contextualEditingAvailable
        onTapped: statusAreaEditor.openFor(root)
    }

    StatusAreaEditor {
        id: statusAreaEditor
    }

    NetworkPanel {
        id: networkPanel
        dockHosted: root.dockHosted
        dockEdge: root.dockEdge
    }
    BluetoothPanel {
        id: bluetoothPanel
        dockHosted: root.dockHosted
        dockEdge: root.dockEdge
    }
    Loader {
        id: controlCenterLoader
        active: root.controlCenterLoaded
        sourceComponent: Component {
            ControlCenterPanel {
                hostScreen: root.hostScreen
                dockHosted: root.dockHosted
                dockEdge: root.dockEdge
                onWifiNetworkSelected: function(network) {
                    networkPanel.showNetworkDialog(network)
                    controlCenterUnloadTimer.restart()
                }
            }
        }
    }

}
