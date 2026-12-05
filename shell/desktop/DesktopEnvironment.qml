import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import "../shared/qml/i18n"
import "../shared/qml/foundation" as Foundation
import qs.desktop.modules.bar
import qs.desktop.modules.dock
import qs.desktop.modules.quicksearch
import qs.desktop.modules.notifications
import qs.desktop.modules.applauncher
import qs.desktop.modules.deskcenter
import qs.desktop.modules.wallpaper
import qs.desktop.modules.overview
import qs.desktop.modules.stage
import qs.desktop.modules.common
import qs.desktop.modules.platform
import qs.desktop.modules.shortcuts
import qs.desktop.modules.weather
import qs.desktop.modules.inputmethod

Item {
    id: shell

    // "Reduce animations" is a desktop-wide preference. Most shared controls
    // read it from AppTheme, which nothing else in the Shell process binds, so
    // those surfaces silently ignored the setting without this.
    Binding {
        target: Foundation.AppTheme
        property: "reduceMotion"
        value: AppearanceConfigService.reduceMotion
        restoreMode: Binding.RestoreNone
    }

    // I18nService is a QML singleton, so nothing applies the persisted UI
    // language unless it is touched. Touch it here, in the first property
    // binding: root bindings are evaluated before the children below are
    // created, and several surfaces build their I18n.tr() strings once while
    // they are created (e.g. the Dock's trash menu in Component.onCompleted),
    // so a later application would leave those in the system locale. The
    // singleton reads its state file synchronously and applies the saved
    // language while it is built, so the first frame is already translated.
    // Without this the desktop started in the system locale and only flipped
    // when Settings first called the i18n-settings IPC below — which looked
    // like the language changing on every update restart.
    readonly property string _uiLanguage: I18nService.language

    IpcHandler {
        target: "notification-settings"
        function snapshot(): string {
            return JSON.stringify({ready: NotificationPolicyService.ready,
                sources: NotificationPolicyService.sources, blockedKeys: NotificationPolicyService.blockedKeys,
                doNotDisturbEnabled: NotificationPolicyService.doNotDisturbEnabled,
                bannersEnabled: NotificationPolicyService.bannersEnabled,
                soundEnabled: NotificationPolicyService.soundEnabled,
                historyEnabled: NotificationPolicyService.historyEnabled,
                showPreview: NotificationPolicyService.showPreview,
                showNotificationBadges: ConfigService.showNotificationBadges,
                saveError: NotificationPolicyService.saveError})
        }
        function setPreference(key: string, value: bool): string {
            if (key === "showNotificationBadges" && NotificationPolicyService.ready)
                ConfigService.updateNotificationBadgeVisibility(value)
            else NotificationPolicyService.setPreference(key, value)
            return snapshot()
        }
        function setBlocked(key: string, blocked: bool): string {
            NotificationPolicyService.setBlocked(key, blocked)
            return snapshot()
        }
    }

    // Settings edits the Quickshell-owned image and presentation preferences
    // through a narrow endpoint. Plasma remains a first-run source only.
    IpcHandler {
        target: "wallpaper-settings"

        function snapshot(): string {
            return JSON.stringify({
                image: WallpaperService.wallpaperUrl.toString(),
                wallpaperMode: WallpaperService.mode,
                themeId: WallpaperService.themeId,
                themeEconomical: WallpaperService.themeEconomical,
                themeAnimated: WallpaperService.themeAnimated,
                themeSpeed: WallpaperService.themeSpeed,
                themeParticleCount: WallpaperService.themeParticleCount,
                themeMotion: {
                    running: ThemeWallpaperService.running,
                    waiting: ThemeWallpaperService.idleDelay.running,
                    hasVisibleWindows: ThemeWallpaperService.hasVisibleWindows,
                    eligible: ThemeWallpaperService.idleEligible,
                    locked: ThemeWallpaperService.locked,
                    phase: ThemeWallpaperService.phase,
                    preview: ThemeWallpaperService.preview
                },
                previewActive: WallpaperPreviewService.active,
                previewImage: WallpaperPreviewService.image,
                previewMode: WallpaperPreviewService.mode,
                previewSelection: JSON.stringify(WallpaperPreviewService.selectedImages),
                previewCatalog: JSON.stringify(WallpaperPreviewService.imageCatalog),
                previewColors: JSON.stringify(WallpaperPreviewService.colorCatalog),
                previewInterval: WallpaperPreviewService.intervalMinutes,
                previewPending: WallpaperPreviewService.pending,
                previewError: WallpaperPreviewService.errorMessage,
                previewAvailable: WallpaperPreviewService.available,
                fitMode: WallpaperService.fitMode,
                transition: WallpaperService.transition,
                transitionOptions: JSON.stringify(WallpaperService.transitionOptions),
                slideshowImages: JSON.stringify(WallpaperService.slideshowImages),
                library: JSON.stringify(WallpaperService.library),
                slideshowEnabled: WallpaperService.slideshowEnabled,
                slideshowIntervalMinutes: WallpaperService.slideshowIntervalMinutes,
                slideshowFolder: WallpaperService.slideshowFolder,
                takeoverEnabled: WallpaperService.takeoverEnabled,
                takeoverPending: WallpaperService.takeoverPending,
                takeoverError: WallpaperService.errorMessage,
                takeoverAvailable: WallpaperService.takeoverAvailable,
                spatialResources: {
                    available: SpatialResourceService.available,
                    enabled: SpatialResourceService.enabled,
                    ready: SpatialResourceService.modelsReady,
                    busy: SpatialResourceService.busy,
                    checking: SpatialResourceService.checking,
                    stage: SpatialResourceService.stage,
                    progress: SpatialResourceService.progress,
                    error: SpatialResourceService.errorMessage,
                    modelBytes: SpatialResourceService.modelBytes,
                    generatedBytes: SpatialResourceService.generatedBytes
                },
                spatialEnabled: AppearanceConfigService.spatialWallpaperEnabled,
                spatialReady: SpatialWallpaperService.ready,
                spatialMotion: {
                    running: SpatialWallpaperService.motionRunning,
                    waiting: SpatialWallpaperService.motion.idleDelay.running,
                    hasVisibleWindows: SpatialWallpaperService.motion.hasVisibleWindows,
                    eligible: SpatialWallpaperService.motion.idleEligible,
                    locked: SpatialWallpaperService.motion.locked
                },
                spatialPrepared: SpatialWallpaperService.prepared,
                spatialBusy: SpatialWallpaperService.requestInFlight,
                spatialPreparing: SpatialWallpaperService.preparationRequested,
                spatialError: SpatialWallpaperService.errorMessage,
            })
        }

        function previewImage(path: string, images: string): string {
            WindowService.minimizeAllWindows()
            WallpaperPreviewService.begin(path, images)
            return snapshot()
        }

        function previewSession(path: string, session: string): string {
            if (WallpaperPreviewService.beginSession(path, session))
                WindowService.minimizeAllWindows()
            return snapshot()
        }

        function setPreviewThumbnails(thumbnails: string): string {
            if (WallpaperPreviewService.active)
                WallpaperPreviewService.setThumbnails(thumbnails)
            return snapshot()
        }

        function setTransitionOptions(options: string): string {
            WallpaperService.setTransitionOptions(options)
            return snapshot()
        }

        function chooseTheme(id: string): string {
            WallpaperService.chooseTheme(id)
            return snapshot()
        }
        function setThemeEconomical(enabled: bool): string {
            WallpaperService.setThemeEconomical(enabled)
            return snapshot()
        }

        function setThemeMotion(animated: bool, speed: real, count: int): string {
            WallpaperService.setThemeMotion(animated, speed, count)
            return snapshot()
        }

        function chooseImage(path: string): string {
            if (path.indexOf("/wallpaper-colors/") >= 0)
                AppearanceConfigService.updateSpatialWallpaperEnabled(false)
            WallpaperService.chooseImage(path, true)
            return snapshot()
        }

        // 图集增删已迁移到 settings 本地托管目录(GNOME 模式),shell 只剩
        // 应用/预览/轮播等展示职责;library 字段保留在快照里供旧数据一次性
        // 迁移读取。

        function chooseColor(path: string): string {
            if (WallpaperPreviewService.chooseColor(path)) return snapshot()
            AppearanceConfigService.updateSpatialWallpaperEnabled(false)
            WallpaperService.chooseImage(path, true)
            return snapshot()
        }

        function setTakeoverEnabled(enabled: bool): string {
            if (!enabled && AppearanceConfigService.spatialWallpaperEnabled)
                AppearanceConfigService.updateSpatialWallpaperEnabled(false)
            WallpaperService.setTakeoverEnabled(enabled)
            return snapshot()
        }

        function setFitMode(mode: string): string {
            WallpaperService.setFitMode(mode)
            return snapshot()
        }

        function setTransition(style: string): string {
            WallpaperService.setTransition(style)
            return snapshot()
        }

        function setSlideshow(enabled: bool, minutes: int, images: string,
                              folder: string): string {
            if (WallpaperService.setSlideshow(enabled, minutes, images, folder)
                    && enabled)
                AppearanceConfigService.updateSpatialWallpaperEnabled(false)
            return snapshot()
        }

        function setSpatialEnabled(enabled: bool): string {
            if (enabled) {
                SpatialWallpaperService.prepareForEnable()
                return snapshot()
            }
            SpatialWallpaperService.cancelPreparation()
            AppearanceConfigService.updateSpatialWallpaperEnabled(enabled)
            return snapshot()
        }

        function initializeSpatialService(): string {
            SpatialResourceService.initialize()
            return snapshot()
        }
        function disableSpatialService(): string {
            SpatialResourceService.disable()
            return snapshot()
        }
        function cancelSpatial(): string {
            SpatialWallpaperService.cancelActivation()
            SpatialResourceService.cancel()
            return snapshot()
        }
        function inspectSpatialService(): string {
            SpatialResourceService.inspect()
            return snapshot()
        }
        function clearSpatialCache(kind: string): string {
            SpatialResourceService.clear(kind)
            return snapshot()
        }

        function prepareSpatial(): string {
            SpatialWallpaperService.prepareForEnable()
            return snapshot()
        }
    }

    readonly property bool barIntegratedWithDock:
        AppearanceConfigService.barIntegratedWithDock

    Component {
        id: integratedBarStatus
        BarStatusArea {
            dockHosted: true
            dockEdge: ConfigService.position
        }
    }

    // Theme watching is non-visual and only loads a tiny FileView. The
    // AppLauncher and its icon grid remain lazy.
    //
    // ShortcutsService is a QML singleton, so it only instantiates on first
    // access — and nothing else touches it during startup. Touch it here so
    // the global shortcuts are registered on every Shell start (self-heal);
    // An unavailable platform fails the write immediately; ShortcutsService
    // publishes again once its config is ready and the transport reconnects.
    Component.onCompleted: {
        StartupReveal.initialize()
        IconThemeReloadService.initialize()
        // Watch kdeglobals so 使用系统字体 follows a font changed in System
        // Settings without restarting the shell, and so the first value is
        // available before any surface binds its family.
        SystemFontService.initialize()
        ShortcutsService.applyToPlatform()
        // Warm the theme pack scan at startup: a persisted pack themeId is
        // validated against installed packs on every shell start, and the
        // scan should not wait for the wallpaper settings to be opened.
        ThemePackService.rescan()
        // Touch the lock screen feed so it exists on every shell start, not
        // only when a widget happens to reference WeatherService: the lock
        // screen cannot read anything the shell does not write out for it.
        LockScreenFeedService.initialize()
        if (shell.barIntegratedWithDock)
            WorkspaceLayoutService.clearBar(ScreenLifecycle.activeScreen)
    }

    onBarIntegratedWithDockChanged: {
        if (shell.barIntegratedWithDock)
            WorkspaceLayoutService.clearBar(ScreenLifecycle.activeScreen)
    }

    // The standalone Settings app is intentionally not allowed to import a
    // desktop module. This narrow IPC endpoint is its only Dock write path.
    IpcHandler {
        target: "dock-settings"

        function snapshot(): string {
            const theme = ConfigService.isValidTheme(ConfigService.theme)
                ? ConfigService.theme : "dark"
            const position = ConfigService.isValidPosition(ConfigService.position)
                ? ConfigService.position : "bottom"
            const iconMode = ConfigService.isValidIconMode(ConfigService.iconMode)
                ? ConfigService.iconMode : "color"
            const visibilityMode = ConfigService.isValidVisibilityMode(ConfigService.visibilityMode)
                ? ConfigService.visibilityMode : "always"
            const windowGrouping = ConfigService.isValidWindowGrouping(ConfigService.windowGrouping)
                ? ConfigService.windowGrouping : "grouped"
            const dockStyle = ConfigService.isValidDockStyle(ConfigService.dockStyle)
                ? ConfigService.dockStyle : "floating"
            const contentStyle = ConfigService.isValidContentStyle(ConfigService.contentStyle)
                ? ConfigService.contentStyle : "compact"
            const infoCardMode = ConfigService.isValidInfoCardMode(ConfigService.infoCardMode)
                ? ConfigService.infoCardMode : "carousel"
            return JSON.stringify({
                baseHeight: ConfigService.baseHeight,
                theme: theme,
                position: position,
                dockStyle: dockStyle,
                contentStyle: contentStyle,
                // The one hover control uses the effective peak scale.
                hoverScale: ConfigService.effectiveHoverScale,
                infoCardMode: infoCardMode,
                infoCardAutoRotate: ConfigService.infoCardAutoRotate,
                infoCardOrder: JSON.stringify(ConfigService.infoCardOrder),
                iconMode: iconMode,
                iconOpacity: ConfigService.iconOpacity,
                iconTintColor: ConfigService.iconTintColor,
                visibilityMode,
                autoHideApps: ConfigService.autoHideApps,
                // Settings gets the same canonical identities as the Dock,
                // never the foreground scheduler's provider-specific classes.
                runningApps: WindowService.records.reduce((apps, record) => {
                    const id = record.identity?.desktopId || ""
                    if (id && !apps.some(app => app.appId === id))
                        apps.push({ appId: id, name: record.identity.name || id })
                    return apps
                }, []),
                windowGrouping,
                showLauncher: ConfigService.showLauncher,
                showTrash: ConfigService.showTrash,
                showNotificationBadges: ConfigService.showNotificationBadges,
                showRevealIndicator: ConfigService.showRevealIndicator,
            })
        }

        function updateLayout(height: real): string {
            ConfigService.updateLayout(height)
            return snapshot()
        }

        function updateNotificationBadgeVisibility(visible: bool): string {
            ConfigService.updateNotificationBadgeVisibility(visible)
            return snapshot()
        }

        function updateRevealIndicatorVisibility(visible: bool): string {
            ConfigService.updateRevealIndicatorVisibility(visible)
            return snapshot()
        }

        function updateBuiltinVisibility(id: string, visible: bool): string {
            ConfigService.updateBuiltinVisibility(id, visible)
            return snapshot()
        }

        function updatePosition(newPosition: string): string {
            ConfigService.updatePosition(newPosition)
            return snapshot()
        }

        function updateContentStyle(newStyle: string): string {
            ConfigService.updateContentStyle(newStyle)
            return snapshot()
        }

        function updateDockStyle(newStyle: string): string {
            ConfigService.updateDockStyle(newStyle)
            return snapshot()
        }

        function updateHoverScale(scale: real): string {
            ConfigService.updateHoverScale(scale)
            return snapshot()
        }

        function updateInfoCardMode(mode: string): string {
            ConfigService.updateInfoCardMode(mode)
            return snapshot()
        }

        function updateInfoCardAutoRotate(enabled: bool): string {
            ConfigService.updateInfoCardAutoRotate(enabled)
            return snapshot()
        }

        function updateInfoCardOrder(orderJson: string): string {
            try {
                ConfigService.updateInfoCardOrder(JSON.parse(orderJson))
            } catch (error) {
                console.warn("[DockSettings] invalid info card order: " + error)
            }
            return snapshot()
        }

        function updateTheme(theme: string): string {
            ConfigService.updateTheme(theme)
            return snapshot()
        }

        function updateIconMode(mode: string): string {
            ConfigService.updateIconMode(mode)
            return snapshot()
        }

        function updateIconOpacity(opacity: real): string {
            ConfigService.updateIconOpacity(opacity)
            return snapshot()
        }

        function updateIconTintColor(color: string): string {
            ConfigService.updateIconTintColor(color)
            return snapshot()
        }

        function updateVisibilityMode(mode: string): string {
            ConfigService.updateVisibilityMode(mode)
            return snapshot()
        }

        function updateAutoHideApp(appId: string, enabled: bool): string {
            const accepted = ConfigService.updateAutoHideApp(appId, enabled)
            const state = JSON.parse(snapshot())
            if (!accepted)
                state.error = "Dock app auto-hide request failed"
            return JSON.stringify(state)
        }

        function updateWindowGrouping(mode: string): string {
            ConfigService.updateWindowGrouping(mode)
            return snapshot()
        }

    }

    // Shell-wide appearance controls used by the standalone Settings app.
    // Blur/liquid values are synchronized only with the custom Glass effect,
    // never KDE's stock blur effect. shellStyle selects semantic shape tokens.
    // Activate-or-launch endpoint for remote surfaces (the Settings app's
    // KDE settings link): a running window is raised via the same identity
    // machinery the Dock uses, a stopped app is launched. Unlike the Dock's
    // click flow, an already-focused app is never minimized here.
    IpcHandler {
        target: "app-launch"

        function open(id: string): string {
            const target = String(id || "").trim()
            if (!target) return "failed"
            const identity = AppIdentityService.resolve(target)
            const windows = WindowService.windowsForApp(identity.desktopId)
            if (windows.length > 0) {
                const mru = windows.reduce((a, b) =>
                    WindowService.lastActivatedAtOf(a.windowId)
                        >= WindowService.lastActivatedAtOf(b.windowId) ? a : b)
                WindowService.activateGroup(
                    windows.map(function(w) { return w.windowId }), mru.windowId)
                return "ok"
            }
            return AppActionService.launch(identity) ? "ok" : "failed"
        }
    }

    IpcHandler {
        target: "appearance-settings"

        function snapshot(): string {
            return JSON.stringify({
                globalBlurStrength: AppearanceConfigService.globalBlurStrength,
                globalLiquidStrength: AppearanceConfigService.globalLiquidStrength,
                glassStyle: AppearanceConfigService.glassStyle,
                // Every field of the active style's preset, because the Settings
                // debug page is the editor for them: a raw kwinrc write there is
                // reverted by the next effect sync. Preset units; Refraction is
                // 0..1 and becomes RefractionStrength 0..20 on the way to kwinrc.
                activePresetRefraction: AppearanceConfigService.activePresetRefraction,
                activePresetEdgeSize: AppearanceConfigService.activePresetEdgeSize,
                activePresetNormalPow: AppearanceConfigService.activePresetNormalPow,
                activePresetRGBFringing: AppearanceConfigService.activePresetRGBFringing,
                activePresetOffsetStrength: AppearanceConfigService.activePresetOffsetStrength,
                activePresetSoftness: AppearanceConfigService.activePresetSoftness,
                activePresetReflection: AppearanceConfigService.activePresetReflection,
                effectiveDockBlur: AppearanceConfigService.effectiveDockBlur,
                effectiveDockLiquid: AppearanceConfigService.effectiveDockLiquid,
                effectiveBarBlur: AppearanceConfigService.effectiveBarBlur,
                effectiveBarLiquid: AppearanceConfigService.effectiveBarLiquid,
                effectiveLauncherBlur:
                    AppearanceConfigService.effectiveLauncherBlur,
                effectiveLauncherLiquid:
                    AppearanceConfigService.effectiveLauncherLiquid,
                blurStrength: AppearanceConfigService.globalBlurStrength,
                liquidStrength: AppearanceConfigService.globalLiquidStrength,
                iconMode: IconAppearanceService.mode,
                iconOpacity: IconAppearanceService.opacity,
                // JSON has no QColor primitive. Send the canonical #rrggbb
                // form so the standalone Settings C++ bridge does not parse
                // the value as an object and fall back to its previous tint.
                iconTintColor: IconAppearanceService.tintColor.toString(),
                shellStyle: AppearanceConfigService.shellStyle,
                widgetStyle: AppearanceConfigService.widgetStyle,
                materialColorScheme:
                    AppearanceConfigService.materialColorScheme,
                materialAccentName: AppearanceTokens.materialAccentName,
                // Serialised here, not passed as a nested structure: the
                // settings bridge is a C++ QVariantMap with a hand-written
                // whitelist, and a plain string crosses it with no conversion
                // left to get wrong.
                materialColorSwatches:
                    JSON.stringify(AppearanceTokens.colorSchemeSwatches),
                glassFollowsAppearanceMode:
                    AppearanceConfigService.glassFollowsAppearanceMode,
                spatialWallpaperEnabled:
                    AppearanceConfigService.spatialWallpaperEnabled,
                barIntegratedWithDock:
                    AppearanceConfigService.barIntegratedWithDock,
                barVisibilityMode: AppearanceConfigService.barVisibilityMode,
                barLayoutMode: AppearanceConfigService.barLayoutMode,
                barMacStyle: AppearanceConfigService.barMacStyle,
                barMacTint: AppearanceConfigService.barMacTint,
                barShowSeconds: AppearanceConfigService.barShowSeconds,
                barShowCpuTemperature: AppearanceConfigService.barShowCpuTemperature,
                barShowNetworkTraffic: AppearanceConfigService.barShowNetworkTraffic,
                barMaximizedControls: AppearanceConfigService.barMaximizedControls,
                barClockPosition: AppearanceConfigService.barClockPosition,
                barClockFormat: AppearanceConfigService.barClockFormat,
                barShowLyrics: AppearanceConfigService.barShowLyrics,
                barLyricsControlsMode: AppearanceConfigService.barLyricsControlsMode,
                barLyricsOnlineFetch: AppearanceConfigService.barLyricsOnlineFetch,
                barLyricsFontFamily: AppearanceConfigService.barLyricsFontFamily,
                barLyricsFontSize: AppearanceConfigService.barLyricsFontSize,
                barLyricsPosition: AppearanceConfigService.barLyricsPosition,
                desktopLyricsEnabled: DeskCenterConfigService.desktopLyricsEnabled,
                reduceMotion: AppearanceConfigService.reduceMotion,
                startupRevealDuration: AppearanceConfigService.startupRevealDuration,
                // Read by the splash's own Quickshell instance as well, so the
                // Settings page edits the same fields that process parses.
                splashBackgroundMode: AppearanceConfigService.splashBackgroundMode,
                splashBackgroundImage: AppearanceConfigService.splashBackgroundImage,
                dockWindowAnimationStyle:
                    AppearanceConfigService.dockWindowAnimationStyle,
                // The family the desktop would draw with, so the Settings page
                // can name it instead of describing the option in the abstract.
                // This is kdeglobals' [General] font= family, resolved.
                systemFontFamily: SystemFontService.family,
                desktopFontFamily: AppearanceConfigService.desktopFontFamily,
                // Same reason as materialColorSwatches above: these are arrays,
                // and a plain JSON string crosses the hand-written C++ whitelist
                // with no conversion left to get wrong. They carry the *hidden*
                // ids, so an id absent from the list means "visible".
                hiddenDeskCenterWidgets: JSON.stringify(
                    AppearanceConfigService.hiddenDeskCenterWidgets),
                hiddenStatusCells: JSON.stringify(
                    AppearanceConfigService.hiddenStatusCells),
                // The known id sets, so the Settings page builds its switches
                // from the Shell's own list instead of a second hardcoded copy
                // that can drift from the surfaces the shell actually creates.
                deskCenterWidgetIds: JSON.stringify(
                    AppearanceConfigService.deskCenterWidgetIds),
                statusCellIds: JSON.stringify(
                    AppearanceConfigService.statusCellIds),
                tokenVersion: AppearanceTokens.version,
            })
        }

        function updateGlobalBlurStrength(value: real): string {
            AppearanceConfigService.updateGlobalBlurStrength(value)
            return snapshot()
        }

        function updateGlobalLiquidStrength(value: real): string {
            AppearanceConfigService.updateGlobalLiquidStrength(value)
            return snapshot()
        }

        function updateGlassStyle(style: string): string {
            AppearanceConfigService.updateGlassStyle(style)
            return snapshot()
        }

        function updateGlassPresetParameter(name: string, value: real): string {
            AppearanceConfigService.updateGlassPresetParameter(name, value)
            return snapshot()
        }

        function resetGlassPreset(style: string): string {
            AppearanceConfigService.resetGlassPreset(style)
            return snapshot()
        }

        function updateGlobalIconMode(mode: string): string {
            IconAppearanceService.updateMode(mode)
            return snapshot()
        }

        function updateGlobalIconOpacity(opacity: real): string {
            IconAppearanceService.updateOpacity(opacity)
            return snapshot()
        }

        function updateGlobalIconTintColor(color: string): string {
            IconAppearanceService.updateTintColor(color)
            return snapshot()
        }

        function updateBlurStrength(value: real): string {
            AppearanceConfigService.updateGlobalBlurStrength(value)
            return snapshot()
        }

        function updateLiquidStrength(value: real): string {
            AppearanceConfigService.updateGlobalLiquidStrength(value)
            return snapshot()
        }

        function updateShellStyle(style: string): string {
            AppearanceConfigService.updateShellStyle(style)
            return snapshot()
        }

        function updateWidgetStyle(style: string): string {
            AppearanceConfigService.updateWidgetStyle(style)
            return snapshot()
        }

        function updateMaterialColorScheme(scheme: string): string {
            AppearanceConfigService.updateMaterialColorScheme(scheme)
            return snapshot()
        }

        function updateBarIntegratedWithDock(enabled: bool): string {
            AppearanceConfigService.updateBarIntegratedWithDock(enabled)
            return snapshot()
        }

        function updateGlassFollowsAppearanceMode(enabled: bool): string {
            AppearanceConfigService.updateGlassFollowsAppearanceMode(enabled)
            return snapshot()
        }

        function updateSpatialWallpaperEnabled(enabled: bool): string {
            AppearanceConfigService.updateSpatialWallpaperEnabled(enabled)
            return snapshot()
        }

        function updateBarVisibilityMode(mode: string): string {
            AppearanceConfigService.updateBarVisibilityMode(mode)
            return snapshot()
        }

        function updateBarLayoutMode(mode: string): string {
            AppearanceConfigService.updateBarLayoutMode(mode)
            return snapshot()
        }

        function updateBarMacStyle(enabled: bool): string {
            AppearanceConfigService.updateBarMacStyle(enabled)
            return snapshot()
        }

        function updateBarMacTint(value: real): string {
            AppearanceConfigService.updateBarMacTint(value)
            return snapshot()
        }

        function updateBarShowSeconds(enabled: bool): string {
            AppearanceConfigService.updateBarShowSeconds(enabled)
            return snapshot()
        }

        function updateBarShowCpuTemperature(enabled: bool): string {
            AppearanceConfigService.updateBarShowCpuTemperature(enabled)
            return snapshot()
        }

        function updateBarShowNetworkTraffic(enabled: bool): string {
            AppearanceConfigService.updateBarShowNetworkTraffic(enabled)
            return snapshot()
        }

        function updateBarMaximizedControls(enabled: bool): string {
            AppearanceConfigService.updateBarMaximizedControls(enabled)
            return snapshot()
        }

        function updateBarClockPosition(position: string): string {
            AppearanceConfigService.updateBarClockPosition(position)
            return snapshot()
        }

        function updateBarClockFormat(format: string): string {
            AppearanceConfigService.updateBarClockFormat(format)
            return snapshot()
        }

        function updateBarShowLyrics(enabled: bool): string {
            AppearanceConfigService.updateBarShowLyrics(enabled)
            return snapshot()
        }

        function updateBarLyricsControlsMode(mode: string): string {
            AppearanceConfigService.updateBarLyricsControlsMode(mode)
            return snapshot()
        }

        function updateBarLyricsOnlineFetch(enabled: bool): string {
            AppearanceConfigService.updateBarLyricsOnlineFetch(enabled)
            return snapshot()
        }

        function updateBarLyricsFontFamily(family: string): string {
            AppearanceConfigService.updateBarLyricsFontFamily(family)
            return snapshot()
        }

        function updateBarLyricsFontSize(size: int): string {
            AppearanceConfigService.updateBarLyricsFontSize(size)
            return snapshot()
        }

        function updateBarLyricsPosition(position: string): string {
            AppearanceConfigService.updateBarLyricsPosition(position)
            return snapshot()
        }

        function updateDesktopLyricsEnabled(enabled: bool): string {
            DeskCenterConfigService.updateDesktopLyricsEnabled(enabled)
            return snapshot()
        }

        function updateStartupMotion(reduced: bool, duration: int): string {
            AppearanceConfigService.updateStartupMotion(reduced, duration)
            return snapshot()
        }

        function updateSplashBackgroundMode(mode: string): string {
            AppearanceConfigService.updateSplashBackgroundMode(mode)
            return snapshot()
        }

        function updateSplashBackgroundImage(path: string): string {
            AppearanceConfigService.updateSplashBackgroundImage(path)
            return snapshot()
        }

        function updateDockWindowAnimationStyle(style: string): string {
            AppearanceConfigService.updateDockWindowAnimationStyle(style)
            return snapshot()
        }

        function updateDesktopFontFamily(family: string): string {
            AppearanceConfigService.updateDesktopFontFamily(family)
            return snapshot()
        }


        function updateDeskCenterWidgetVisibility(id: string, visible: bool): string {
            AppearanceConfigService.setDeskCenterWidgetVisible(id, visible)
            return snapshot()
        }

        function updateStatusCellVisibility(id: string, visible: bool): string {
            AppearanceConfigService.setStatusCellVisible(id, visible)
            return snapshot()
        }

        // The standalone Settings app talks to this narrow Shell endpoint;
        // only the resident platform daemon performs KDE theme operations.
        function applySystemAppearance(dark: bool): string {
            PlatformClient.request("theme.apply-system", { dark: dark },
                function(response) {
                    if (!response?.ok)
                        console.warn("[Appearance] system theme failed: "
                            + (response?.error?.message || "platform unavailable"))
                })
            return JSON.stringify({ accepted: true })
        }

        function resetStrengths(): string {
            AppearanceConfigService.resetStrengths()
            return snapshot()
        }
    }

    // AppLauncher settings endpoint for standalone Settings app and IPC clients.
    IpcHandler {
        target: "applauncher-settings"

        function snapshot(): string {
            return JSON.stringify({
                displayMode: AppLauncherConfigService.displayMode,
                layoutProfiles: AppLauncherConfigService.layoutProfiles,
                motion: AppLauncherConfigService.motionSettings,
            })
        }

        function updateDisplayMode(mode: string): string {
            AppLauncherConfigService.updateDisplayMode(mode)
            return snapshot()
        }

        function updateMotion(style: string): string {
            if (!AppLauncherConfigService.isValidMotion(style))
                return JSON.stringify({error: "Invalid launcher animation settings"})
            AppLauncherConfigService.updateMotion(style)
            return snapshot()
        }

        function updateProfileIconSize(mode: string, size: string): string {
            AppLauncherConfigService.updateProfileIconSize(mode, size)
            return snapshot()
        }

        function updateProfileDensity(mode: string, density: string): string {
            AppLauncherConfigService.updateProfileDensity(mode, density)
            return snapshot()
        }

        function updateProfileFontWeight(mode: string, weight: string): string {
            AppLauncherConfigService.updateProfileFontWeight(mode, weight)
            return snapshot()
        }

        function resetProfile(mode: string): string {
            AppLauncherConfigService.resetProfile(mode)
            return snapshot()
        }
    }

    // Global-shortcut endpoint for the standalone Settings app. ShortcutsService
    // owns defaults, overrides, and the kglobalaccel handoff; this handler is
    // the only write path the Settings app gets, matching the other targets.
    IpcHandler {
        target: "shortcuts-settings"

        function snapshot(): string {
            return JSON.stringify(ShortcutsService.snapshot())
        }

        function updateShortcut(id: string, combo: string): string {
            return JSON.stringify(ShortcutsService.updateShortcut(id, combo))
        }

        function resetShortcut(id: string): string {
            return JSON.stringify(ShortcutsService.resetShortcut(id))
        }
    }

    // Read-only health snapshot for the standalone Settings app. Keep these
    // values sourced from the live Shell connections so the UI reports what
    // is actually connected, not merely which units were installed.
    IpcHandler {
        id: integrationStatusIpc
        target: "integration-status"

        function snapshot(): string {
            return JSON.stringify({
                shellReady: true,
                startupReveal: { phase: StartupReveal.phase, progress: StartupReveal.progress },
                platformConnected: PlatformClient.connected,
                dataConnected: DataClient.connected,
                outputAvailable: ScreenLifecycle.outputAvailable,
                desktopWidgetsVisible: ScreenLifecycle.outputAvailable
                    && ScreenLifecycle.activeScreen !== null,
                desktopFilesReady: DesktopFilesService.ready,
                barExpected: !shell.barIntegratedWithDock,
                barVisible: desktopBar.windowVisible,
                dockVisible: desktopDock.windowVisible,
                inputMethodEnabled: InputMethodService.userEnabled,
                inputMethodActive: InputMethodService.takeoverActive,
                inputMethodChanging: InputMethodService.changing,
                inputMethodError: InputMethodService.error,
                inputMethodPresentation: InputMethodConfigService.snapshot(),
            })
        }
    }

    IpcHandler {
        target: "inputmethod-settings"

        function snapshot(): string {
            return JSON.stringify({enabled: InputMethodService.enabled,
                changing: InputMethodService.changing, error: InputMethodService.error,
                candidateCount: InputMethodService.candidates.length,
                visible: InputMethodService.visible, panels: inputMethodPopup.inspect()})
        }

        function setEnabled(enabled: bool): string {
            InputMethodService.setEnabled(enabled)
            return JSON.stringify({ enabled: InputMethodService.userEnabled })
        }

        function updatePresentation(patch: string): string {
            try { InputMethodConfigService.update(JSON.parse(patch)) }
            catch (error) { console.warn("[InputMethodConfig] Invalid update: " + error) }
            return integrationStatusIpc.snapshot()
        }
    }

    // Language preference endpoint for the standalone Settings app. I18nService
    // owns persistence and applies the value to the shared I18n singleton;
    // every I18n.tr() binding re-evaluates when it changes.
    IpcHandler {
        target: "i18n-settings"

        function snapshot(): string {
            return I18nService.snapshot()
        }

        function updateLanguage(language: string): string {
            I18nService.setLanguage(language)
            return I18nService.snapshot()
        }
    }

    // The KWin effect observes pointer presses at compositor scope and routes
    // them through WindowService's existing local bridge. Keep the policy here
    // so individual desktop, Dock, and tray surfaces need no outside-click
    // listeners.
    Connections {
        target: WindowService
        function onGlobalPointerPressed(x, y, button, timestamp) {
            ContextMenuCoordinator.dismissForGlobalPointerPress(x, y, timestamp)
        }
    }

    // The login spinner runs in its own process so it keeps moving while this
    // one is busy building the desktop; see StartupSplash.qml.
    StartupSplash {}

    QuickSearch {
        id: quickSearch
    }
    AppLauncher {}
    Overview {}
    StageSidebar {}
    IpcHandler {
        target: "desktop"
        function toggle(): void { WindowService.toggleShowDesktop() }
        function show(): void { WindowService.toggleShowDesktop() }
        function clearImportedWidgetData(ids: string): string {
            try {
                const list = JSON.parse(ids)
                if (!Array.isArray(list) || !list.length || !list.every(id => typeof id === "string" && id.length > 0))
                    return "invalid"
                DeskCenterConfigService.removePackageInstances(list)
                return "ok"
            } catch (_) { return "failed" }
        }
    }
    NotificationCenter {
        id: notificationCenter
    }

    InputMethodPopup { id: inputMethodPopup }

    DeskCenter {}
    DesktopLyrics {}
    // Do not briefly map the standalone Bar with the default setting and then
    // hide it while its tray delegates are still being constructed. Qt 6.11
    // can crash while cleaning that incomplete QQuickWindow scene. Wait for
    // the persisted integration choice before making the Bar visible.
    Bar {
        id: desktopBar
        enabled: AppearanceConfigService.ready
            && !shell.barIntegratedWithDock
    }
    Dock {
        id: desktopDock
        clockInInfoCarousel: shell.barIntegratedWithDock
            && ConfigService.position === "bottom"
        trailingAccessory: shell.barIntegratedWithDock
            ? integratedBarStatus : null
    }
}
