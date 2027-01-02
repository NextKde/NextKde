#pragma once

#include "CustomThemeIpcClient.h"
#include "SettingsProbeTasks.h"
#include "ShellIpcClient.h"
#include "WallpaperLibrary.h"

#include <QFileSystemWatcher>
#include <QJsonObject>
#include <QObject>
#include <QTimer>
#include <QVariantMap>
#include <functional>

class QProcess;

// Stable QML facade. Feature implementations live in SettingsBridge*.cpp;
// IPC and local image resources are owned by the concrete modules below.
class SettingsBridge final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(bool developmentSession READ isDevelopmentSession NOTIFY sessionChanged)
    Q_PROPERTY(QString sessionShellDir READ sessionShellDir NOTIFY sessionChanged)
    Q_PROPERTY(bool sourceTreeEntry READ sourceTreeEntry NOTIFY entryChanged)
    Q_PROPERTY(bool developmentBannerDismissed READ isDevelopmentBannerDismissed WRITE
            setDevelopmentBannerDismissed NOTIFY bannerDismissedChanged)
    Q_PROPERTY(QString savedLanguage READ savedLanguage CONSTANT)
    Q_PROPERTY(double textScale READ textScale NOTIFY textScaleChanged)
    Q_PROPERTY(bool textScaleAvailable READ textScaleAvailable NOTIFY textScaleChanged)
    // Whether applying a global theme keeps KOS's own window controls and
    // built-in effects (default true). Persisted so the CustomThemeSection
    // toggle survives restarts.
    Q_PROPERTY(bool customThemePreserveEffects READ customThemePreserveEffects WRITE
            setCustomThemePreserveEffects NOTIFY customThemePreserveEffectsChanged)
    // Outcome of a custom theme import / apply. Kept out of lastError on purpose:
    // that property is shared with the Shell appearance path and read by every
    // settings page, so a theme failure would surface as a banner in unrelated
    // sections.
    Q_PROPERTY(QString customThemeError READ customThemeError NOTIFY
            customThemeErrorChanged)
    // One-click KWin plugin rebuild. See rebuildKwinPlugins(); the log streams
    // the kosctl output so the Integration Status page can show progress.
    Q_PROPERTY(bool kwinRebuildRunning READ kwinRebuildRunning NOTIFY
            kwinRebuildRunningChanged)
    Q_PROPERTY(QString kwinRebuildLog READ kwinRebuildLog NOTIFY
            kwinRebuildLogChanged)
    Q_PROPERTY(QString kwinRebuildSummary READ kwinRebuildSummary NOTIFY
            kwinRebuildSummaryChanged)
    Q_PROPERTY(bool kwinRebuildFailed READ kwinRebuildFailed NOTIFY
            kwinRebuildSummaryChanged)

public:
    Q_INVOKABLE void launchSystemSettings();
    explicit SettingsBridge(QObject* parent = nullptr);
    ~SettingsBridge() override;
    QString lastError() const;
    bool isDevelopmentSession() const;
    // The persisted Shell UI language ("auto"/"en"/"zh-CN"/"pt-BR"/"ru-RU"), empty when
    // none was saved yet. Read once at construction so the window starts in the
    // saved language instead of the system locale; the i18n snapshot then
    // confirms it against the running Shell.
    QString savedLanguage() const;
    QString sessionShellDir() const;
    bool sourceTreeEntry() const;
    void setSourceTreeEntry(bool value);
    bool isDevelopmentBannerDismissed() const;
    void setDevelopmentBannerDismissed(bool dismissed);
    bool customThemePreserveEffects() const;
    void setCustomThemePreserveEffects(bool preserve);
    QString customThemeError() const;
    Q_INVOKABLE void dockSnapshot();
    Q_INVOKABLE void wallpaperSnapshot();
    Q_INVOKABLE QStringList wallpaperCatalog() const;
    Q_INVOKABLE QString wallpaperThumbnail(
        const QString& urlOrPath, int width, int height, int radius, bool generate = true);
    Q_INVOKABLE QStringList galleryImages() const;
    Q_INVOKABLE QString importGalleryImage(const QString& urlOrPath);
    Q_INVOKABLE int importGalleryFolder(const QString& urlOrPath);
    Q_INVOKABLE bool deleteGalleryImage(const QString& urlOrPath);
    Q_INVOKABLE void revealWallpaperImage(const QString& urlOrPath);
    Q_INVOKABLE void chooseWallpaperImage(const QString& urlOrPath);
    Q_INVOKABLE void previewWallpaperImage(const QString& urlOrPath, const QStringList& images);
    // Path of a color wallpaper for display. A missing file is rendered in the
    // background and announced by wallpaperThumbnailChanged.
    Q_INVOKABLE QString wallpaperColorPath(const QString& start, const QString& end, int angle,
        const QStringList& colors = {});
    // The same path once the file exists, for anything that hands it on.
    Q_INVOKABLE QString wallpaperColorImage(const QString& start, const QString& end, int angle,
        const QStringList& colors = QStringList());
    Q_INVOKABLE void chooseWallpaperColor(const QString& hex);
    Q_INVOKABLE void chooseWallpaperGradient(const QString& start, const QString& end, int angle,
        const QStringList& colors = QStringList());
    Q_INVOKABLE QString wallpaperCustomColors();
    Q_INVOKABLE void saveWallpaperCustomColors(const QString& json);
    Q_INVOKABLE void pickWallpaperColor();
    Q_INVOKABLE void previewWallpaperSession(const QString& path, const QVariantMap& session);
    Q_INVOKABLE void updateWallpaperPreviewThumbnails(const QVariantMap& thumbnails);
    Q_INVOKABLE void updateWallpaperTransitionOptions(const QVariantMap& options);
    Q_INVOKABLE void updateWallpaperFitMode(const QString& mode);
    Q_INVOKABLE void updateWallpaperTakeoverEnabled(bool enabled);
    Q_INVOKABLE void updateWallpaperTransition(const QString& style);
    Q_INVOKABLE void updateWallpaperSlideshow(
        bool enabled, int minutes, const QStringList& images, const QString& folder);
    Q_INVOKABLE void updateWallpaperDayNight(bool enabled, const QString& day,
        const QString& night, const QString& dayStart, const QString& nightStart);
    Q_INVOKABLE void updateWallpaperSpatialEnabled(bool enabled);
    Q_INVOKABLE QVariantList themePackCatalog() const;
    Q_INVOKABLE void chooseWallpaperTheme(const QString& id);
    Q_INVOKABLE void updateWallpaperThemeEconomical(bool enabled);
    Q_INVOKABLE void updateWallpaperThemeMotion(bool animated, double speed, int count);
    Q_INVOKABLE void prepareWallpaperSpatial();
    Q_INVOKABLE void initializeSpatialService();
    Q_INVOKABLE void disableSpatialService();
    Q_INVOKABLE void cancelWallpaperSpatial();
    Q_INVOKABLE void inspectSpatialService();
    Q_INVOKABLE void clearSpatialCache(const QString& kind);
    Q_INVOKABLE void inspectWallpaperModels();
    Q_INVOKABLE void updateDockLayout(double height);
    Q_INVOKABLE void updateDockPosition(const QString& position);
    Q_INVOKABLE void updateDockBuiltinVisibility(const QString& id, bool visible);
    Q_INVOKABLE void notificationSnapshot();
    Q_INVOKABLE void setNotificationPreference(const QString& key, bool value);
    Q_INVOKABLE void setNotificationBlocked(const QString& key, bool blocked);
    Q_INVOKABLE void updateDockNotificationBadgeVisibility(bool visible);
    Q_INVOKABLE void updateDockRevealIndicatorVisibility(bool visible);
    Q_INVOKABLE void updateDockContentStyle(const QString& style);
    Q_INVOKABLE void updateDockStyle(const QString& style);
    Q_INVOKABLE void updateDockHoverScale(double scale);
    Q_INVOKABLE void updateDockIconMode(const QString& mode);
    Q_INVOKABLE void updateDockIconOpacity(double opacity);
    Q_INVOKABLE void updateDockIconTintColor(const QString& color);
    Q_INVOKABLE void updateDockVisibilityMode(const QString& mode);
    Q_INVOKABLE void updateDockAutoHideApp(const QString& appId, bool enabled);
    Q_INVOKABLE void updateDockWindowGrouping(const QString& mode);
    Q_INVOKABLE void appearanceSnapshot();
    Q_INVOKABLE void refreshTextScale();
    double textScale() const { return m_textScale; }
    bool textScaleAvailable() const { return m_textScaleAvailable; }
    Q_INVOKABLE void updateTextScale(double value);
    Q_INVOKABLE void updateBlurStrength(double strength);
    Q_INVOKABLE void updateLiquidStrength(double strength);
    Q_INVOKABLE void updateGlobalBlurStrength(double strength);
    Q_INVOKABLE void updateGlobalLiquidStrength(double strength);
    Q_INVOKABLE void updateGlassStyle(const QString& style);
    Q_INVOKABLE void updateWidgetStyle(const QString& style);
    Q_INVOKABLE void updateGlassPresetParameter(const QString& name, double value);
    Q_INVOKABLE void resetGlassPreset(const QString& style);
    Q_INVOKABLE void fgSchedRunningApps(bool schedulingPage = false);
    Q_INVOKABLE QString applicationIcon(const QString& appId) const;
    Q_INVOKABLE void fgSchedSnapshot();
    Q_INVOKABLE void fgSchedSetFreeze(bool on);
    Q_INVOKABLE void fgSchedSetReclaim(const QString& mode);
    Q_INVOKABLE void stageConfigSnapshot();
    Q_INVOKABLE void stageConfigSet(const QString& key, const QString& value);
    Q_INVOKABLE void stageSidebarSet(bool on);
    Q_INVOKABLE void fgSchedMemStatus();
    Q_INVOKABLE void fgSchedAddFull(const QString& klass);
    Q_INVOKABLE void fgSchedRemoveFull(const QString& klass);
    Q_INVOKABLE void glassDebugSnapshot();
    Q_INVOKABLE void updateGlassDebugValue(const QString& key, const QVariant& value);
    Q_INVOKABLE void updateGlobalIconMode(const QString& mode);
    Q_INVOKABLE void updateGlobalIconOpacity(double opacity);
    Q_INVOKABLE void updateGlobalIconTintColor(const QString& color);
    Q_INVOKABLE void updateShellStyle(const QString& style);
    Q_INVOKABLE void updateMaterialColorScheme(const QString& scheme);
    Q_INVOKABLE void updateBarIntegratedWithDock(bool enabled);
    Q_INVOKABLE void updateGlassFollowsAppearanceMode(bool enabled);
    Q_INVOKABLE void updateSpatialWallpaperEnabled(bool enabled);
    Q_INVOKABLE void updateBarVisibilityMode(const QString& mode);
    Q_INVOKABLE void updateBarLayoutMode(const QString& mode);
    Q_INVOKABLE void updateBarMacStyle(bool enabled);
    Q_INVOKABLE void updateBarMacTint(double tint);
    Q_INVOKABLE void updateStartupMotion(bool reduced, int duration);
    Q_INVOKABLE void updateSplashBackgroundMode(const QString& mode);
    Q_INVOKABLE void updateSplashBackgroundImage(const QString& pathOrUrl);
    Q_INVOKABLE void updateDockWindowAnimationStyle(const QString& style);
    Q_INVOKABLE void updateDesktopFontFamily(const QString& family);
    Q_INVOKABLE void resetAppearanceStrengths();
    Q_INVOKABLE void launcherSnapshot();
    Q_INVOKABLE void shortcutsSnapshot();
    Q_INVOKABLE void updateShortcut(const QString& id, const QString& combo);
    Q_INVOKABLE void resetShortcut(const QString& id);
    Q_INVOKABLE void updateLauncherDisplayMode(const QString& mode);
    Q_INVOKABLE void updateLauncherMotion(const QString& style);
    Q_INVOKABLE void updateLauncherProfileIconSize(const QString& mode, const QString& size);
    Q_INVOKABLE void updateLauncherProfileDensity(const QString& mode, const QString& density);
    Q_INVOKABLE void updateLauncherProfileFontWeight(const QString& mode, const QString& weight);
    Q_INVOKABLE void resetLauncherLayoutProfile(const QString& mode);
    Q_INVOKABLE void applySystemAppearance(bool dark);
    Q_INVOKABLE void customThemeSnapshot();
    Q_INVOKABLE void installCustomThemeUrl(const QString& url);
    Q_INVOKABLE void installCustomThemeFile(const QString& path);
    Q_INVOKABLE void applyCustomTheme(const QString& kind, const QString& id);
    Q_INVOKABLE void removeCustomTheme(const QString& kind, const QString& id);
    Q_INVOKABLE void integrationSnapshot();
    Q_INVOKABLE void setInputMethodEnabled(bool enabled);
    Q_INVOKABLE void setInputMethodPresentation(const QVariantMap& patch);
    Q_INVOKABLE void rebuildKwinPlugins();
    Q_INVOKABLE void cancelKwinRebuild();
    Q_INVOKABLE QString kwinRebuildSourceRoot() const;
    Q_INVOKABLE void i18nSnapshot();
    Q_INVOKABLE void clearImportedWidgetData(const QStringList& widgetIds);
    Q_INVOKABLE void updateLanguage(const QString& language);

signals:
    void importedWidgetDataCleared(bool success);
    void wallpaperColorPicked(const QString& color);
    void wallpaperColorPickFailed(const QString& message);
    void lastErrorChanged();
    void sessionChanged();
    void entryChanged();
    void bannerDismissedChanged();
    void notificationSnapshotChanged(const QVariantMap& snapshot);
    void dockSnapshotChanged(const QVariantMap& snapshot);
    void dockBuiltinVisibilityChanged(const QVariantMap& snapshot);
    void wallpaperSnapshotChanged(const QVariantMap& snapshot);
    void wallpaperModelsChecked(bool depthReady, bool foregroundReady);
    void dockNotificationBadgeVisibilityChanged(const QVariantMap& snapshot);
    void dockRevealIndicatorVisibilityChanged(const QVariantMap& snapshot);
    void dockAutoHideAppChanged(const QVariantMap& snapshot);
    void textScaleChanged();
    void desktopFontSnapshotReceived(const QVariantMap& state);
    void appearanceSnapshotChanged(const QVariantMap& snapshot);
    void launcherSnapshotChanged(const QVariantMap& snapshot);
    void shortcutsSnapshotChanged(const QVariantMap& snapshot);
    void glassDebugSnapshotChanged(const QVariantList& controls, const QString& presetStyle);
    void integrationSnapshotChanged(const QVariantMap& snapshot);
    void systemAppearanceApplied(bool accepted);
    void kwinRebuildRunningChanged();
    void kwinRebuildLogChanged();
    void kwinRebuildSummaryChanged();
    // Theme catalog results: the installed-themes grid, a completed install,
    // and the result of applying a theme. Errors surface through
    // customThemeError (see that property's note on lastError).
    void customThemeSnapshotChanged(const QVariantList& themes);
    void customThemeInstallFinished(const QVariantMap& theme);
    void customThemeApplied(bool applied);
    void customThemeRemoved(bool removed);
    void customThemePreserveEffectsChanged();
    void customThemeErrorChanged();
    // 后台缩略图生成完毕;页面收到后重新求值瓦片缩略图绑定,下次直接命中缓存。
    void wallpaperThumbnailChanged();
    void galleryImportProgress(int imported);
    void galleryImportFinished(int imported);
    // An empty error clears only the matching operation, including individual preset keys.
    void schedulingResult(const QString& operation, const QString& error);
    void fgSchedSnapshotChanged(const QVariantMap& snapshot);
    void fgSchedRunningAppsChanged(const QVariantList& apps);
    void fgSchedMemStatusChanged(const QVariantMap& status);
    void stageConfigChanged(const QVariantMap& snapshot);
    void i18nSnapshotChanged(const QVariantMap& snapshot);

private:
    enum class RequestKind {
        Dock,
        Notifications,
        DockBuiltinVisibility,
        Wallpaper,
        DockNotificationBadgeVisibility,
        DockRevealIndicatorVisibility,
        DockAutoHideApp,
        Appearance,
        Launcher,
        Shortcuts,
        Integration,
        GlassDebug,
        ApplySystemAppearance,
        FgSchedApps,
        SchedulingPageApps,
        StageSidebar,
        I18nSnapshot,
        OpenApp,
    };

    struct DockRequest {
        QStringList arguments;
        QString fallbackError;
        RequestKind kind;
    };

    static QString fgSchedConfigPath();
    static QString fgSchedKnownAppsPath();
    void writeFgSchedConfig(const std::function<void(QJsonObject&)>& mutate);
    void callStage(const QStringList& arguments);
    QString applyStageReply(const QString& payload);
    QVariantMap notificationSnapshotFromReply(const QString& payload);
    QVariantMap snapshotFromReply(const QString& payload);
    QVariantMap wallpaperSnapshotFromReply(const QString& payload);
    QVariantMap i18nSnapshotFromReply(const QString& payload);
    QVariantMap appearanceSnapshotFromReply(const QString& payload, bool cache = true);
    QVariantMap launcherSnapshotFromReply(const QString& payload);
    QVariantMap integrationSnapshotFromReply(const QString& payload);
    QVariantMap shortcutsSnapshotFromReply(const QString& payload);
    QVariantList glassDebugSpecs() const;
    QString glassPresetStyle() const;
    QVariantMap glassDebugSpec(const QString& key) const;
    void startIntegrationProbe(const QVariantMap& replyMap);
    void callDock(const QStringList& arguments);
    void pumpDockRequests();
    QVariantMap latestDockState(const QString& payload);
    void finishDockRequest();
    // Validates the colors and names their cache file without touching it.
    QString wallpaperColorFile(const QString& start, const QString& end, int angle,
        const QStringList& colors);
    void callWallpaper(const QStringList& arguments);
    void pumpWallpaperRequests();
    void callAppearance(const QStringList& arguments);
    void initializeTextScale();
    void requestAppearanceState(const QStringList& arguments);
    void callLauncher(const QStringList& arguments);
    void callShortcuts(const QStringList& arguments);
    void callI18n(const QStringList& arguments);
    void setSessionShell(const QString& shellPath);
    void callShell(const QString& target, const QStringList& arguments,
        const QString& fallbackError, RequestKind kind);
    void handleReply(RequestKind kind, const QString& payload);
    void failKind(RequestKind kind);
    void setLastError(const QString& error);
    void setCustomThemeError(const QString& error);
    bool kwinRebuildRunning() const;
    QString kwinRebuildLog() const;
    QString kwinRebuildSummary() const;
    bool kwinRebuildFailed() const;
    void stopKwinRebuildOnClose();

    void sendShellRequest(const QString& target, const QStringList& arguments,
        const QString& fallbackError, RequestKind kind);

    ShellIpcClient m_shellClient;
    WallpaperLibrary m_wallpaperLibrary;
    // Theme catalog operations go straight to the platform daemon (see
    // CustomThemeIpcClient); the Shell's IpcHandler endpoints are synchronous
    // and cannot return an asynchronous platform reply.
    CustomThemeIpcClient m_platformThemeClient;
    bool m_dockBusy = false;
    QList<DockRequest> m_dockQueue;
    bool m_wallpaperBusy = false;
    QList<QStringList> m_wallpaperQueue;
    QString m_lastError;
    // Outcome of the most recent custom theme operation (see customThemeError).
    QString m_customThemeError;
    // Snapshot of the Shell's persisted UI language, taken before the window
    // loads (see savedLanguage()).
    QString m_savedLanguage;
    // The Shell directory this window is talking to: seeded from KOS_SHELL_DIR,
    // replaced by whichever candidate answers. Empty until one of the two has
    // happened, which is also the state that reads as "not a development
    // session" rather than guessing.
    QString m_sessionShellDir;
    // Set once, from the entry point main() chose, before the engine loads it.
    bool m_sourceTreeEntry = false;
    // Set from the banner's close control. Survives a QML reload on purpose --
    // see isDevelopmentBannerDismissed().
    bool m_bannerDismissed = false;
    // Last appearance snapshot the shell sent. Kept for glassDebugSpecs(), which
    // reads the active preset out of it, and refreshed on every glass debug
    // snapshot so the style it names is the one being edited right now.
    QJsonObject m_appearanceSnapshot;
    // Serialize reads with scale writes. Other appearance replies may arrive
    // out of order and must never roll back the last confirmed text size.
    double m_textScale = 1.0;
    bool m_textScaleAvailable = false;
    bool m_appearanceReadBusy = false;
    bool m_scaleFileChanged = false;
    bool m_scaleOnly = false;
    bool m_appearanceUpdatedDuringRead = false;
    QStringList m_nextScale;
    QFileSystemWatcher m_scaleWatcher;
    QTimer m_scaleRetry;
    int m_scaleAttempts = 0;
    // The integration probe is a worker thread: while one is running the 5s
    // page poll must not pile up another.
    bool m_integrationPending = false;
    bool m_modelInspectionPending = false;
    // KWin plugin rebuild (one-click fix). The process owns no UI; the log is
    // the kosctl output and the summary the terminal result.
    QProcess* m_kwinRebuildProcess = nullptr;
    QString m_kwinRebuildLog;
    QString m_kwinRebuildSummary;
    // Throttle flag for kwinRebuildLogChanged (see SettingsBridgeKwinRebuild.cpp).
    bool m_kwinRebuildOutputPending = false;
    // Set by cancelKwinRebuild() so the finish summary says "cancelled" rather
    // than "failed" for a kill.
    bool m_kwinRebuildCancelled = false;
    // The page keeps the log in view after a failure.
    bool m_kwinRebuildFailed = false;

    // Last-good stage config snapshot. Void IPCs routed through this request
    // kind (stage-sidebar enable/disable) and failed set() replies produce no
    // payload — echoing them back would blank the page's sliders down to
    // schema defaults while the shell-side state is untouched.
    QVariantMap m_lastStageConfig;
    // Declared last so probes stop before any state captured by their UI
    // completions is destroyed. Workers themselves never capture the bridge.
    SettingsProbeTasks m_probeTasks;
};
