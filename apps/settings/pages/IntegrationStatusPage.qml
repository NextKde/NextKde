import Kos.Demo as Demo
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "../../../shared/qml/controls" as LiquidControls
import "../../../shared/qml/foundation" as Foundation
import "../../../shared/qml/i18n"
import "../components" as Controls

ColumnLayout {
    id: integrationPage
    required property var colors
    property bool materialForm: false

    Layout.fillWidth: true
    spacing: 12
    property var bridge: null
    property var snapshot: ({})
    property string errorText: ""
    property bool inputMethodExpanded: false
    property bool kwinAbiExpanded: false
    readonly property var candidatePreferences: snapshot.inputMethodPresentation || ({})
    readonly property bool candidatePreferencesReady: bridge !== null && candidatePreferences.ready === true

    function setCandidatePreference(key, value) {
        if (!candidatePreferencesReady) return
        const patch = ({})
        patch[key] = value
        bridge.setInputMethodPresentation(patch)
    }

    function refresh() {
        if (!bridge) {
            errorText = I18n.tr("The Settings bridge has not been built");
            return;
        }
        // The reply lands on integrationSnapshotChanged; the bridge does
        // its D-Bus and /proc probes off the UI thread now, so this page's
        // 5s poll no longer freezes anything.
        bridge.integrationSnapshot();
    }

    function setInputMethodEnabled(checked) {
        if (!bridge) return;
        bridge.setInputMethodEnabled(checked);
    }

    Connections {
        target: integrationPage.bridge
        enabled: integrationPage.bridge !== null
        function onIntegrationSnapshotChanged(state) {
            integrationPage.snapshot = state;
            integrationPage.errorText = I18n.tr(integrationPage.bridge.lastError) || "";
        }
    }

    function notificationState() {
        const provider = snapshot.notificationProvider || "none";
        if (provider === "kos")
            return {
                label: I18n.tr("KOS has taken over"),
                color: "#30d158",
                detail: I18n.tr("Notifications will appear in the KOS notification center")
            };
        if (provider === "plasma")
            return {
                label: I18n.tr("Plasma takeover"),
                color: "#ff9f0a",
                detail: I18n.tr("KOS is waiting for the org.freedesktop.Notifications name")
            };
        if (provider === "other")
            return {
                label: I18n.tr("Another program has taken over"),
                color: "#ff9f0a",
                detail: snapshot.notificationCommand || snapshot.notificationOwner || I18n.tr("Unknown notification service")
            };
        return {
            label: I18n.tr("Not registered"),
            color: "#ff453a",
            detail: I18n.tr("No desktop notification service available")
        };
    }

    function statusRow(icon, tint, title, ready, readyLabel, detail) {
        return {
            icon: icon,
            tint: tint,
            title: title,
            label: ready ? readyLabel : I18n.tr("Not connected"),
            color: ready ? "#30d158" : "#ff453a",
            detail: detail
        };
    }

    function logTail(log, length) {
        const text = log.trim();
        return text.length > length ? "…" + text.slice(-length) : text;
    }

    function effectStatusRow(icon, tint, title, ready, detail) {
        if (ready)
            return statusRow(icon, tint, title, true, I18n.tr("Loaded"), detail);
        if (snapshot.kwinAbiMismatch === true) {
            return {
                icon: icon,
                tint: tint,
                title: title,
                label: I18n.tr("Rebuild required"),
                color: "#ff9f0a",
                detail: I18n.tr("Built for KWin %1; current KWin is %2")
                    .arg(snapshot.kwinPluginVersion || "?")
                    .arg(snapshot.kwinCurrentVersion || "?")
            };
        }
        return statusRow(icon, tint, title, false, I18n.tr("Loaded"), detail);
    }

    readonly property var notification: notificationState()
    readonly property var rows: [statusRow("K", "#0a84ff", "KOS Shell", !!snapshot.shellReady, I18n.tr("Running"), I18n.tr("Settings page and Quickshell IPC channel")), statusRow("↔", "#5ac8fa", I18n.tr("Platform bridge"), !!snapshot.platformConnected, I18n.tr("Connected"), I18n.tr("Windows, network, audio and system actions")), statusRow("D", "#34c759", I18n.tr("Data service"), !!snapshot.dataConnected, I18n.tr("Connected"), I18n.tr("System metrics, activity records and desktop files")), statusRow("▦", "#af52de", I18n.tr("Desktop widgets"), !!snapshot.desktopWidgetsVisible, I18n.tr("Shown"), snapshot.desktopFilesReady ? I18n.tr("Clock, weather, resource cards and desktop files are ready") : I18n.tr("Widget layer shown; desktop files still syncing")),
        {
            icon: "N",
            tint: "#ff9500",
            title: I18n.tr("Notification takeover"),
            label: notification.label,
            color: notification.color,
            detail: notification.detail
        },
        effectStatusRow("G", "#64d2ff", I18n.tr("Glass effects"), !!snapshot.glassLoaded, I18n.tr("KWin blur and liquid glass effects")), effectStatusRow("A", "#ff375f", I18n.tr("Dock window animation"), !!snapshot.dockAnimationLoaded, I18n.tr("KWin Dock opening / scaling animation")), effectStatusRow("I", "#bf5af2", I18n.tr("Desktop input bridge"), !!snapshot.contextMenuInputLoaded, I18n.tr("Global clicks and menu dismiss events"))]

    Controls.SettingsGroup {
        title: I18n.tr("System Services & Bridges")
        backgroundColor: colors.card
        Controls.SettingsItem {
            title: snapshot.updatedAt ? I18n.tr("Last checked ") + snapshot.updatedAt : I18n.tr("Reading live state…")
            Demo.LiquidActionButton {
                text: I18n.tr("Refresh")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                onClicked: integrationPage.refresh()
            }
        }
        Repeater {
            model: integrationPage.rows
            delegate: Controls.SettingsItem {
                required property var modelData
                title: modelData.title
                description: modelData.detail
                Text {
                    text: modelData.label
                    color: modelData.color
                    font.pixelSize: Foundation.AppTheme.px(11)
                }
            }
        }
    }

    Controls.SettingsGroup {
        title: I18n.tr("Application Compatibility & Troubleshooting")
        backgroundColor: colors.card

        Controls.SettingsItem {
            objectName: "kwinAbiMismatchItem"
            visible: integrationPage.snapshot.kwinAbiMismatch === true
            title: I18n.tr("KWin Plugin ABI Mismatch")
            description: I18n.tr("Installed KWin plugins were built for KWin %1, but the system has KWin %2. Glass and rounded window corners stay disabled until the plugins are rebuilt.")
                .arg(integrationPage.snapshot.kwinPluginVersion || "?")
                .arg(integrationPage.snapshot.kwinCurrentVersion || "?")
            Demo.LiquidActionButton {
                objectName: "kwinAbiRebuildNow"
                text: I18n.tr("Rebuild Now")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                // The rebuild takes over the card while it runs (progress item
                // below), so hide this and let the primary action be the log.
                visible: integrationPage.bridge === null
                    || !integrationPage.bridge.kwinRebuildRunning
                enabled: integrationPage.bridge !== null
                highlighted: true
                onClicked: integrationPage.bridge.rebuildKwinPlugins()
            }
            Demo.LiquidActionButton {
                objectName: "kwinAbiStepsButton"
                text: integrationPage.kwinAbiExpanded ? I18n.tr("Hide Steps ▴") : I18n.tr("Fix Steps ▾")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                onClicked: integrationPage.kwinAbiExpanded = !integrationPage.kwinAbiExpanded
            }
            Demo.LiquidActionButton {
                text: I18n.tr("View Guide")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                onClicked: Qt.openUrlExternally("https://github.com/NextKde/NextKde/blob/main/docs/GettingStarted"
                    + (I18n.language === "zh-CN" ? ".zh-CN.md" : ".md"))
            }
        }

        Controls.SettingsItem {
            objectName: "kwinAbiRebuildProgress"
            visible: integrationPage.bridge !== null && integrationPage.bridge.kwinRebuildRunning
            title: I18n.tr("Rebuilding KWin plugins…")
            description: {
                if (!integrationPage.bridge || integrationPage.bridge.kwinRebuildLog.length === 0)
                    return I18n.tr("Compiling the KWin effects for the current KWin ABI. The administrator password is requested before installing to /usr.")
                return integrationPage.logTail(integrationPage.bridge.kwinRebuildLog, 1200)
            }
            Demo.LiquidActionButton {
                objectName: "kwinAbiRebuildCancel"
                text: I18n.tr("Cancel")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                onClicked: integrationPage.bridge.cancelKwinRebuild()
            }
        }

        Controls.SettingsItem {
            objectName: "kwinAbiRebuildResult"
            visible: integrationPage.bridge !== null
                && !integrationPage.bridge.kwinRebuildRunning
                && integrationPage.bridge.kwinRebuildSummary.length > 0
            title: I18n.tr("Rebuild result")
            description: integrationPage.bridge
                ? I18n.tr(integrationPage.bridge.kwinRebuildSummary) : ""
        }

        Demo.SettingsItem {
            objectName: "kwinAbiRebuildLog"
            visible: integrationPage.bridge !== null
                && !integrationPage.bridge.kwinRebuildRunning
                && integrationPage.bridge.kwinRebuildFailed === true
                && description.length > 0
            title: I18n.tr("Rebuild log")
            description: integrationPage.bridge
                ? integrationPage.logTail(integrationPage.bridge.kwinRebuildLog, 4000) : ""
        }

        Controls.SettingsItem {
            objectName: "kwinAbiRebuildStep"
            visible: integrationPage.snapshot.kwinAbiMismatch === true && integrationPage.kwinAbiExpanded
            title: "↳ " + I18n.tr("Manual rebuild")
            description: I18n.tr("From a terminal, rebuild the KWin plugins, then log out and log back in. Source/native: ./tools/kosctl kwin-rebuild. NixOS: sudo nixos-rebuild switch --flake .#your-host.")
        }

        Controls.SettingsItem {
            title: I18n.tr("Enable NextKde Input Method Popups")
            description: integrationPage.snapshot.inputMethodError
                ? I18n.tr("Input method activation failed") + ": " + I18n.tr(integrationPage.snapshot.inputMethodError)
                : integrationPage.snapshot.inputMethodChanging ? I18n.tr("Reloading input method…")
                : integrationPage.snapshot.inputMethodActive ? I18n.tr("Enabled")
                : I18n.tr("Render candidates and tips with liquid glass. When disabled, Fcitx5 native candidate windows are preserved.")

            Controls.SettingsSwitch {
                objectName: "inputMethodTakeoverSwitch"
                checked: !!integrationPage.snapshot.inputMethodEnabled
                enabled: !integrationPage.snapshot.inputMethodChanging
                accentColor: colors.accent
                trackColor: colors.divider
                onToggled: function(checked) {
                    integrationPage.setInputMethodEnabled(checked);
                }
            }
        }

        Controls.SettingsItem {
            title: I18n.tr("Candidate Styling & App Compatibility")
            description: I18n.tr("The Fcitx5 extension unifies candidate popups across Qt, GTK and Wayland input. Keep your working input module settings.")
            Demo.LiquidActionButton {
                text: integrationPage.inputMethodExpanded ? I18n.tr("Hide Solutions ▴") : I18n.tr("App Solutions ▾")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                onClicked: integrationPage.inputMethodExpanded = !integrationPage.inputMethodExpanded
            }
            Demo.LiquidActionButton {
                text: I18n.tr("View Guide")
                materialForm: true
                implicitHeight: 24
                cornerRadius: 6
                onClicked: Qt.openUrlExternally("https://github.com/NextKde/NextKde/blob/main/docs/InputMethodIntegration"
                    + (I18n.language === "zh-CN" ? ".zh-CN.md" : ".md"))
            }
        }

        Controls.SettingsItem {
            visible: integrationPage.inputMethodExpanded
            title: "↳ " + I18n.tr("Chromium & Electron (Chrome, VS Code)")
            description: I18n.tr("Add startup flags: --enable-wayland-ime --wayland-text-input-version=3")
        }

        Controls.SettingsItem {
            visible: integrationPage.inputMethodExpanded
            title: "↳ " + I18n.tr("Bundled Qt Applications (WeChat RPM, WPS)")
            description: I18n.tr("Launch with environment variable: QT_IM_MODULE=text-input-unstable-v3")
        }

        Controls.SettingsItem {
            visible: integrationPage.inputMethodExpanded
            title: "↳ " + I18n.tr("Firefox & Native Desktop Apps")
            description: I18n.tr("Enable NextKde popups once. Existing Fcitx Qt/GTK modules and native Wayland input use the same candidate panel.")
        }
    }
    Controls.SettingsGroup {
        title: I18n.tr("Candidate appearance")
        backgroundColor: colors.card
        Controls.SettingsItem {
            description: I18n.tr("Applies to NextKde candidate popups only. Your Fcitx configuration stays unchanged.")
        }
        Controls.SettingsItem {
            title: I18n.tr("Candidate material")
            description: I18n.tr("Choose liquid glass or a soft frosted blur for candidate popups.")
            Controls.SettingsSelect {
                objectName: "candidateMaterialSelect"
                colors: integrationPage.colors
                disabled: !integrationPage.candidatePreferencesReady
                textRole: "label"
                model: [
                    {value: "liquid", label: I18n.tr("Liquid glass")},
                    {value: "frosted", label: I18n.tr("Frosted glass")}
                ]
                currentIndex: Math.max(0, ["liquid", "frosted"].indexOf(integrationPage.candidatePreferences.material))
                onSelectionChanged: index => integrationPage.setCandidatePreference("material", model[index].value)
            }
        }
        Controls.SettingsItem {
            title: I18n.tr("Candidate font size")
            Controls.SettingsSelect {
                objectName: "candidateFontSizeSelect"
                colors: integrationPage.colors
                disabled: !integrationPage.candidatePreferencesReady
                textRole: "label"
                model: Array.from({length: 13}, (_, index) => ({size: index + 12, label: String(index + 12)}))
                currentIndex: (integrationPage.candidatePreferences.fontSize || 15) - 12
                onSelectionChanged: index => integrationPage.setCandidatePreference("fontSize", index + 12)
            }
        }
        Controls.SettingsItem {
            title: I18n.tr("Candidate layout")
            Controls.SettingsSelect {
                objectName: "candidateLayoutSelect"
                colors: integrationPage.colors
                disabled: !integrationPage.candidatePreferencesReady
                textRole: "label"
                model: [
                    {value: "engine", label: I18n.tr("Follow input method")},
                    {value: "adaptive", label: I18n.tr("Automatic layout")},
                    {value: "horizontal", label: I18n.tr("Horizontal")},
                    {value: "vertical", label: I18n.tr("Vertical")}
                ]
                currentIndex: Math.max(0, ["engine", "adaptive", "horizontal", "vertical"].indexOf(integrationPage.candidatePreferences.layout))
                onSelectionChanged: index => integrationPage.setCandidatePreference("layout", model[index].value)
            }
        }
        Repeater {
            model: [
                {key: "showAnnotations", title: I18n.tr("Show candidate annotations"), detail: I18n.tr("Show readings and auxiliary codes supplied by the input method.")},
                {key: "highContrast", title: I18n.tr("High contrast candidates"), detail: I18n.tr("Use an opaque background and stronger selection contrast.")},
                {key: "reduceMotion", title: I18n.tr("Reduce candidate motion"), detail: I18n.tr("Show candidates without scaling or size transitions.")}
            ]
            delegate: Controls.SettingsItem {
                required property var modelData
                title: modelData.title
                description: modelData.detail
                Controls.SettingsSwitch {
                    objectName: "candidate-" + modelData.key + "-switch"
                    checked: integrationPage.candidatePreferences[modelData.key] === true
                    enabled: integrationPage.candidatePreferencesReady
                    accentColor: integrationPage.colors.accent
                    trackColor: integrationPage.colors.divider
                    Accessible.name: modelData.title
                    onToggled: checked => integrationPage.setCandidatePreference(modelData.key, checked)
                }
            }
        }
        Controls.SettingsItem {
            visible: !!integrationPage.candidatePreferences.saveError
            description: I18n.tr(integrationPage.candidatePreferences.saveError || "")
        }
    }
    Text {
        Layout.fillWidth: true
        visible: errorText.length > 0
        text: errorText
        color: "#ff453a"
        font.pixelSize: Foundation.AppTheme.px(10)
        wrapMode: Text.Wrap
    }

    Timer {
        interval: 5000
        repeat: true
        running: integrationPage.visible
        onTriggered: integrationPage.refresh()
    }
    Component.onCompleted: refresh()
}
