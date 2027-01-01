import Kos.Demo as Demo
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as Platform
import QtQuick.Layouts
import QtQuick.Window
import "../../../shared/qml/controls" as LiquidControls
import "../../../shared/qml/foundation" as Foundation
import "../../../shared/qml/foundation/SplashBackgroundPolicy.mjs" as SplashBackgroundPolicy
import "../../../shared/qml/i18n"
import "../components" as Controls

ColumnLayout {
    id: themePage
    required property var colors
    property bool materialForm: false
    required property var glassStyles
    signal shellStyleObserved(string style)
    signal materialSeedObserved(string seed)
    signal fontsRequested()
    signal customThemesRequested()

    Layout.fillWidth: true
    spacing: 12

    property var bridge: null
    property bool reduceMotion: false
    property int startupRevealDuration: 1500
    // The login splash's optional background picture. The Shell persists both
    // fields in the appearance config; its separate splash instance reads the
    // same file before this window exists.
    property string splashBackgroundMode: "solid"
    property string splashBackgroundImage: ""
    readonly property string splashImageName: {
        const path = splashBackgroundImage;
        return path.slice(path.lastIndexOf("/") + 1);
    }
    // Offered durations. AppearanceConfigService accepts anything in
    // 800..2000 and rounds to whole milliseconds.
    // 800 is not offered as a fresh choice, but legacy configs clamp to it and
    // should still show their real value.
    readonly property var startupRevealOptions: [800, 1000, 1200, 1500, 1800]
    // A value saved before this list existed may not be an option; fall back to
    // the default entry instead of an out-of-range index.
    function revealDurationIndex() {
        const index = startupRevealOptions.indexOf(startupRevealDuration)
        return index >= 0 ? index : startupRevealOptions.indexOf(1500)
    }
    property string shellStyle: "macos"
    // Material's colour source, mirrored from the Shell so the segmented
    // control reflects what is actually applied.
    property string materialColorScheme: "monet"
    // Name of the traditional swatch the accent resolved to, shown as
    // feedback so "中国传统色" is legible rather than abstract.
    property string materialAccentName: ""
    // Representative swatches per colour source, straight from the Shell
    // (materialColorSwatches on the snapshot). Each entry is
    // {id, colors: [#rrggbb, ...]}; empty until a wallpaper seed exists.
    property var colorSchemes: []
    property string errorText: ""
    // 界面语言持久值（auto / zh-CN / pt-BR / ru-RU / en），经 i18n-settings IPC 由 Shell
    // 持有与落盘；"auto" 的本地解析在 onI18nSnapshotChanged 里做。
    property string language: "auto"
    readonly property var styles: [
        {
            id: "macos",
            name: "macOS",
            feature: "LIQUID GLASS",
            description: I18n.tr("Floating Dock, translucent top bar and softer large-radius components"),
            accent: "#0a84ff"
        },
        {
            id: "material",
            name: "Material Design",
            feature: "MONET TONAL",
            description: I18n.tr("Tonal surfaces, state indicators and standardized hierarchy with motion"),
            accent: "#6750a4"
        }
    ]

    function isValidStyle(style) {
        return style === "windows12" || style === "macos" || style === "material";
    }

    function isValidMaterialColorScheme(scheme) {
        return scheme === "monet" || scheme === "chinese" || scheme === "japanese";
    }

    function schemeName(id) {
        return id === "chinese" ? I18n.tr("Chinese traditional colors") : (id === "japanese" ? I18n.tr("Japanese palettes") : I18n.tr("Monet colors"));
    }

    // One accent per source, so the selected card reads at a glance the way
    // the style gallery's cards do.
    function schemeAccent(id) {
        return id === "chinese" ? "#c3272b" : (id === "japanese" ? "#bc64a4" : "#6750a4");
    }

    function applyState(state) {
        if (!state || !isValidStyle(state.shellStyle))
            return;
        reduceMotion = state.reduceMotion === true;
        // Settings shares AppTheme with its own controls; apply the
        // desktop-wide preference here so this window stops animating too.
        Foundation.AppTheme.reduceMotion = reduceMotion;
        startupRevealDuration = Number(state.startupRevealDuration ?? 1500);
        splashBackgroundMode =
            SplashBackgroundPolicy.isValidBackgroundMode(state.splashBackgroundMode)
                ? state.splashBackgroundMode : "solid";
        splashBackgroundImage = String(state.splashBackgroundImage ?? "");
        shellStyle = state.shellStyle;
        // The window palette follows the same style. ControlForm is NOT
        // assigned here: reading themePage.materialForm before this line would
        // hand the shared controls the previous style. Both
        // DisplaySettingsPage instances re-apply the form from their own
        // fresh isMaterialDesign, and selectStyle() calls them right after.
        themePage.shellStyleObserved(shellStyle);
        if (isValidMaterialColorScheme(state.materialColorScheme))
            materialColorScheme = state.materialColorScheme;
        materialAccentName = String(state.materialAccentName ?? "");
        // The Shell owns the scheme and sends previews; the page never
        // evaluates colours itself. The swatches cross the C++ bridge as a
        // JSON string (see the Shell side for why); parsing here keeps the
        // bridge free of nested-type conversion.
        let parsed = [];
        try {
            parsed = JSON.parse(state.materialColorSwatches || "[]");
        } catch (error) {
            parsed = [];
            console.warn("[Settings] colour swatches unreadable: " + error);
        }
        colorSchemes = parsed;
        // The accent the shell derived from the wallpaper is enough to
        // rebuild the same Material 3 roles in this window.
        themePage.materialSeedObserved(parsed.length > 0 && parsed[0].colors && parsed[0].colors.length > 0 ? String(parsed[0].colors[0]) : "");
        errorText = "";
    }

    function refresh() {
        if (!bridge) {
            errorText = I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.appearanceSnapshot();
    }

    function selectStyle(style) {
        if (!bridge || !isValidStyle(style)) {
            errorText = bridge ? I18n.tr("Unknown theme shape") : I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.updateShellStyle(style);
    }

    // Only the Material shell style reads the colour source; switching it
    // is still sent for every style so the stored preference survives a
    // detour through macOS or Windows 12.
    function selectMaterialColorScheme(scheme) {
        if (!bridge || !isValidMaterialColorScheme(scheme)) {
            errorText = bridge ? I18n.tr("Unknown palette source") : I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.updateMaterialColorScheme(scheme);
    }

    function isValidLanguage(lang) {
        return lang === "zh-CN" || lang === "pt-BR" || lang === "ru-RU" || lang === "en" || lang === "auto"
    }

    function setLanguage(lang) {
        if (!bridge || !isValidLanguage(lang)) {
            errorText = bridge ? I18n.tr("Unknown language") : I18n.tr("The Settings bridge has not been built");
            return;
        }
        bridge.updateLanguage(lang);
    }

    function isValidSplashBackgroundMode(mode) {
        return SplashBackgroundPolicy.isValidBackgroundMode(mode);
    }

    function setSplashBackgroundMode(mode) {
        if (!bridge || !isValidSplashBackgroundMode(mode))
            return;
        bridge.updateSplashBackgroundMode(mode);
    }

    Connections {
        target: themePage.bridge
        enabled: themePage.bridge !== null
        function onAppearanceSnapshotChanged(state) {
            themePage.applyState(state);
            themeMaterialSettings.applyState(state);
            globalAppearanceSettings.applyState(state);
            if (themePage.bridge.lastError)
                themePage.errorText = I18n.tr(themePage.bridge.lastError);
        }
    }

    Connections {
        target: themePage.bridge
        enabled: themePage.bridge !== null
        function onI18nSnapshotChanged(state) {
            if (state && state.language !== undefined && state.language !== "") {
                themePage.language = String(state.language);
                // "auto" 只作为持久值：生效语言由 shell 解析后同步回来时
                // 已经是具体值；这里在本地也解析一份（同一实现），保证立即生效。
                I18n.language = themePage.language === "auto" ? I18n.systemDefault() : themePage.language;
            }
        }
    }

    Component.onCompleted: {
        refresh();
        if (bridge)
            bridge.i18nSnapshot();
    }

    // Picks the picture the login splash paints. The bridge converts the
    // dialog's URL to a local path; the Shell validates and persists it, and
    // switches the splash mode to "image" in the same save.
    Platform.FileDialog {
        id: splashImageDialog
        title: I18n.tr("Choose splash image")
        fileMode: Platform.FileDialog.OpenFile
        nameFilters: [I18n.tr("Images (*.jpg *.jpeg *.png *.webp *.bmp *.avif)")]
        onAccepted: {
            if (themePage.bridge
                    && typeof themePage.bridge.updateSplashBackgroundImage === "function")
                themePage.bridge.updateSplashBackgroundImage(selectedFile.toString());
        }
    }

    // Existing appearance adapter retains preview/commit/cancel and confirmed state.
    DisplaySettingsPage {
        id: themeMaterialSettings
        visible: false
        colors: themePage.colors
        materialForm: themePage.materialForm
        bridge: themePage.bridge
        glassStyles: themePage.glassStyles
        suppressInitialRequest: true
        showSystemAppearance: false
        showGlassMaterial: false
        showIconAppearance: false
        onShellStyleObserved: style => themePage.shellStyleObserved(style)
    }


    Controls.SettingsGroup {
        title: I18n.tr("Interface shape")
        backgroundColor: colors.card
        Item {
            Layout.fillWidth: true
            implicitHeight: 158
            RowLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 12
                Repeater {
                    model: themePage.styles
                    AbstractButton {
                        id: choice
                        required property int index
                        required property var modelData
                        objectName: "settingsShapeChoice" + index
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        Layout.fillHeight: true
                        hoverEnabled: true
                        Accessible.name: modelData.name
                        Accessible.role: Accessible.RadioButton
                        Accessible.checked: themePage.shellStyle === modelData.id
                        onClicked: themePage.selectStyle(modelData.id)
                        background: Rectangle {
                            radius: 10
                            color: choice.hovered ? Demo.AppTheme.withAlpha(Demo.AppTheme.text, .025) : "transparent"
                            border.width: themePage.shellStyle === choice.modelData.id || choice.visualFocus ? 2 : 0
                            border.color: Demo.AppTheme.accent
                        }
                        contentItem: ColumnLayout {
                            spacing: 6
                            Demo.SettingsAppearancePreview {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: 64
                                Layout.margins: 10
                                Layout.bottomMargin: 0
                                objectName: "settingsAppearancePreview" + choice.index
                                form: choice.modelData.id
                                windowTitle: I18n.tr("Settings")
                                settingTitle: I18n.tr("Appearance")
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.leftMargin: 12
                                Layout.bottomMargin: 10
                                text: choice.modelData.name
                                color: Demo.AppTheme.text
                                font.pixelSize: Foundation.AppTheme.px(13)
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }
        Controls.SettingsItem {
            visible: themePage.shellStyle === "material"
            title: I18n.tr("Theme palette")
            description: themePage.materialAccentName ? I18n.tr("Current seed color: ") + themePage.materialAccentName : I18n.tr("Material You: derive the whole palette from the wallpaper hue")
            Controls.SettingsSelect {
                textRole: "label"
                colors: themePage.colors
                materialForm: themePage.materialForm
                model: ["monet", "chinese", "japanese"].map(id => ({
                            id: id,
                            label: themePage.schemeName(id)
                        }))
                currentIndex: ["monet", "chinese", "japanese"].indexOf(themePage.materialColorScheme)
                onSelectionChanged: index => themePage.selectMaterialColorScheme(model[index].id)
            }
        }
        Controls.SettingsItem {
            visible: themePage.shellStyle !== "material"
            title: I18n.tr("Material style")
            Controls.SettingsSelect {
                objectName: "themeMaterialStyleSelect"
                textRole: "label"
                colors: themePage.colors
                materialForm: themePage.materialForm
                model: themePage.glassStyles.options
                currentIndex: Math.max(0, themePage.glassStyles.indexOf(themeMaterialSettings.glassStyle))
                onSelectionChanged: index => themeMaterialSettings.setGlassStyle(index)
            }
        }
        Controls.SettingsItem {
            title: I18n.tr(themePage.shellStyle === "material" ? "Background blur" : "Blur strength")
            Text {
                text: themeMaterialSettings.percentage(themeMaterialSettings.blurStrength)
                color: colors.secondaryText
                font.pixelSize: Foundation.AppTheme.px(11)
            }
            Controls.SettingsSlider {
                accentColor: colors.accent
                trackColor: colors.divider
                value: themeMaterialSettings.blurStrength
                onPreviewChanged: value => themeMaterialSettings.previewBlur(value)
                onCommitRequested: themeMaterialSettings.commitBlur()
                onCanceled: {
                    themeMaterialSettings.blurDirty = false;
                    themeMaterialSettings.refresh();
                }
            }
        }
        Controls.SettingsItem {
            visible: themePage.shellStyle !== "material"
            title: I18n.tr("Liquid strength")
            Text {
                text: themeMaterialSettings.percentage(themeMaterialSettings.liquidStrength)
                color: colors.secondaryText
                font.pixelSize: Foundation.AppTheme.px(11)
            }
            Controls.SettingsSlider {
                accentColor: colors.accent
                trackColor: colors.divider
                value: themeMaterialSettings.liquidStrength
                onPreviewChanged: value => themeMaterialSettings.previewLiquid(value)
                onCommitRequested: themeMaterialSettings.commitLiquid()
                onCanceled: {
                    themeMaterialSettings.liquidDirty = false;
                    themeMaterialSettings.refresh();
                }
            }
        }
    }

    Controls.SettingsGroup {
        title: I18n.tr("Desktop arrival")
        backgroundColor: colors.card
        Controls.SettingsItem {
            title: I18n.tr("Reduce motion")
            description: I18n.tr("Reduce animations across the desktop, including the login arrival")
            Controls.SettingsSwitch {
                objectName: "startupReduceMotion"
                checked: themePage.reduceMotion
                enabled: themePage.bridge !== null
                accentColor: colors.accent
                trackColor: colors.divider
                onToggled: checked => {
                    Foundation.AppTheme.reduceMotion = checked;
                    themePage.bridge.updateStartupMotion(checked, themePage.startupRevealDuration);
                }
            }
        }
        Controls.SettingsItem {
            title: I18n.tr("Arrival duration")
            Controls.SettingsSelect {
                objectName: "startupRevealDuration"
                colors: themePage.colors
                materialForm: themePage.materialForm
                enabled: themePage.bridge !== null && !themePage.reduceMotion
                textRole: "label"
                model: themePage.startupRevealOptions.map(ms => ({label: ms + " ms"}))
                currentIndex: themePage.revealDurationIndex()
                onSelectionChanged: index => themePage.bridge.updateStartupMotion(
                    themePage.reduceMotion, themePage.startupRevealOptions[index])
            }
        }
        Controls.SettingsItem {
            title: I18n.tr("Splash background")
            description: I18n.tr("Solid follows the light or dark appearance; an image is shown full screen while the desktop loads")
            Controls.SettingsSelect {
                objectName: "splashBackgroundModeSelect"
                colors: themePage.colors
                materialForm: themePage.materialForm
                enabled: themePage.bridge !== null
                textRole: "label"
                model: [
                    { id: "solid", label: I18n.tr("Solid color") },
                    { id: "image", label: I18n.tr("Image") }
                ]
                currentIndex: Math.max(0, model.findIndex(function(option) {
                    return option.id === themePage.splashBackgroundMode
                }))
                onSelectionChanged: function(index) {
                    themePage.setSplashBackgroundMode(model[index].id)
                }
            }
        }
        Controls.SettingsItem {
            title: I18n.tr("Splash image")
            description: themePage.splashImageName.length > 0
                ? themePage.splashImageName
                : I18n.tr("No image chosen; the solid background stays until one is picked")
            Controls.SettingsTextButton {
                objectName: "splashImageChooser"
                label: I18n.tr("Choose image…")
                colors: themePage.colors
                enabled: themePage.bridge !== null
                onClicked: splashImageDialog.open()
            }
        }
    }

    DisplaySettingsPage {
        id: globalAppearanceSettings
        colors: themePage.colors
        materialForm: themePage.materialForm
        bridge: themePage.bridge
        glassStyles: themePage.glassStyles
        suppressInitialRequest: true
        showSystemAppearance: true
        showGlassMaterial: false
        showIconAppearance: true
        showSpatialWallpaper: false
        onShellStyleObserved: style => themePage.shellStyleObserved(style)
    }

    WidgetAppearanceSection {
        colors: themePage.colors
        materialForm: themePage.materialForm
        bridge: themePage.bridge
        suppressInitialRequest: true
    }
    Controls.SettingsGroup {
        backgroundColor: colors.card
        Controls.SettingsItem {
            objectName: "theme-language-entry"
            title: I18n.tr("Language")
            description: I18n.tr("Switch the interface language; applies live.")
            Controls.SettingsSelect {
                textRole: "label"
                colors: themePage.colors
                materialForm: themePage.materialForm
                model: [
                    { id: "auto", label: I18n.tr("Follow system") },
                    { id: "zh-CN", label: "简体中文" },
                    { id: "en", label: "English" },
                    { id: "pt-BR", label: "Português (Brasil)" },
                    { id: "ru-RU", label: "Русский" }
                ]
                currentIndex: Math.max(0, model.findIndex(function(option) {
                    return option.id === themePage.language
                }))
                onSelectionChanged: function(index) {
                    themePage.setLanguage(model[index].id)
                }
            }
        }
    }
    Controls.SettingsGroup {
        backgroundColor: themePage.colors.card
        // Installed KDE themes live on their own page, like Fonts: the grid and
        // its two import rows would otherwise push every other Theme setting
        // far down this page.
        Controls.SettingsItem {
            id: customThemesEntry
            minimumRowHeight: 36
            allowStacking: false
            objectName: "theme-custom-themes-entry"
            title: I18n.tr("Themes & icon packs")
            titleColor: themePage.colors.primaryText
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.onPressAction: themePage.customThemesRequested()
            Keys.onReturnPressed: themePage.customThemesRequested()
            Keys.onEnterPressed: themePage.customThemesRequested()
            Keys.onSpacePressed: themePage.customThemesRequested()
            property Item pointer: MouseArea {
                parent: customThemesEntry
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: themePage.customThemesRequested()
            }
            Demo.VectorIcon {
                objectName: "theme-custom-themes-chevron"
                name: "chevron"
                rotation: -90
                size: 14
                color: themePage.colors.secondaryText
                Layout.minimumWidth: 16
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
            }
        }
        Controls.SettingsItem {
            id: fontsEntry
            minimumRowHeight: 36
            allowStacking: false
            objectName: "theme-fonts-entry"
            title: I18n.tr("Fonts")
            titleColor: themePage.colors.primaryText
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.onPressAction: themePage.fontsRequested()
            Keys.onReturnPressed: themePage.fontsRequested()
            Keys.onEnterPressed: themePage.fontsRequested()
            Keys.onSpacePressed: themePage.fontsRequested()
            property Item pointer: MouseArea {
                parent: fontsEntry
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: themePage.fontsRequested()
            }
            Demo.VectorIcon {
                objectName: "theme-fonts-chevron"
                name: "chevron"
                rotation: -90
                size: 14
                color: themePage.colors.secondaryText
                Layout.minimumWidth: 16
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
            }
        }
    }
    Text {
        Layout.fillWidth: true
        visible: themePage.errorText.length > 0
        text: themePage.errorText
        color: "#ff453a"
        font.pixelSize: Foundation.AppTheme.px(10)
        wrapMode: Text.Wrap
    }
}
