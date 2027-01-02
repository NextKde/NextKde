#pragma once

#include "GtkMenuBridge.h"
#include "../wallpaper/WallpaperPalettePublisher.h"
#include "../ai/AiWorkerClient.h"

#include <QObject>
#include <KService>
#include <KServiceAction>
#include <QUrl>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QHash>
#include <QMap>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QPointer>
#include <QProcess>
#include <QSet>
#include <QThreadPool>
#include <QVariantMap>

#include <functional>
#include <optional>
#include <utility>

namespace KosPlatform {

class ClipboardKeeper;
class KeepAwakeLease;
class KimpanelBridge;
class TrashWatcher;
struct NmConnectRequest;
namespace WidgetPackageIndex { class WidgetPackageWatcher; }

class PlatformServer final : public QObject {
    Q_OBJECT

public:
    explicit PlatformServer(QObject *parent = nullptr);
    ~PlatformServer() override;
    bool listen();
    QString socketPath() const { return m_socketPath; }

public slots:
    void broadcastKWinEvent(const QJsonObject &event);

private slots:
    void acceptConnections();
    void readClient();
    void clientDisconnected();
    // Every D-Bus property watch below funnels into reply-cache
    // invalidation: a change notification means the next request for that
    // domain must observe fresh state instead of the cached snapshot.
    void nmPropertiesChanged(const QString &interface, const QVariantMap &changed,
                             const QStringList &invalidated);
    void bluezPropertiesChanged(const QString &interface, const QVariantMap &changed,
                                const QStringList &invalidated);
    void bluezInterfacesAdded(const QDBusObjectPath &path, const QVariantMap &interfaces);
    void bluezInterfacesRemoved(const QDBusObjectPath &path, const QStringList &interfaces);
    void brightnessPropertiesChanged(const QString &interface, const QVariantMap &changed,
                                     const QStringList &invalidated);
    void nightLightPropertiesChanged(const QString &interface, const QVariantMap &changed,
                                     const QStringList &invalidated);
    void onScreenSaverActiveChanged(bool locked);
    // ItemsPropertiesUpdated / LayoutUpdated from the watched AppMenu.
    void appMenuChanged(const QDBusMessage &message);

private:
    bool m_animationSyncPending = false;
    // Guards theme.custom-install: only one download+install may run at a
    // time, and a second request is answered busy(retryable) instead of
    // spawning a racing worker.
    bool m_themeInstallPending = false;
    void handleRequest(QLocalSocket *socket, const QJsonObject &request);
    void respond(QLocalSocket *socket, const QJsonObject &request,
                 bool ok, const QJsonObject &result = {},
                 const QString &code = {}, const QString &message = {},
                 bool retryable = false, const QJsonObject &details = {});
    // Drops a peer whose write backlog (kMaxClientWriteBytes) shows it is no
    // longer draining. Deferred: the abort lands after the current dispatch
    // returns, so callers iterating subscribers or parsing the same socket's
    // read buffer never see it torn down mid-loop.
    void kickStuckClient(QLocalSocket *socket);
    bool writeClientMessage(QLocalSocket *socket, const QJsonObject &message);
    void runCommand(QLocalSocket *socket, const QJsonObject &request,
                    const QString &program, const QStringList &arguments,
                    std::function<QJsonObject(const QByteArray &, int)> parser = {},
                    int timeoutMs = -1,
                    const QString &cacheKey = QString(), int cacheTtlMs = 0,
                    std::function<void()> failedToStart = {},
                    std::function<bool(int, const QByteArray &)> neverRan = {});
    static KService::Ptr resolveApplication(const QString &desktopId);
    void launchDesktopService(QLocalSocket *socket, const QJsonObject &request,
                              const KService::Ptr &service, const QList<QUrl> &urls,
                              bool newWindow = false, const QString &widgetKey = {},
                              const std::optional<KServiceAction> &action = std::nullopt);
    void runAudioOutputs(QLocalSocket *socket, const QJsonObject &request);
    void applySystemTheme(QLocalSocket *socket, const QJsonObject &request,
                          bool dark);
    void runNetworkRefresh(QLocalSocket *socket, const QJsonObject &request);
    void runNetworkDetails(QLocalSocket *socket, const QJsonObject &request,
                           const QString &device);
    void runNetworkConnect(QLocalSocket *socket, const QJsonObject &request,
                           const NmConnectRequest &connect);
    void runBluetoothList(QLocalSocket *socket, const QJsonObject &request);
    void powerUnblockedAdapter(QLocalSocket *socket, const QJsonObject &request,
                               const QString &adapter, quint64 revision, int attempt = 0);
    void runTrayIdentify(QLocalSocket *socket, const QJsonObject &request);
    void runDepthGenerate(QLocalSocket *socket, const QJsonObject &request);
    void sendEvent(QLocalSocket *socket, const QJsonObject &event);
    void watchAppMenu(QLocalSocket *socket, const QString &service, const QString &path);
    void unwatchAppMenu();
    void reopenRebuiltGtkMenus(const QDBusMessage &change);
    QString requestId(const QJsonObject &request) const;
    QString operation(const QJsonObject &request) const;

    // Reply cache shared by the periodically polled read operations. Entries
    // are keyed by operation (plus device for network.details) and expire on
    // a TTL or on a matching D-Bus change notification, whichever comes
    // first. Writes invalidate their domain's keys before spawning so the
    // settle-polling the Shell does after a toggle never reads stale state.
    struct CachedReply {
        bool ok = false;
        QJsonObject result;
        QString code;
        QString message;
        bool retryable = true;
        qint64 expiresAt = 0;
    };
    struct PendingReply {
        QPointer<QLocalSocket> socket;
        QJsonObject request;
    };
    bool serveCachedReply(QLocalSocket *socket, const QJsonObject &request,
                          const QString &key);
    void storeReply(const QString &key, int ttlMs, bool ok,
                    const QJsonObject &result = {}, const QString &code = {},
                    const QString &message = {}, bool retryable = false);
    void invalidateReplies(const QString &keyPrefix);
    // Returns true when a fetch already runs and this request was queued, or
    // when the bounded queue rejected it with a reply. False means the caller
    // must start the fetch and finish it with completeInFlight().
    bool queueIfInFlight(const QString &key, QLocalSocket *socket,
                         const QJsonObject &request);
    void completeInFlight(const QString &key, bool ok,
                          const QJsonObject &result = {},
                          const QString &code = {}, const QString &message = {},
                          bool retryable = false, int ttlMs = 0);
    void watchNmPath(const QString &path);
    void unwatchNmPath(const QString &path);
    void watchBluezManager();
    void watchBluezPath(const QString &path);
    void watchBrightnessPath(const QString &service, const QString &path);
    void unwatchBrightnessPath(const QString &key);
    // Removes NM/brightness watches that no operation has re-confirmed within
    // kDbusStaleWatchMs, unlinking their D-Bus match rules. NetworkManager
    // object paths embed counters that increase on every reconnect, so without
    // this the daemon (and the system bus) accumulate one dead subscription
    // per reconnect for the process lifetime.
    void pruneStaleDbusWatches();
    void watchNightLight();
    void startAudioEventWatcher(const QString &pactl);

    bool handleClipboard(QLocalSocket *socket, const QJsonObject &request);
    bool handleApplication(QLocalSocket *socket, const QJsonObject &request);
    QSet<QString> m_widgetOpening;
    QSet<QString> m_widgetQueries;
    QSet<QString> m_widgetTimedOut;
    bool handleFileOperation(QLocalSocket *socket, const QJsonObject &request);
    // Copy/transfer admission: bounds the m_copyPool queue the way
    // queueIfInFlight bounds the reply cache, answering busy(retryable) over
    // the limit. Queued jobs are never cancelled on disconnect.
    bool admitCopyJob(QLocalSocket *socket, const QJsonObject &request);
    void releaseCopyJob();
    bool handleKWin(QLocalSocket *socket, const QJsonObject &request);
    bool handleAppMenu(QLocalSocket *socket, const QJsonObject &request);
    bool handleInput(QLocalSocket *socket, const QJsonObject &request);
    bool handleInputMethodOperation(QLocalSocket *socket, const QJsonObject &request);
    void initKimpanelBridge();
    bool handleAudioOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handlePowerOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleNetworkOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleBluetoothOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleDisplayOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleThemeOperation(QLocalSocket *socket, const QJsonObject &request);
    // Runs a KdeThemeCatalog job (list/install/apply) on the theme pool, off
    // the socket event loop, so a download or kpackagetool6 invocation cannot
    // stall every other client. `job` returns the success payload plus an
    // error string; an empty error means success (responded with `errorCode`
    // and the message otherwise). `onFinished` runs on the socket loop after
    // the response, for releasing per-request busy guards.
    void runThemeJob(QLocalSocket *socket, const QJsonObject &request,
                     const QString &errorCode,
                     std::function<std::pair<QJsonObject, QString>()> job,
                     std::function<void()> onFinished = {});
    // Broadcasts the icon-theme change to running apps, twice: the second
    // broadcast is what actually applies the new theme (see the implementation).
    void notifyIconThemeChanged();
    bool handleDesktopOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleTrayOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleStateOperation(QLocalSocket *socket, const QJsonObject &request);
    bool handleWallpaperOperation(QLocalSocket *socket, const QJsonObject &request);
    void startClipboardHistoryWatcher(QProcess *&watcher,
                                      const QStringList &arguments);
    void runClipboardDecode(QLocalSocket *socket, const QJsonObject &request,
                            const QString &record);
    void runClipboardDelete(QLocalSocket *socket, const QJsonObject &request,
                            const QString &record);
    // Runs `cliphist decode <record>` and hands the raw bytes back. Shared by
    // the thumbnail renderer and the pin store, which both need the decoded
    // payload rather than a copy into the clipboard.
    void runCliphistDecode(const QString &record,
                           std::function<void(bool, const QByteArray &)> done);
    void runWlCopy(const QByteArray &payload, std::function<void(bool)> done);
    void runClipboardThumb(QLocalSocket *socket, const QJsonObject &request,
                           const QString &record);
    void runClipboardPinnedList(QLocalSocket *socket, const QJsonObject &request);
    void runClipboardPinnedId(QLocalSocket *socket, const QJsonObject &request,
                              const QString &record);
    void runClipboardPinnedAdd(QLocalSocket *socket, const QJsonObject &request,
                               const QString &record, const QString &preview);
    void runClipboardPinnedRemove(QLocalSocket *socket, const QJsonObject &request,
                                  const QString &pinId);
    void runClipboardPinnedCopy(QLocalSocket *socket, const QJsonObject &request,
                                const QString &pinId);

    QLocalServer m_server;
    QString m_socketPath;
    QHash<QLocalSocket *, QByteArray> m_buffers;
    QSet<QLocalSocket *> m_windowSubscribers;
    QSet<QLocalSocket *> m_inputMethodSubscribers;
    // One AppMenu is open at a time; only its owner socket hears changes.
    QPointer<QLocalSocket> m_appMenuWatcher;
    QString m_appMenuWatchService;
    QString m_appMenuWatchPath;
    bool m_appMenuChangePending = false;
    // The watched menu's GTK app when it is behind KDE's proxy, and its open
    // (sub)menu ids with how often each was re-reported after a rebuild.
    std::optional<GtkMenuBridge::Address> m_appMenuGtk;
    QHash<int, int> m_appMenuGtkOpen;
    KimpanelBridge *m_kimpanelBridge = nullptr;
    TrashWatcher *m_trashWatcher = nullptr;
    bool m_emptyingTrash = false;
    WidgetPackageIndex::WidgetPackageWatcher *m_widgetPackageWatcher = nullptr;
    WallpaperPalettePublisher m_wallpaperPalette;
    QHash<QLocalSocket *, KeepAwakeLease *> m_keepAwakeLeases;
    // A Shell can reconnect after Quickshell reloads while KWin has no new
    // window event to broadcast. Retain the authoritative last snapshot so a
    // new subscriber never has to wait for unrelated window activity.
    QJsonObject m_latestWindowSnapshot;
    QJsonObject m_latestDesktopSnapshot;
    QProcess *m_textHistoryWatcher = nullptr;
    QProcess *m_imageHistoryWatcher = nullptr;
    ClipboardKeeper *m_clipboardKeeper = nullptr;
    // Used together with KWin's persistent Active setting: the setting keeps
    // the choice across login, while the cookie applies it immediately in the
    // current compositor session (KWin does not hot-reload NightColor Active).
    std::optional<quint32> m_nightLightInhibitionCookie;
    bool m_watchImages = true;
    // clipboard.history.list rides the reply cache; these track the last
    // cliphist output hash + prune time so the thumbs sweep runs only on real
    // changes, not on every panel refresh.
    quint64 m_clipboardHistoryRevision = 0;
    QByteArray m_lastClipboardListHash;
    qint64 m_lastClipboardPruneMs = 0;
    QHash<QString, CachedReply> m_replyCache;
    QHash<QString, QList<PendingReply>> m_inFlightReplies;
    // path -> last re-confirmation (ms since epoch). The paths themselves are
    // stable only while their object lives: NM numbers ActiveConnection/<N>,
    // IP4Config/<N> etc. with counters that increase on every reconnect, so
    // entries age out via pruneStaleDbusWatches() instead of accumulating one
    // D-Bus match rule per reconnect forever.
    QHash<QString, qint64> m_nmWatchedPaths;
    QSet<QString> m_bluezWatchedPaths;
    quint64 m_bluetoothPowerRevision = 0;
    // "service path" pairs: the KDE brightness service name differs between
    // powerdevil generations, so the watch key carries the resolved service.
    // Values are last re-confirmation timestamps, aged out like the NM set.
    QHash<QString, qint64> m_brightnessWatched;
    bool m_bluezManagerWatched = false;
    bool m_nightLightWatched = false;
    QProcess *m_audioEventWatcher = nullptr;
    // file.copy/transfer work runs here so large copies cannot stall the socket
    // event loop. Declared last so it is destroyed first: ~QThreadPool waits
    // for in-flight copies (bounded file IO) before members go away.
    QThreadPool m_copyPool;
    // Queued-or-running copy/transfer jobs. The pool's thread cap bounds only
    // concurrency, so without this counter a slow disk plus a batch-submitting
    // client grows the queue without bound. Guarded by the socket event loop
    // like every other member access.
    int m_copyJobs = 0;
    // Synchronous NM/BlueZ-class D-Bus walks (network.refresh/details) run
    // here off the socket event loop. Declared last so ~QThreadPool waits for
    // in-flight workers (bounded calls) before members go away.
    QThreadPool m_dbusPool;
    // Theme catalog work (downloads, kpackagetool6, archive extraction) runs
    // here off the socket event loop. Declared last so ~QThreadPool waits for
    // in-flight installs before the platform server's other state is torn down.
    QThreadPool m_themePool;
    // Starts the optional AI worker only for AI requests. Kept last so its
    // child process is stopped before the platform server's other state is
    // destroyed. An ONNX failure cannot take down core desktop operations.
    AiWorkerClient m_aiWorker;
};

} // namespace KosPlatform
