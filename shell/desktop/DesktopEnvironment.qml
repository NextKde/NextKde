import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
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

Item {
    id: shell

    // State objects stay within QML. IpcHandler only exposes the serialized
    // snapshots below because QVariant objects are unsupported across IPC.
    function _wallpaperStates(outputName: string): var {
        const name = String(outputName || ScreenLifecycle.activeScreen?.name || "")
        if (!ScreenLifecycle.usableScreens.some(output => output.name === name))
            return null
        return {
            outputName: name,
            wallpaper: WallpaperService.stateFor(name),
            preview: WallpaperPreviewService.stateFor(name),
            spatial: SpatialWallpaperService.stateFor(name),
            theme: ThemeWallpaperService.stateFor(name)
        }
    }

    // Settings edits the Quickshell-owned image and presentation preferences
    // through a narrow endpoint. Plasma remains a first-run source only.
    IpcHandler {
        target: "wallpaper-settings"

        // Explicit connector names are validated before any service is touched.
        // A stale Settings selection after unplugging must not edit the primary.
        function _resolveOutput(outputName: string): string {
            const name = String(outputName || ScreenLifecycle.activeScreen?.name || "")
            return ScreenLifecycle.usableScreens.some(output => output.name === name) ? name : ""
        }


        function _minimizeOutput(outputName: string): void {
            const primary = ScreenLifecycle.activeScreen?.name || ""
            const windows = WindowService.records.filter(record =>
                !record.toplevel?.minimized && (record.screenName === outputName
                    || (!record.screenName && outputName === primary)))
            WindowService.minimizeGroup(windows.map(record => record.windowId), true)
        }

        function snapshot(): string { return snapshotFor("") }

        function snapshotFor(outputName: string): string {
            const outputs = ScreenLifecycle.usableScreens.map(output => ({
                name: output.name,
                primary: output.name === ScreenLifecycle.activeScreen?.name,
                width: output.width,
                height: output.height
            }))
            const state = shell._wallpaperStates(outputName)
            if (!state) {
                return JSON.stringify({
                    outputName: String(outputName || ScreenLifecycle.activeScreen?.name || ""),
                    outputs: outputs,
                    // Keep the snapshot schema recognizable by older bridges.
                    fitMode: "", transition: "",
                    error: outputName ? "显示器当前不可用：" + outputName : "当前没有可用显示器"
                })
            }
            return JSON.stringify({
                outputName: state.outputName,
                outputs: outputs,
                image: state.wallpaper.wallpaperUrl.toString(),
                wallpaperMode: state.wallpaper.mode,
                videoState: state.wallpaper.videoState,
                themeId: state.wallpaper.themeId,
                themeEconomical: state.wallpaper.themeEconomical,
                themeAnimated: state.wallpaper.themeAnimated,
                themeSpeed: state.wallpaper.themeSpeed,
                themeParticleCount: state.wallpaper.themeParticleCount,
                themeMotion: {
                    running: state.theme.running,
                    waiting: state.theme.idleDelay.running,
                    hasVisibleWindows: state.theme.hasVisibleWindows,
                    phase: state.theme.phase,
                    preview: state.theme.preview
                },
                previewActive: state.preview.active,
                previewImage: state.preview.image,
                previewMode: state.preview.mode,
                previewSelection: JSON.stringify(state.preview.selectedImages),
                previewCatalog: JSON.stringify(state.preview.imageCatalog),
                previewColors: JSON.stringify(state.preview.colorCatalog),
                previewInterval: state.preview.intervalMinutes,
                previewPending: state.preview.pending,
                previewError: state.preview.errorMessage,
                previewAvailable: state.preview.available,
                fitMode: state.wallpaper.fitMode,
                transition: state.wallpaper.transition,
                transitionOptions: JSON.stringify(state.wallpaper.transitionOptions),
                slideshowImages: JSON.stringify(state.wallpaper.slideshowImages),
                library: JSON.stringify(state.wallpaper.library),
                slideshowEnabled: state.wallpaper.slideshowEnabled,
                slideshowIntervalMinutes: state.wallpaper.slideshowIntervalMinutes,
                slideshowFolder: state.wallpaper.slideshowFolder,
                takeoverEnabled: state.wallpaper.takeoverEnabled,
                takeoverPending: state.wallpaper.takeoverPending,
                takeoverError: state.wallpaper.errorMessage,
                takeoverAvailable: state.wallpaper.takeoverAvailable,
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
                spatialEnabled: state.spatial.enabled,
                spatialReady: state.spatial.ready,
                spatialPrepared: state.spatial.prepared,
                spatialBusy: state.spatial.requestInFlight,
                spatialPreparing: state.spatial.preparationRequested,
                spatialError: state.spatial.errorMessage,
            })
        }

        function previewImage(path: string, images: string): string {
            return previewImageFor(path, images, "")
        }

        function previewImageFor(path: string, images: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (state.preview.begin(path, images))
                _minimizeOutput(state.outputName)
            return snapshotFor(state.outputName)
        }

        function previewSession(path: string, session: string): string {
            return previewSessionFor(path, session, "")
        }

        function previewSessionFor(path: string, session: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (state.preview.beginSession(path, session))
                _minimizeOutput(state.outputName)
            return snapshotFor(state.outputName)
        }

        function setPreviewThumbnails(thumbnails: string): string {
            return setPreviewThumbnailsFor(thumbnails, "")
        }

        function setPreviewThumbnailsFor(thumbnails: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (state.preview.active)
                state.preview.setThumbnails(thumbnails)
            return snapshotFor(state.outputName)
        }

        function setTransitionOptions(options: string): string {
            return setTransitionOptionsFor(options, "")
        }

        function setTransitionOptionsFor(options: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.wallpaper.setTransitionOptions(options)
            return snapshotFor(state.outputName)
        }

        function chooseTheme(id: string): string {
            return chooseThemeFor(id, "")
        }

        function chooseThemeFor(id: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.wallpaper.chooseTheme(id)
            return snapshotFor(state.outputName)
        }

        function setThemeEconomical(enabled: bool): string {
            return setThemeEconomicalFor(enabled, "")
        }

        function setThemeEconomicalFor(enabled: bool, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.wallpaper.setThemeEconomical(enabled)
            return snapshotFor(state.outputName)
        }

        function setThemeMotion(animated: bool, speed: real, count: int): string {
            return setThemeMotionFor(animated, speed, count, "")
        }

        function setThemeMotionFor(animated: bool, speed: real, count: int, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.wallpaper.setThemeMotion(animated, speed, count)
            return snapshotFor(state.outputName)
        }

        function chooseVideo(path: string): string { return chooseVideoFor(path, "") }
        function chooseVideoFor(path: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (state) state.wallpaper.chooseVideo(path)
            return snapshotFor(outputName)
        }
        function setVideoOptions(paused: bool, muted: bool, fill: int): string { return setVideoOptionsFor(paused, muted, fill, "") }
        function setVideoOptionsFor(paused: bool, muted: bool, fill: int, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (state) state.wallpaper.setVideoOptions(paused, muted, fill)
            return snapshotFor(outputName)
        }
        function stopVideo(): string { return stopVideoFor("") }
        function stopVideoFor(outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (state) state.wallpaper.stopVideo()
            return snapshotFor(outputName)
        }

        function chooseImage(path: string): string {
            return chooseImageFor(path, "")
        }

        function chooseImageFor(path: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (path.indexOf("/wallpaper-colors/") >= 0)
                state.spatial.setEnabled(false)
            state.wallpaper.chooseImage(path, true)
            return snapshotFor(state.outputName)
        }

        function chooseColor(path: string): string {
            return chooseColorFor(path, "")
        }

        function chooseColorFor(path: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (state.preview.chooseColor(path))
                return snapshotFor(state.outputName)
            state.spatial.setEnabled(false)
            state.wallpaper.chooseImage(path, true)
            return snapshotFor(state.outputName)
        }

        function setTakeoverEnabled(enabled: bool): string {
            return setTakeoverEnabledFor(enabled, "")
        }

        function setTakeoverEnabledFor(enabled: bool, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (!enabled && state.spatial.enabled)
                state.spatial.setEnabled(false)
            state.wallpaper.setTakeoverEnabled(enabled)
            return snapshotFor(state.outputName)
        }

        function setFitMode(mode: string): string {
            return setFitModeFor(mode, "")
        }

        function setFitModeFor(mode: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.wallpaper.setFitMode(mode)
            return snapshotFor(state.outputName)
        }

        function setTransition(style: string): string {
            return setTransitionFor(style, "")
        }

        function setTransitionFor(style: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.wallpaper.setTransition(style)
            return snapshotFor(state.outputName)
        }

        function setSlideshow(enabled: bool, minutes: int, images: string, folder: string): string {
            return setSlideshowFor(enabled, minutes, images, folder, "")
        }

        function setSlideshowFor(enabled: bool, minutes: int, images: string, folder: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (state.wallpaper.setSlideshow(enabled, minutes, images, folder) && enabled)
                state.spatial.setEnabled(false)
            return snapshotFor(state.outputName)
        }

        function setSpatialEnabled(enabled: bool): string {
            return setSpatialEnabledFor(enabled, "")
        }

        function setSpatialEnabledFor(enabled: bool, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            if (enabled)
                state.spatial.prepareForEnable()
            else
                state.spatial.setEnabled(false)
            return snapshotFor(state.outputName)
        }

        function initializeSpatialService(): string {
            return initializeSpatialServiceFor("")
        }

        function initializeSpatialServiceFor(outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            SpatialResourceService.initialize()
            return snapshotFor(state.outputName)
        }

        function disableSpatialService(): string {
            return disableSpatialServiceFor("")
        }

        function disableSpatialServiceFor(outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            SpatialResourceService.disable()
            return snapshotFor(state.outputName)
        }

        function cancelSpatial(): string {
            return cancelSpatialFor("")
        }

        function cancelSpatialFor(outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.spatial.cancelActivation()
            // Models/downloads are shared. Cancelling this screen must leave
            // another screen's pending activation running.
            const pendingElsewhere = Object.keys(SpatialWallpaperService.outputStates).some(name => {
                const other = SpatialWallpaperService.outputStates[name]
                return name !== state.outputName && (other.preparationRequested
                    || other.requestInFlight || other.waitingForResources)
            })
            if (!pendingElsewhere)
                SpatialResourceService.cancel()
            return snapshotFor(state.outputName)
        }

        function inspectSpatialService(): string {
            return inspectSpatialServiceFor("")
        }

        function inspectSpatialServiceFor(outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            SpatialResourceService.inspect()
            return snapshotFor(state.outputName)
        }

        function clearSpatialCache(kind: string): string {
            return clearSpatialCacheFor(kind, "")
        }

        function clearSpatialCacheFor(kind: string, outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            SpatialResourceService.clear(kind)
            return snapshotFor(state.outputName)
        }

        function prepareSpatial(): string {
            return prepareSpatialFor("")
        }

        function prepareSpatialFor(outputName: string): string {
            const state = shell._wallpaperStates(outputName)
            if (!state) return snapshotFor(outputName)
            state.spatial.prepareForEnable()
            return snapshotFor(state.outputName)
        }
    }

    readonly property bool barIntegratedWithDock:
        AppearanceConfigService.barIntegratedWithDock

    Component {
        id: integratedBarStatus
        BarStatusArea {
            dockHosted: true
            dockEdge: ConfigService.position
            handlesGlobalShortcut: AppearanceConfigService.barIntegratedWithDock
        }
    }

    // Theme watching is non-visual and only loads a tiny FileView. The
    // AppLauncher and its icon grid remain lazy.
    //
    // ShortcutsService is a QML singleton, so it only instantiates on first
    // access — and nothing else touches it during startup. Touch it here so
    // the global shortcuts are registered on every Shell start (self-heal);
    // the request queues until the platform daemon connects.
    Component.onCompleted: {
        IconThemeReloadService.initialize()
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
            for (const output of ScreenLifecycle.usableScreens)
                WorkspaceLayoutService.clearBar(output)
    }

    onBarIntegratedWithDockChanged: {
        if (shell.barIntegratedWithDock)
            for (const output of ScreenLifecycle.usableScreens)
                WorkspaceLayoutService.clearBar(output)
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
                infoCardMode: infoCardMode,
                infoCardAutoRotate: ConfigService.infoCardAutoRotate,
                infoCardOrder: JSON.stringify(ConfigService.infoCardOrder),
                iconMode: iconMode,
                iconOpacity: ConfigService.iconOpacity,
                iconTintColor: ConfigService.iconTintColor,
                visibilityMode,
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

        function updateWindowGrouping(mode: string): string {
            ConfigService.updateWindowGrouping(mode)
            return snapshot()
        }

    }

    // Shell-wide appearance controls used by the standalone Settings app.
    // Blur/liquid values are synchronized only with the custom Glass effect,
    // never KDE's stock blur effect. shellStyle selects semantic shape tokens.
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
                    SpatialWallpaperService.stateFor(ScreenLifecycle.activeScreen?.name).enabled,
                barIntegratedWithDock:
                    AppearanceConfigService.barIntegratedWithDock,
                barVisibilityMode: AppearanceConfigService.barVisibilityMode,
                barLayoutMode: AppearanceConfigService.barLayoutMode,
                dockWindowAnimationStyle:
                    AppearanceConfigService.dockWindowAnimationStyle,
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
            // The appearance page's legacy switch controls the main output.
            // The wallpaper page selects its connector explicitly.
            AppearanceConfigService.updateSpatialWallpaperEnabled(enabled)
            SpatialWallpaperService.stateFor(ScreenLifecycle.activeScreen?.name).setEnabled(enabled)
            if (enabled && !SpatialResourceService.enabled)
                SpatialResourceService.initialize()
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

        function updateDockWindowAnimationStyle(style: string): string {
            AppearanceConfigService.updateDockWindowAnimationStyle(style)
            return snapshot()
        }

        // Per-surface visibility. `visible` is the wanted state, so the switch
        // in the Settings page holds the same value it displays.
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
            })
        }

        function updateDisplayMode(mode: string): string {
            AppLauncherConfigService.updateDisplayMode(mode)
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
        target: "integration-status"

        function snapshot(): string {
            return JSON.stringify({
                shellReady: true,
                platformConnected: PlatformClient.connected,
                dataConnected: DataClient.connected,
                outputAvailable: ScreenLifecycle.outputAvailable,
                desktopWidgetsVisible: ScreenLifecycle.outputAvailable
                    && ScreenLifecycle.activeScreen !== null,
                desktopFilesReady: DesktopFilesService.ready,
            })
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
    }
    NotificationCenter {
        id: notificationCenter
    }

    DeskCenter {}
    DesktopLyrics {}
    // Do not briefly map the standalone Bar with the default setting and then
    // hide it while its tray delegates are still being constructed. Qt 6.11
    // can crash while cleaning that incomplete QQuickWindow scene. Wait for
    // the persisted integration choice before making the Bar visible.
    Bar {
        enabled: AppearanceConfigService.ready
            && !shell.barIntegratedWithDock
    }
    Dock {
        clockInInfoCarousel: shell.barIntegratedWithDock
            && ConfigService.position === "bottom"
        trailingAccessory: shell.barIntegratedWithDock
            ? integratedBarStatus : null
    }

    IpcHandler {
        target: "widget-settings"
        function snapshot(): string {
            return JSON.stringify(Object.assign(DeskCenterConfigService.snapshot(), {
                workspaceLayouts: WorkspaceLayoutService.outputLayouts,
                primaryOutput: ScreenLifecycle.activeScreen?.name,
                outputs: ScreenLifecycle.usableScreens.map(output => ({
                    name: output.name, x: output.x, y: output.y,
                    width: output.width, height: output.height,
                    renderDevicePixelRatio: output.devicePixelRatio
                }))
            }))
        }
        function updateScale(value: real): string {
            DeskCenterConfigService.setWidgetScale(value)
            return snapshot()
        }
        function resize(id: string, size: string, output: string): string {
            DeskCenterConfigService.setSize(id, size, output)
            return snapshot()
        }
        function toggleExpanded(id: string, output: string): string {
            DeskCenterConfigService.toggleExpanded(id, output)
            return snapshot()
        }
        function setVisible(id: string, visible: bool, output: string): string {
            DeskCenterConfigService.setWidgetVisible(id, visible, output)
            return snapshot()
        }
    }
}
