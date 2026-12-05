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
    id: barPage
    required property var colors
    property bool materialForm: false

    Layout.fillWidth: true
    spacing: 12

    property var bridge: null
    property bool barIntegratedWithDock: false
    property int barVisibilityModeIndex: 0
    readonly property var barVisibilityModes: ["always", "smart", "persistent"]
    property int barLayoutModeIndex: 2
    readonly property var barLayoutModes: ["full", "floating", "transparent"]
    // The mac style is a style choice with one intensity knob: the
    // selector turns it on and off, and the tint slider only applies while
    // it is on. Off is the default Bar, outlines and all.
    property bool barMacStyle: false
    property bool barShowSeconds: false
    property bool barShowCpuTemperature: false
    property bool barShowNetworkTraffic: false
    property bool barMaximizedControls: true
    property string barClockPosition: "right"
    property string barClockFormat: "time"
    readonly property var barClockFormats: ["time", "weekday_time", "date_time", "full", "iso"]
    property bool barShowLyrics: true
    property string barLyricsControlsMode: "hover"
    property bool barLyricsOnlineFetch: true
    property string barLyricsFontFamily: ""
    property int barLyricsFontSize: 13
    property string barLyricsPosition: "center"
    property bool desktopLyricsEnabled: true
    readonly property var barLyricsFontSizes: [11, 12, 13, 14, 15, 16, 18]
    readonly property var barLyricsFontModel: {
        const list = [{ id: "", label: I18n.tr("Follow system") }];
        const families = Qt.fontFamilies();
        for (let i = 0; i < families.length; ++i)
            list.push({ id: families[i], label: families[i] });
        return list;
    }
    // The tint opacity. The shell clamps it to 0..1 (AppearanceConfigService);
    // the slider only ever produces values inside this narrower range, which
    // runs from "barely there" to "nearly opaque plate".
    property real barMacTint: 0.30
    readonly property real minBarMacTint: 0.05
    readonly property real maxBarMacTint: 0.85
    property bool tintDirty: false
    property string errorText: ""

    function barVisibilityModeIndexFromString(mode) {
        const idx = barVisibilityModes.indexOf(mode);
        return idx >= 0 ? idx : 0;
    }

    function barLayoutModeIndexFromString(mode) {
        const idx = barLayoutModes.indexOf(mode);
        return idx >= 0 ? idx : 0;
    }

    function applyState(state) {
        if (!state)
            return;
        barIntegratedWithDock = Boolean(state.barIntegratedWithDock);
        barVisibilityModeIndex = barVisibilityModeIndexFromString(state.barVisibilityMode);
        barLayoutModeIndex = barLayoutModeIndexFromString(state.barLayoutMode);
        barMacStyle = state.barMacStyle === true;
        barShowSeconds = state.barShowSeconds === true;
        barShowCpuTemperature = state.barShowCpuTemperature === true;
        barShowNetworkTraffic = state.barShowNetworkTraffic === true;
        barMaximizedControls = state.barMaximizedControls !== false;
        barClockPosition = (state.barClockPosition === "left" || state.barClockPosition === "center")
            ? state.barClockPosition : "right";
        barClockFormat = barClockFormats.indexOf(state.barClockFormat) >= 0
            ? state.barClockFormat : "time";
        barShowLyrics = state.barShowLyrics !== false;
        barLyricsControlsMode = state.barLyricsControlsMode === "always" ? "always" : "hover";
        barLyricsOnlineFetch = state.barLyricsOnlineFetch !== false;
        barLyricsFontFamily = String(state.barLyricsFontFamily || "");
        const parsedSize = Number(state.barLyricsFontSize);
        barLyricsFontSize = Number.isFinite(parsedSize) ? Math.max(10, Math.min(20, Math.round(parsedSize))) : 13;
        barLyricsPosition = (state.barLyricsPosition === "left" || state.barLyricsPosition === "right")
            ? state.barLyricsPosition : "center";
        desktopLyricsEnabled = state.desktopLyricsEnabled !== false;
        const macTint = Number(state.barMacTint);
        barMacTint = Number.isFinite(macTint) ? Math.max(minBarMacTint, Math.min(maxBarMacTint, macTint)) : 0.30;
        tintDirty = false;
        errorText = "";
    }

    function refresh() {
        if (!bridge) {
            errorText = I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.appearanceSnapshot();
    }

    function setBarMacStyle(enabled) {
        if (!bridge) {
            errorText = I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.updateBarMacStyle(enabled);
    }

    function setBarShowSeconds(enabled) {
        if (!bridge) return;
        bridge.updateBarShowSeconds(enabled);
    }

    function setBarShowCpuTemperature(enabled) {
        if (!bridge) return;
        bridge.updateBarShowCpuTemperature(enabled);
    }

    function setBarShowNetworkTraffic(enabled) {
        if (!bridge) return;
        bridge.updateBarShowNetworkTraffic(enabled);
    }

    function setBarMaximizedControls(enabled) {
        if (!bridge) return;
        bridge.updateBarMaximizedControls(enabled);
    }

    function setBarClockPosition(position) {
        if (!bridge) return;
        bridge.updateBarClockPosition(position);
    }

    function setBarClockFormat(index) {
        if (!bridge) return;
        const fmt = barClockFormats[index] || "time";
        bridge.updateBarClockFormat(fmt);
    }

    function setBarShowLyrics(enabled) {
        if (!bridge) return;
        bridge.updateBarShowLyrics(enabled);
    }

    function setBarLyricsControlsMode(mode) {
        if (!bridge) return;
        bridge.updateBarLyricsControlsMode(mode);
    }

    function setBarLyricsOnlineFetch(enabled) {
        if (!bridge) return;
        bridge.updateBarLyricsOnlineFetch(enabled);
    }

    function setBarLyricsFontFamily(index) {
        if (!bridge) return;
        const entry = barLyricsFontModel[index];
        bridge.updateBarLyricsFontFamily(entry ? entry.id : "");
    }

    function setBarLyricsFontSize(index) {
        if (!bridge) return;
        const size = barLyricsFontSizes[index] || 13;
        bridge.updateBarLyricsFontSize(size);
    }

    function setBarLyricsPosition(position) {
        if (!bridge) return;
        bridge.updateBarLyricsPosition(position);
    }

    function setDesktopLyricsEnabled(enabled) {
        if (!bridge) return;
        bridge.updateDesktopLyricsEnabled(enabled);
    }

    // The tint slider previews while dragging and commits on release, like
    // the Dock curvature slider: the shell writes the config once, and the
    // snapshot that comes back is authoritative. It is gated by the style
    // selector, so it only ever runs while the mac style is on.
    function previewBarMacTint(position) {
        const next = Math.round((minBarMacTint + position * (maxBarMacTint - minBarMacTint)) * 100) / 100;
        if (Math.abs(next - barMacTint) <= 0.001)
            return;
        barMacTint = next;
        tintDirty = true;
    }

    function commitBarMacTint() {
        if (!tintDirty)
            return;
        tintDirty = false;
        if (bridge)
            bridge.updateBarMacTint(barMacTint);
    }

    function setBarIntegratedWithDock(enabled) {
        if (!bridge) {
            errorText = I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.updateBarIntegratedWithDock(enabled);
    }

    function saveBarVisibilityMode(index) {
        if (!bridge)
            return;
        const mode = barVisibilityModes[index];
        bridge.updateBarVisibilityMode(mode);
    }

    function saveBarLayoutMode(index) {
        if (!bridge)
            return;
        const mode = barLayoutModes[index];
        bridge.updateBarLayoutMode(mode);
    }
    Connections {
        target: barPage.bridge
        enabled: barPage.bridge !== null
        function onAppearanceSnapshotChanged(state) {
            barPage.applyState(state);
            if (barPage.bridge.lastError)
                barPage.errorText = I18n.tr(barPage.bridge.lastError);
        }
    }

    Component.onCompleted: refresh()

    Demo.SettingsGroup {
        id: barLayoutCol
        title: I18n.tr("Display and layout")
        backgroundColor: colors.card

        Demo.SettingsItem {
            title: I18n.tr("Top bar shape")

            Controls.SettingsSelect {
                id: barLayoutNavBar
                textRole: "label"
                colors: barPage.colors
                materialForm: barPage.materialForm
                objectName: "bar-layout-picker"
                model: [
                    {
                        id: "full",
                        label: I18n.tr("Full-width edge to edge")
                    },
                    {
                        id: "floating",
                        label: I18n.tr("Floating capsule")
                    },
                    {
                        id: "transparent",
                        label: I18n.tr("Fully transparent")
                    }
                ]

                currentIndex: barPage.barLayoutModeIndex
                onSelectionChanged: function (index) {
                    barPage.saveBarLayoutMode(index);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Bar display")

            Controls.SettingsSelect {
                id: barVisibilityNavBar
                textRole: "label"
                colors: barPage.colors
                materialForm: barPage.materialForm
                objectName: "bar-visibility-picker"
                model: [
                    {
                        id: "always",
                        label: I18n.tr("Always show")
                    },
                    {
                        id: "smart",
                        label: I18n.tr("Smart hide")
                    },
                    {
                        id: "persistent",
                        label: I18n.tr("Keep hidden")
                    }
                ]

                currentIndex: barPage.barVisibilityModeIndex
                onSelectionChanged: function (index) {
                    barPage.saveBarVisibilityMode(index);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Bar merges into Dock")
            description: I18n.tr("Only applies when the Dock sits at the bottom; side Docks keep the top Bar automatically")

            Controls.SettingsSwitch {
                checked: barPage.barIntegratedWithDock
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarIntegratedWithDock(checked);
                }
            }
        }
    }

    Demo.SettingsGroup {
        id: macStyleCol
        title: I18n.tr("Bar style")
        backgroundColor: colors.card

        Demo.SettingsItem {
            title: I18n.tr("mac style")
            description: barPage.barMacStyle ? I18n.tr("Frosted tint layer, outlines removed, ink follows the background") : I18n.tr("Keeps the default style when off (outline and shadow unchanged)")

            Controls.SettingsNavBar {
                id: barMacStyleNavBar
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: [
                    {
                        id: "default",
                        label: I18n.tr("Default")
                    },
                    {
                        id: "mac",
                        label: I18n.tr("mac style")
                    }
                ]
                itemWidthOverride: 76
                currentIndex: barPage.barMacStyle ? 1 : 0
                onSelectionChanged: function (index) {
                    barPage.setBarMacStyle(index === 1);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Tint strength")
            description: barPage.barMacStyle ? I18n.tr("Dark gray over light wallpapers, light gray over dark ones; higher is more opaque") : I18n.tr("Only takes effect while “mac style” is on")

            Text {
                // Fixed width so the slider does not jog as the
                // readout grows 9% -> 10% mid-drag.
                horizontalAlignment: Text.AlignRight
                text: Math.round(barPage.barMacTint * 100) + "%"
                color: barPage.barMacStyle ? colors.secondaryText : colors.tertiaryText
                font.pixelSize: 12
            }
            Controls.SettingsSlider {
                id: barMacTintSlider
                accentColor: colors.accent
                trackColor: colors.divider
                // The slider dims itself to 45% while disabled, so
                // the gate is one binding and no extra styling.
                enabled: barPage.barMacStyle
                value: (barPage.barMacTint - barPage.minBarMacTint) / (barPage.maxBarMacTint - barPage.minBarMacTint)
                onPreviewChanged: function (position) {
                    barPage.previewBarMacTint(position);
                }
                onCanceled: {
                    barPage.tintDirty = false;
                    barPage.refresh();
                }
                onCommitRequested: barPage.commitBarMacTint()
            }
        }
    }

    Demo.SettingsGroup {
        title: I18n.tr("Status indicators")
        backgroundColor: colors.card

        Demo.SettingsItem {
            title: I18n.tr("Maximized window controls on top bar")
            description: I18n.tr("Host traffic-light buttons on the top bar when maximized, following the left/right window button position")

            Controls.SettingsSwitch {
                checked: barPage.barMaximizedControls
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarMaximizedControls(checked);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Clock position")
            description: I18n.tr("Place the top bar clock on the left, center, or right side")

            Controls.SettingsNavBar {
                objectName: "bar-clock-position-picker"
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: [
                    {
                        id: "left",
                        label: I18n.tr("Left")
                    },
                    {
                        id: "center",
                        label: I18n.tr("Center")
                    },
                    {
                        id: "right",
                        label: I18n.tr("Right")
                    }
                ]
                itemWidthOverride: 60
                currentIndex: barPage.barClockPosition === "left" ? 0
                    : (barPage.barClockPosition === "center" ? 1 : 2)
                onSelectionChanged: function (index) {
                    barPage.setBarClockPosition(index === 0 ? "left" : (index === 1 ? "center" : "right"));
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Clock format")
            description: I18n.tr("Choose how date and time appear on the top bar")

            Controls.SettingsSelect {
                textRole: "label"
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: [
                    { id: "time", label: I18n.tr("Time only (07:45)") },
                    { id: "weekday_time", label: I18n.tr("Weekday + Time (Fri 07:45)") },
                    { id: "date_time", label: I18n.tr("Date + Time (Dec 4 07:45)") },
                    { id: "full", label: I18n.tr("Full (Dec 4 Fri 07:45)") },
                    { id: "iso", label: I18n.tr("Short date (12/04 07:45)") }
                ]
                currentIndex: Math.max(0, barPage.barClockFormats.indexOf(barPage.barClockFormat))
                onSelectionChanged: function (index) {
                    barPage.setBarClockFormat(index);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Show seconds in clock")
            description: I18n.tr("Display HH:mm:ss instead of HH:mm on the top bar")

            Controls.SettingsSwitch {
                checked: barPage.barShowSeconds
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarShowSeconds(checked);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Show CPU temperature")
            description: I18n.tr("Display live CPU temperature summary on the top bar")

            Controls.SettingsSwitch {
                checked: barPage.barShowCpuTemperature
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarShowCpuTemperature(checked);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Show network speed")
            description: I18n.tr("Display live upload and download rates on the top bar")

            Controls.SettingsSwitch {
                checked: barPage.barShowNetworkTraffic
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarShowNetworkTraffic(checked);
                }
            }
        }
    }

    Demo.SettingsGroup {
        title: I18n.tr("Top bar lyrics")
        backgroundColor: colors.card

        Demo.SettingsItem {
            title: I18n.tr("Show lyrics in top bar")
            description: I18n.tr("Display synchronized playback lyrics seamlessly inside the top bar")

            Controls.SettingsSwitch {
                checked: barPage.barShowLyrics
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarShowLyrics(checked);
                }
            }
        }

        Demo.SettingsItem {
            visible: barPage.barShowLyrics
            title: I18n.tr("Lyrics position")
            description: I18n.tr("Place top bar lyrics left, centered, or right near the center of the bar")

            Controls.SettingsNavBar {
                objectName: "bar-lyrics-position-picker"
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: [
                    { id: "left", label: I18n.tr("Left") },
                    { id: "center", label: I18n.tr("Center") },
                    { id: "right", label: I18n.tr("Right") }
                ]
                itemWidthOverride: 60
                currentIndex: barPage.barLyricsPosition === "left" ? 0
                    : (barPage.barLyricsPosition === "right" ? 2 : 1)
                onSelectionChanged: function (index) {
                    barPage.setBarLyricsPosition(index === 0 ? "left" : (index === 2 ? "right" : "center"));
                }
            }
        }

        Demo.SettingsItem {
            visible: barPage.barShowLyrics
            title: I18n.tr("Bar playback controls")
            description: I18n.tr("Choose whether playback buttons reveal on hover or stay visible beside lyrics")

            Controls.SettingsNavBar {
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: [
                    { id: "hover", label: I18n.tr("Reveal on hover") },
                    { id: "always", label: I18n.tr("Always visible") }
                ]
                itemWidthOverride: 96
                currentIndex: barPage.barLyricsControlsMode === "always" ? 1 : 0
                onSelectionChanged: function (index) {
                    barPage.setBarLyricsControlsMode(index === 1 ? "always" : "hover");
                }
            }
        }

        Demo.SettingsItem {
            visible: barPage.barShowLyrics
            title: I18n.tr("Lyrics font")
            description: I18n.tr("Choose a dedicated font family for top bar lyrics")

            Controls.SettingsSelect {
                textRole: "label"
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: barPage.barLyricsFontModel
                currentIndex: {
                    if (!barPage.barLyricsFontFamily) return 0;
                    for (let i = 1; i < barPage.barLyricsFontModel.length; ++i) {
                        if (barPage.barLyricsFontModel[i].id === barPage.barLyricsFontFamily)
                            return i;
                    }
                    return 0;
                }
                onSelectionChanged: function (index) {
                    barPage.setBarLyricsFontFamily(index);
                }
            }
        }

        Demo.SettingsItem {
            visible: barPage.barShowLyrics
            title: I18n.tr("Lyrics font size")
            description: I18n.tr("Adjust the text size of top bar lyrics")

            Controls.SettingsSelect {
                textRole: "label"
                colors: barPage.colors
                materialForm: barPage.materialForm
                model: barPage.barLyricsFontSizes.map(function (sz) {
                    return { id: sz, label: sz + " px" };
                })
                currentIndex: {
                    const idx = barPage.barLyricsFontSizes.indexOf(barPage.barLyricsFontSize);
                    return idx >= 0 ? idx : 2;
                }
                onSelectionChanged: function (index) {
                    barPage.setBarLyricsFontSize(index);
                }
            }
        }

        Demo.SettingsItem {
            visible: barPage.barShowLyrics
            title: I18n.tr("Fetch missing lyrics online")
            description: I18n.tr("Automatically complete lyrics via LRCLIB / AMLL when the player does not provide them")

            Controls.SettingsSwitch {
                checked: barPage.barLyricsOnlineFetch
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setBarLyricsOnlineFetch(checked);
                }
            }
        }

        Demo.SettingsItem {
            title: I18n.tr("Show floating desktop lyrics")
            description: I18n.tr("Display the movable floating lyrics card on the desktop")

            Controls.SettingsSwitch {
                checked: barPage.desktopLyricsEnabled
                accentColor: colors.role("primary", "#0a84ff")
                trackColor: colors.divider
                onToggled: function (checked) {
                    barPage.setDesktopLyricsEnabled(checked);
                }
            }
        }
    }

    Text {
        Layout.fillWidth: true
        Layout.leftMargin: 13
        Layout.rightMargin: 13
        visible: barPage.errorText.length > 0
        text: barPage.errorText
        color: "#ff453a"
        font.pixelSize: 12
        wrapMode: Text.Wrap
    }
}
