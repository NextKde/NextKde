import QtQuick
import "../../../shared/qml/foundation" as Foundation
import Quickshell
import Quickshell.Wayland
import "../../../shared/qml/i18n"
import qs.desktop.modules.bar
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.platform
import "../../../Kos/Ui"

// Wi-Fi picker and credentials dialog. NetworkService delegates connection
// and saved-profile changes to the resident platform service.
AnimatedPopupWindow {
    id: panel

    property Item anchorItem: null
    property bool dockHosted: false
    property string dockEdge: "bottom"
    property var selectedNetwork: null
    property string requestedUsername: ""
    property string requestedPassword: ""
    property string requestedAnonymousIdentity: ""
    // These labels are presentation-safe; NetworkService maps them to the
    // exact NetworkManager EAP/inner-auth setting pair it supports.
    property string selectedEnterpriseEap: "peap"
    property bool showAnonymousIdentity: false
    // A saved normal Wi-Fi profile is distinct from an empty password. Keep
    // that distinction visible so users know reconnect will use a secret
    // stored by NetworkManager instead of assuming it was forgotten.
    property bool useSavedCredentials: false
    property bool confirmForgetNetwork: false
    property string dialogError: ""
    property bool awaitingConnection: false
    property bool awaitingForget: false
    readonly property bool canConfirm: networkDialogOverlay.requestedOpen && !!selectedNetwork
        && !confirmForgetNetwork && !NetworkService.wifiForgetInProgress && !NetworkService.wifiConnectInProgress
        && NetworkService.wifiAvailable && NetworkService.wifiEnabled && !NetworkService.wifiDisconnectInProgress
    implicitWidth: 310 + 15 * AppearanceTokens.typography.extra(12)
    implicitHeight: 365
    color: "transparent"
    grabFocus: true
    motionOrigin: !dockHosted ? Item.Top
        : dockEdge === "left" ? Item.Left
        : dockEdge === "right" ? Item.Right : Item.Bottom
    PopupAnchorBinding { popupAnchor: panel.anchor; sourceItem: panel.anchorItem }

    anchor {
        edges: !panel.dockHosted ? Edges.Bottom
            : panel.dockEdge === "left" ? Edges.Right
            : panel.dockEdge === "right" ? Edges.Left : Edges.Top
        gravity: !panel.dockHosted ? Edges.Bottom
            : panel.dockEdge === "left" ? Edges.Right
            : panel.dockEdge === "right" ? Edges.Left : Edges.Top
        margins.top: panel.dockHosted
            && panel.dockEdge === "bottom" ? -8 : 0
        margins.bottom: panel.dockHosted ? 0 : -8
        margins.left: panel.dockHosted
            && panel.dockEdge === "right" ? -8 : 0
        margins.right: panel.dockHosted
            && panel.dockEdge === "left" ? -8 : 0
    }

    readonly property var targetScreen: ScreenLifecycle.activeScreen

    // Real liquid glass: a compositor blur region on the panel surface, so
    // windows behind the Wi-Fi list are visible through the glass (QML-only
    // surfaces cannot sample the compositor buffer). The panel owns that region
    // together with its radius and exponent (kos-surface-shape-v1), so the
    // region decides which background pixels are captured and the effect draws
    // the exact outline from the shape — no separate hand-written region.
    readonly property int blurRadius: Math.max(1, Math.min(19, Math.floor(310 / 2)))
    BackgroundEffect.blurRegion: (panel.visible && panel.revealProgress > 0
        && (AppearanceConfigService.effectiveBarBlur > 0.005
            || AppearanceConfigService.effectiveBarLiquid > 0.005))
        ? panelSurface.blurRegion : null

    function toggle(item) {
        anchorItem = item
        if (requestedOpen) {
            close()
        } else {
            open(item)
        }
    }

    function open(item) {
        closeNetworkDialog()
        anchorItem = item
        show()
        // Refresh first so wifiDeviceName is populated before the scan runs;
        // without it the scan request carries no ifname on a cold open.
        NetworkService.refresh()
        NetworkService.refreshWifiNetworks()
    }

    // The network list can contain a focused credentials sheet. Clear that
    // transient state whenever another top-bar panel takes its place.
    function close() {
        closeNetworkDialog()
        hide()
    }

    // The compositor can dismiss the picker during handoff to the modal.
    onClosed: {
        if (panel.requestedOpen)
            panel.hide()
    }

    Connections {
        target: ScreenLifecycle
        function onOutputAvailableChanged() {
            if (!ScreenLifecycle.outputAvailable)
                panel.close()
        }
    }

    // ── Outside-press and focus-loss dismissal ───────────────────────
    // The popup grab ends with a press on another application, but a press on one
    // of the Shell's own surfaces leaves it alone. An explicit full-screen
    // transparent catcher covers the desktop and the Bar while the list is open.
    PanelWindow {
        id: dismissalCatcher
        screen: panel.targetScreen
        visible: ScreenLifecycle.outputAvailable && panel.targetScreen !== null
            && panel.requestedOpen && !networkDialogOverlay.requestedOpen
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "quickshell-networkpanel-backdrop"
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
            onPressed: panel.close()
        }
    }

    Connections {
        target: WindowService
        function onActiveWindowIdChanged() {
            if (networkDialogOverlay.requestedOpen)
                return
            if (panel.requestedOpen)
                panel.close()
        }
    }

    Connections {
        target: ContextMenuCoordinator
        function onActiveMenuChanged() {
            if (ContextMenuCoordinator.activeMenu
                    && !networkDialogOverlay.requestedOpen
                    && panel.requestedOpen)
                panel.close()
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: panel.requestedOpen
        onActivated: panel.close()
    }

    function openWirelessSettings() {
        close()
        // KDE's NetworkManager KCM remains the full settings surface for
        // profiles, proxies and VPNs; the platform service owns launching it.
        PlatformClient.request("settings.open", { module: "kcm_networkmanagement" },
            function(response) {
                if (!response?.ok)
                    console.warn("[Network] settings unavailable: "
                        + (response?.error?.message || "platform unavailable"))
            })
    }

    function showNetworkDialog(network) {
        resetNetworkDialog()
        selectedNetwork = NetworkService.wifiSelection(network)
        useSavedCredentials = Boolean(selectedNetwork.savedProfileUuid && !selectedNetwork.enterprise)
        if (panel.requestedOpen)
            panel.hide()
        networkDialogOverlay.open()
        passwordFocusTimer.restart()
    }

    function closeNetworkDialog() {
        passwordFocusTimer.stop()
        awaitingConnection = false
        awaitingForget = false
        networkDialogOverlay.close()
        requestedPassword = ""
        passwordInput.clear()
        if (!networkDialogOverlay.visible)
            resetNetworkDialog()
    }

    function resetNetworkDialog() {
        awaitingConnection = false
        awaitingForget = false
        selectedNetwork = null
        requestedUsername = ""
        requestedPassword = ""
        requestedAnonymousIdentity = ""
        selectedEnterpriseEap = "peap"
        showAnonymousIdentity = false
        useSavedCredentials = false
        confirmForgetNetwork = false
        dialogError = ""
        usernameInput.clear()
        passwordInput.clear()
        anonymousIdentityInput.clear()
    }

    function confirmConnection() {
        if (!canConfirm)
            return
        if (selectedNetwork.active) {
            closeNetworkDialog()
            return
        }
        const row = selectedNetwork
        if (row.enterprise && !requestedUsername.length) {
            dialogError = "Enter a username"
            usernameInput.forceActiveFocus()
            return
        }
        if (row.needsPassword && !useSavedCredentials && !requestedPassword.length) {
            dialogError = "Enter the Wi‑Fi password"
            passwordInput.forceActiveFocus()
            return
        }
        dialogError = ""
        awaitingConnection = true
        const finish = function(error) {
            if (!panel.awaitingConnection || panel.selectedNetwork !== row)
                return
            panel.awaitingConnection = false
            if (!error)
                panel.closeNetworkDialog()
            else {
                panel.dialogError = error
                if (passwordInput.visible)
                    passwordInput.forceActiveFocus()
            }
        }
        const started = row.enterprise
            ? NetworkService.connectEnterpriseWifi(row, requestedUsername, requestedPassword,
                selectedEnterpriseEap, requestedAnonymousIdentity, finish)
            : NetworkService.connectWifi(row.ssid, requestedPassword, row.savedProfileUuid || "", row, finish)
        if (!started)
            finish("Network changed. Select it again")
    }

    LiquidGlassPanel {
        id: panelSurface
        anchors.fill: parent
        radius: panel.blurRadius
        cornerExponent: AppearanceTokens.shape.cornerExponent
        baseColor: ThemeService.backgroundColor
        surfaceOpacity: 1.0
        ambientPrimary: WallpaperColorSource.primary
        ambientSecondary: WallpaperColorSource.secondary
        ambientStrength: 0.35 * AppearanceTokens.glass.ambientMultiplier
        material: "thick"
        adaptiveDarkScrim: true
            // The bar popups all carry the control-center card's scrim
            // posture. Without it these three were the only bar surfaces whose
            // glass never darkened over a bright backdrop, so their white labels
            // sat on raw glass while every neighbouring panel was scrimmed --
            // the two tones were visibly different side by side.
            scrimEnabled: AppearanceTokens.surface.usesBackdrop
            scrimLevel: AppearanceTokens.bar.popupScrimLevel
    }

    Rectangle {
        id: networkListCard
        anchors.fill: parent
        radius: 19
        // Transparent so the compositor blur region (BackgroundEffect on
        // this panel) shows through - real liquid glass with windows
        // visible behind it. A subtle tint + border keep text readable.
        color: Qt.rgba(1, 1, 1, 0.08)
        border.width: 1
        border.color: Qt.rgba(0.74, 0.95, 1, 0.28)

        Item {
            id: wiredRow

            // NetworkService.wired: null while no cable is plugged in.
            readonly property var connection: NetworkService.wired
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
            readonly property bool connected: wiredRow.connection?.deviceState === "connected"

            visible: wiredRow.connection !== null
            height: Math.max(46, wiredText.implicitHeight + 10)
            Accessible.role: Accessible.StaticText
            Accessible.name: wiredName.text + ", " + (wiredRow.connected ? I18n.tr("Connected") + ", " : "") + wiredDetails.text

            BundledIcon {
                objectName: "wired-connected"
                visible: wiredRow.connected
                anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                name: "network.connected"
                color: panelSurface.foregroundColor
                size: 19
            }
            BundledIcon {
                anchors { left: parent.left; leftMargin: 36; verticalCenter: parent.verticalCenter }
                name: "network.ethernet"
                color: panelSurface.foregroundColor
                size: 16
            }
            Column {
                id: wiredText
                anchors {
                    left: parent.left; leftMargin: 64
                    right: parent.right; rightMargin: 12
                    verticalCenter: parent.verticalCenter
                }
                spacing: 1

                GlassText {
                    id: wiredName
                    objectName: "wired-name"
                    width: parent.width
                    text: wiredRow.connection?.connectionName || I18n.tr("Wired network")
                    color: panelSurface.foregroundColor
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                }
                GlassText {
                    id: wiredDetails
                    objectName: "wired-details"
                    width: parent.width
                    text: [wiredRow.connected ? "" : wiredRow.connection?.deviceState === "connecting"
                            ? I18n.tr("Connecting to network…")
                            : wiredRow.connection?.deviceState === "disconnecting"
                                ? I18n.tr("Disconnecting…") : I18n.tr("Not connected"),
                        wiredRow.connection?.deviceName ?? "", wiredRow.connection?.ipv4 ?? ""]
                        .filter(part => part.length > 0).join(" · ")
                    color: panelSurface.secondaryForegroundColor
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.pixelSize: AppearanceTokens.typography.px(10)
                }
            }
        }
        Rectangle {
            id: wiredDivider
            visible: wiredRow.visible
            anchors { left: parent.left; right: parent.right; top: wiredRow.bottom; topMargin: 6 }
            height: 1
            color: panelSurface.secondaryForegroundColor
            opacity: 0.25
        }

        ListView {
            id: wifiList
            anchors {
                left: parent.left; right: parent.right; bottom: settingsFooter.top
                top: wiredRow.visible ? wiredDivider.bottom : parent.top
                leftMargin: 8; rightMargin: 8; topMargin: 8; bottomMargin: 0
            }
            clip: true
            spacing: 2
            model: NetworkService.wifiEnabled ? NetworkService.nearbyWifi : []
            delegate: Item {
                id: wifiRow
                required property int index
                required property var modelData
                width: wifiList.width
                height: 46

                SelectionHighlight {
                    objectName: "network-wifi-row-highlight"
                    anchors.fill: parent
                    cornerRadius: 10
                    enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                    hovered: networkRowMouse.containsMouse
                    pressed: networkRowMouse.pressed
                    selected: Boolean(modelData.active)
                    dark: ThemeService.isDark
                    fillStrength: 0.85
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                        && (networkRowMouse.containsMouse || Boolean(modelData.active))
                    color: networkRowMouse.containsMouse
                        ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.06))
                        : (Boolean(modelData.active)
                            ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.04))
                            : "transparent")
                    Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.fast.duration; easing.type: AppearanceTokens.motion.enterCurve } }
                }

                BundledIcon {
                    visible: modelData.active
                    anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    name: "network.connected"
                    color: panelSurface.foregroundColor
                    outlined: true
                    outlineColor: Qt.rgba(0, 0, 0, 0.50)
                    size: 19
                }
                WifiSignalIcon {
                    id: rowWifiGlyph
                    signalStrength: modelData.signalStrength
                    connected: true
                    glyphColor: panelSurface.foregroundColor
                    width: 16; height: 16
                    anchors { left: parent.left; leftMargin: 36; verticalCenter: parent.verticalCenter }
                }
                // Encryption uses the same bundled font as the signal glyph.
                BundledIcon {
                    id: rowSecurityGlyph
                    visible: modelData.secured
                    size: 12
                    width: 12; height: 12
                    anchors { left: rowWifiGlyph.right; leftMargin: 4; verticalCenter: parent.verticalCenter }
                    name: "network.secured"
                    color: panelSurface.foregroundColor
                    opacity: 0.82
                }
                Text {
                    // Reserve the checkmark slot in every row. Connected
                    // state changes only the checkmark, never alignment.
                    anchors {
                        left: parent.left
                        leftMargin: modelData.secured ? 73 : 64
                        right: parent.right
                        rightMargin: 12
                        verticalCenter: parent.verticalCenter
                    }
                    text: modelData.ssid
                    color: panelSurface.foregroundColor
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.50)
                    elide: Text.ElideRight
                    font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                    textFormat: Text.PlainText
                }
                MouseArea {
                    id: networkRowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.showNetworkDialog(modelData)
                }
            }
            Column {
                anchors.centerIn: parent
                width: parent.width - 24
                visible: wifiList.count === 0
                spacing: 10
                GlassText {
                    width: parent.width
                    text: NetworkService.wifiNotice
                    wrapMode: Text.Wrap
                    horizontalAlignment: Text.AlignHCenter
                    color: panelSurface.foregroundColor
                    font.pixelSize: AppearanceTokens.typography.px(13)
                }
                Foundation.KosButton {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: NetworkService.wifiAvailable
                        && (!NetworkService.wifiEnabled || NetworkService.wifiScanFailed)
                    enabled: NetworkService.canToggleWifi && !NetworkService.wifiScanning
                    highlighted: true
                    text: NetworkService.wifiEnabled ? I18n.tr("Retry") : I18n.tr("Turn on")
                    onClicked: {
                        if (NetworkService.wifiEnabled)
                            NetworkService.refreshWifiNetworks()
                        else
                            NetworkService.setWifiEnabled(true)
                    }
                }
                GlassText {
                    width: parent.width
                    visible: !NetworkService.wifiEnabled && text.length > 0
                    text: NetworkService.wifiToggleError
                    wrapMode: Text.Wrap
                    horizontalAlignment: Text.AlignHCenter
                    color: panelSurface.secondaryForegroundColor
                    font.pixelSize: AppearanceTokens.typography.px(11)
                }
            }
        }

        // Match the familiar system-picker affordance: a fixed bottom
        // action, separated from the scrollable access-point list.
        Item {
            id: settingsFooter
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 50

            Rectangle {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 1
                color: Qt.rgba(1, 1, 1, 0.16)
            }

            Item {
                anchors {
                    fill: parent
                    leftMargin: 8
                    rightMargin: 8
                    topMargin: 5
                    bottomMargin: 5
                }

                SelectionHighlight {
                    objectName: "network-settings-footer-highlight"
                    anchors.fill: parent
                    cornerRadius: 10
                    enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                    hovered: settingsFooterMouse.containsMouse
                    pressed: settingsFooterMouse.pressed
                    dark: ThemeService.isDark
                    fillStrength: 0.85
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    visible: AppearanceTokens.surface.selectionHighlightStyle !== "glass"
                        && settingsFooterMouse.containsMouse
                    color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.06)
                    Behavior on color { ColorAnimation { duration: AppearanceTokens.motion.fast.duration; easing.type: AppearanceTokens.motion.enterCurve } }
                }

                Text {
                    anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                    text: I18n.tr("WLAN settings…")
                    color: panelSurface.foregroundColor
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.50)
                    font { pixelSize: AppearanceTokens.typography.px(13); weight: Font.DemiBold }
                }
            }

            MouseArea {
                id: settingsFooterMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: panel.openWirelessSettings()
            }
        }
    }

    // Important credentials use the shell-wide modal primitive. Its card samples
    // the desktop beneath it and readability is carried by the card's own fixed
    // KWin scrim, so this dialog wants no desktop wash: `modal` alone already
    // provides hit testing, focus and stacking.
    KosFloatPanel {
        id: networkDialogOverlay
        modal: true
        backdropMode: "none"
        dismissOnBackdrop: false
        contentPadding: 0
        onBackdropClicked: panel.closeNetworkDialog()
        onAboutToHide: {
            if (!networkDialogOverlay.requestedOpen)
                panel.resetNetworkDialog()
        }

        Item {
            id: networkDialog
            // This is a system dialog now, independent of the narrow Wi-Fi
            // list that launched it.
            width: Math.min(420, networkDialogOverlay.width - 44)
            height: Math.min(Math.max(
                panel.selectedNetwork?.enterprise
                    ? (panel.showAnonymousIdentity ? 374 : 330)
                    : 292,
                joinFields.y + joinFields.implicitHeight + 18),
                networkDialogOverlay.height - 40
            )
            focus: networkDialogOverlay.visible
            Shortcut {
                sequence: "Escape"
                enabled: networkDialogOverlay.requestedOpen
                onActivated: panel.closeNetworkDialog()
            }
            Keys.onReturnPressed: panel.confirmConnection()
            Keys.onEnterPressed: panel.confirmConnection()

            // Gaps inside the card belong to the dialog, not its dismissing
            // full-screen MouseArea below.
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                preventStealing: true
                onClicked: function(mouse) { mouse.accepted = true }
            }

            Rectangle {
                id: dismissRing
                width: 30; height: 30; radius: width / 2
                anchors { left: parent.left; top: parent.top; leftMargin: 13; topMargin: 12 }
                color: networkDialogOverlay.contentControlFill
                border.width: 1; border.color: networkDialogOverlay.contentControlBorder
                BundledIcon { anchors.centerIn: parent; name: "network.dialog.cancel"; color: networkDialogOverlay.contentForegroundColor; size: 22 }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: panel.closeNetworkDialog() }
            }

            Rectangle {
                id: confirmRing
                width: 30; height: 30; radius: width / 2
                anchors { right: parent.right; top: parent.top; rightMargin: 13; topMargin: 12 }
                color: networkDialogOverlay.contentControlFill
                border.width: 1; border.color: networkDialogOverlay.contentControlBorder
                opacity: panel.canConfirm ? 1.0 : 0.55
                BundledIcon { anchors.centerIn: parent; name: panel.awaitingConnection ? "network.dialog.busy" : "network.dialog.connect"; color: networkDialogOverlay.contentForegroundColor; size: 18 }
                MouseArea { anchors.fill: parent; enabled: panel.canConfirm; cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor; onClicked: panel.confirmConnection() }
            }

            BundledIcon {
                id: joinWifiGlyph
                width: 58; height: 48
                anchors { top: parent.top; topMargin: 43; horizontalCenter: parent.horizontalCenter }
                name: "network.dialog.wifi"
                color: "#0a84ff"
            }

            Column {
                id: joinFields
                anchors { left: parent.left; right: parent.right; top: joinWifiGlyph.bottom; topMargin: 10; leftMargin: 22; rightMargin: 22 }
                spacing: 9
                Text {
                    width: parent.width
                    text: I18n.tr("Join \u201C%1\u201D")
                        .arg(panel.selectedNetwork?.ssid || "Wi‑Fi")
                    color: networkDialogOverlay.contentForegroundColor
                    elide: Text.ElideRight
                    font { pixelSize: AppearanceTokens.typography.px(18); weight: Font.Bold }
                    textFormat: Text.PlainText
                }
                GlassText {
                    width: parent.width
                    text: panel.awaitingConnection ? I18n.tr("Joining this WLAN…")
                        : (panel.selectedNetwork?.active ? I18n.tr("Already connected to this WLAN.")
                        : (panel.selectedNetwork?.enterprise
                            ? I18n.tr("Enter a username and password to join this WLAN.")
                            : (panel.useSavedCredentials && panel.selectedNetwork?.needsPassword
                                ? I18n.tr("The saved password will be used to join this WLAN.")
                                : (panel.selectedNetwork?.needsPassword
                                ? I18n.tr("Enter the password to join this WLAN.") : I18n.tr("Join this WLAN.")))))
                    color: networkDialogOverlay.contentSecondaryColor
                    wrapMode: Text.WordWrap
                    font.pixelSize: AppearanceTokens.typography.px(14)
                }

                Row {
                    visible: Boolean(panel.selectedNetwork?.enterprise)
                    spacing: 6
                    Repeater {
                        model: [
                            { id: "peap", label: "PEAP" },
                            { id: "ttls", label: "TTLS" }
                        ]
                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            width: 55
                            height: 24
                            radius: 12
                            color: panel.selectedEnterpriseEap === modelData.id
                                ? Qt.rgba(0.15, 0.52, 1, 0.42)
                                : networkDialogOverlay.contentControlFill
                            border.width: 1
                            border.color: panel.selectedEnterpriseEap === modelData.id
                                ? Qt.rgba(0.28, 0.64, 1, 0.78)
                                : networkDialogOverlay.contentControlBorder
                            GlassText {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: networkDialogOverlay.contentForegroundColor
                                font { pixelSize: AppearanceTokens.typography.px(10); weight: Font.DemiBold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.selectedEnterpriseEap = modelData.id
                            }
                        }
                    }
                    GlassText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: panel.selectedEnterpriseEap === "peap"
                            ? "MSCHAPv2" : "PAP"
                        color: networkDialogOverlay.contentSecondaryColor
                        font.pixelSize: AppearanceTokens.typography.px(10)
                    }
                    GlassText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: panel.showAnonymousIdentity
                            ? I18n.tr("Hide") : I18n.tr("Anonymous identity")
                        color: networkDialogOverlay.contentSecondaryColor
                        font.pixelSize: AppearanceTokens.typography.px(10)
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.showAnonymousIdentity = !panel.showAnonymousIdentity
                        }
                    }
                }

                Item { width: 1; height: 2 }

                Rectangle {
                    visible: Boolean(panel.selectedNetwork && !panel.selectedNetwork.active
                        && (panel.selectedNetwork.enterprise
                            || (panel.selectedNetwork.needsPassword
                                && !panel.useSavedCredentials)))
                    width: parent.width
                    height: panel.selectedNetwork?.enterprise
                        ? (panel.showAnonymousIdentity ? 126 : 84) : 42
                    radius: 14
                    color: networkDialogOverlay.contentControlFill
                    border.width: (usernameInput.activeFocus || passwordInput.activeFocus) ? 1 : 0
                    border.color: Qt.rgba(0.15, 0.52, 1, 0.80)

                    TextInput {
                        id: usernameInput
                        visible: Boolean(panel.selectedNetwork?.enterprise)
                        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 14; rightMargin: 14 }
                        height: 42
                        verticalAlignment: TextInput.AlignVCenter
                        color: networkDialogOverlay.contentForegroundColor
                        selectionColor: Qt.rgba(0.15, 0.52, 1, 0.48)
                        selectedTextColor: networkDialogOverlay.contentForegroundColor
                        clip: true
                        font.pixelSize: AppearanceTokens.typography.px(14)
                        onTextEdited: panel.requestedUsername = text
                        GlassText { anchors.verticalCenter: parent.verticalCenter; visible: !usernameInput.text && !usernameInput.activeFocus; text: I18n.tr("Username"); color: networkDialogOverlay.contentSecondaryColor; font.pixelSize: AppearanceTokens.typography.px(14) }
                    }
                    Rectangle {
                        visible: Boolean(panel.selectedNetwork?.enterprise)
                        anchors {
                            left: parent.left; right: parent.right; top: parent.top
                            leftMargin: 14; rightMargin: 14; topMargin: 42
                        }
                        height: 1
                        color: networkDialogOverlay.contentControlBorder
                    }
                    TextInput {
                        id: passwordInput
                        anchors {
                            left: parent.left; right: parent.right; bottom: parent.bottom
                            leftMargin: 14; rightMargin: 14
                            bottomMargin: panel.showAnonymousIdentity ? 42 : 0
                        }
                        height: panel.selectedNetwork?.enterprise ? 42 : parent.height
                        verticalAlignment: TextInput.AlignVCenter
                        color: networkDialogOverlay.contentForegroundColor
                        selectionColor: Qt.rgba(0.15, 0.52, 1, 0.48)
                        selectedTextColor: networkDialogOverlay.contentForegroundColor
                        echoMode: TextInput.Password
                        clip: true
                        font.pixelSize: AppearanceTokens.typography.px(14)
                        onTextEdited: panel.requestedPassword = text
                        Keys.onReturnPressed: panel.confirmConnection()
                        Keys.onEnterPressed: panel.confirmConnection()
                        GlassText { anchors.verticalCenter: parent.verticalCenter; visible: !passwordInput.text && !passwordInput.activeFocus; text: I18n.tr("Password"); color: networkDialogOverlay.contentSecondaryColor; font.pixelSize: AppearanceTokens.typography.px(14) }
                    }
                    Rectangle {
                        visible: Boolean(panel.selectedNetwork?.enterprise
                            && panel.showAnonymousIdentity)
                        anchors {
                            left: parent.left; right: parent.right; bottom: parent.bottom
                            leftMargin: 14; rightMargin: 14; bottomMargin: 42
                        }
                        height: 1
                        color: networkDialogOverlay.contentControlBorder
                    }
                    TextInput {
                        id: anonymousIdentityInput
                        visible: Boolean(panel.selectedNetwork?.enterprise
                            && panel.showAnonymousIdentity)
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14 }
                        height: 42
                        verticalAlignment: TextInput.AlignVCenter
                        color: networkDialogOverlay.contentForegroundColor
                        selectionColor: Qt.rgba(0.15, 0.52, 1, 0.48)
                        selectedTextColor: networkDialogOverlay.contentForegroundColor
                        clip: true
                        font.pixelSize: AppearanceTokens.typography.px(14)
                        onTextEdited: panel.requestedAnonymousIdentity = text
                        GlassText { anchors.verticalCenter: parent.verticalCenter; visible: !anonymousIdentityInput.text && !anonymousIdentityInput.activeFocus; text: I18n.tr("Anonymous identity (optional)"); color: networkDialogOverlay.contentSecondaryColor; font.pixelSize: AppearanceTokens.typography.px(14) }
                    }
                }
                Rectangle {
                    visible: Boolean(panel.selectedNetwork
                        && (!panel.selectedNetwork.active || panel.confirmForgetNetwork)
                        && !panel.selectedNetwork.enterprise && panel.useSavedCredentials)
                    width: parent.width
                    height: Math.max(38, savedHint.implicitHeight + 10)
                    radius: 14
                    color: Qt.rgba(0.15, 0.52, 1, 0.16)
                    border.width: 1
                    border.color: Qt.rgba(0.28, 0.64, 1, 0.36)
                    GlassText {
                        id: savedHint
                        anchors { left: parent.left; leftMargin: 13; right: editAction.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        wrapMode: Text.Wrap
                        text: panel.confirmForgetNetwork
                            ? I18n.tr("Forget this network?") : panel.selectedNetwork?.needsPassword ? I18n.tr("✓  Password saved") : I18n.tr("Saved")
                        color: networkDialogOverlay.contentForegroundColor
                        font { pixelSize: AppearanceTokens.typography.px(12); weight: Font.DemiBold }
                    }
                    GlassText {
                        id: editAction
                        visible: panel.confirmForgetNetwork || !!panel.selectedNetwork?.needsPassword
                        // Keep the original spacing where possible. Each action
                        // extends its pointer target 5 px beyond its text.
                        anchors { right: forgetAction.left; rightMargin: Math.max(12, 47 - forgetAction.width); verticalCenter: parent.verticalCenter }
                        text: panel.confirmForgetNetwork ? I18n.tr("Cancel") : I18n.tr("Change")
                        color: networkDialogOverlay.contentSecondaryColor
                        font.pixelSize: AppearanceTokens.typography.px(11)
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -5
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (panel.confirmForgetNetwork)
                                    panel.confirmForgetNetwork = false
                                else {
                                    panel.dialogError = ""
                                    panel.useSavedCredentials = false
                                    passwordFocusTimer.restart()
                                }
                            }
                        }
                    }
                    GlassText {
                        id: forgetAction
                        anchors { right: parent.right; rightMargin: 13; verticalCenter: parent.verticalCenter }
                        text: NetworkService.wifiForgetInProgress ? "…"
                            : (panel.confirmForgetNetwork ? I18n.tr("Confirm") : I18n.tr("Forget"))
                        color: panel.confirmForgetNetwork ? "#d93025" : networkDialogOverlay.contentSecondaryColor
                        opacity: NetworkService.wifiForgetInProgress ? 0.5 : 1.0
                        font.pixelSize: AppearanceTokens.typography.px(11)
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -5
                            enabled: !NetworkService.wifiForgetInProgress && !NetworkService.wifiConnectInProgress
                                && NetworkService.currentSelection(panel.selectedNetwork)
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (!panel.confirmForgetNetwork) {
                                    panel.confirmForgetNetwork = true
                                } else {
                                    panel.awaitingForget = NetworkService.forgetWifiProfile(panel.selectedNetwork.ssid,
                                        panel.selectedNetwork.savedProfileUuid || "")
                                }
                            }
                        }
                    }
                }
                GlassText {
                    visible: !!panel.selectedNetwork && !panel.selectedNetwork.active && !panel.selectedNetwork.enterprise
                        && panel.selectedNetwork?.needsPassword && !panel.useSavedCredentials
                    width: parent.width
                    text: I18n.tr("The password will be stored securely by NetworkManager.")
                    color: networkDialogOverlay.contentTertiaryColor
                    wrapMode: Text.WordWrap
                    font.pixelSize: AppearanceTokens.typography.px(13)
                }
                GlassText {
                    visible: panel.dialogError.length > 0
                    width: parent.width
                    text: I18n.tr(panel.dialogError)
                    color: "#ff6b61"
                    wrapMode: Text.WordWrap
                    font.pixelSize: AppearanceTokens.typography.px(12)
                }
            }
        }
    }

    Timer {
        id: passwordFocusTimer
        interval: 16
        repeat: false
        onTriggered: {
            if (!networkDialogOverlay.requestedOpen)
                return
            networkDialog.forceActiveFocus()
            if (panel.selectedNetwork?.enterprise && !panel.selectedNetwork.active)
                usernameInput.forceActiveFocus()
            else if (panel.selectedNetwork?.needsPassword && !panel.selectedNetwork.active && !panel.useSavedCredentials)
                passwordInput.forceActiveFocus()
        }
    }

    Connections {
        target: NetworkService
        function onWifiForgetFinished(ssid, success) {
            if (!panel.awaitingForget || panel.selectedNetwork?.ssid !== ssid)
                return
            panel.awaitingForget = false
            if (success) {
                // Switch this exact dialog to the new-network state instead
                // of requiring the user to close and select the row again.
                panel.selectedNetwork = Object.assign({}, panel.selectedNetwork, {
                    savedProfileUuid: "", scanRevision: NetworkService.wifiScanRevision
                })
                panel.useSavedCredentials = false
                panel.confirmForgetNetwork = false
                panel.dialogError = ""
                passwordFocusTimer.restart()
            } else {
                panel.confirmForgetNetwork = false
                panel.dialogError = NetworkService.wifiForgetError
            }
        }
    }
}
