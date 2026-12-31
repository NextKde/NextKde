#pragma once

#include <effect/effect.h>
#include <effect/effectwindow.h>

#include <QHash>
#include <QJsonArray>
#include <QList>
#include <QString>
#include <QStringList>
#include <QTimer>

#include <chrono>

namespace KWin
{

class WindowFarewellEffect final : public Effect
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kos.KWin.WindowFarewell")

public:
    WindowFarewellEffect();
    ~WindowFarewellEffect() override;

    static bool supported();

    void reconfigure(ReconfigureFlags flags) override;
#ifdef KOS_KWIN_PAINT_TIME_API
    void prePaintScreen(ScreenPrePaintData &data,
                        std::chrono::milliseconds presentTime) override;
#else
    void prePaintScreen(ScreenPrePaintData &data) override;
#endif
    void postPaintScreen() override;
    bool isActive() const override;

    int requestedEffectChainPosition() const override
    {
        return 50;
    }

public Q_SLOTS:
    // Q_SCRIPTABLE：ExportScriptableSlots 只导业务槽（ExportAllSlots 会把
    // 继承的 QObject::deleteLater 一并导给会话总线）。
    Q_SCRIPTABLE QString play(const QString &kind);
    Q_SCRIPTABLE QString status() const;
    // Not part of the shutdown contract: puts the windows back if the session
    // commit fails after play() and the user stays logged in.
    Q_SCRIPTABLE QString restore();

Q_SIGNALS:
    // Emitted once the staggered fade-out has finished. The compositor may be
    // torn down right after it, so listeners must not wait for more.
    void finished(int durationMs);

protected:
#ifdef KOS_KWIN_PAINT_RESULT_API
    bool
#else
    void
#endif
    drawWindow(const RenderTarget &renderTarget, const RenderViewport &viewport,
               EffectWindow *window, int mask, const Region &deviceRegion,
               WindowPaintData &data) override;

private:
    enum class Phase {
        Idle,
        FadingOut,
        Restoring,
        // Faded to zero but kept hidden: the compositor is about to be torn
        // down by the logout, so the windows must not come back.
        Hidden,
    };

    struct Entry {
        // Offset of this window's fade from the timeline origin.
        qint64 startMs = 0;
        qreal opacity = 1.0;
        // Opacity the current Restoring phase started from.
        qreal restoreFrom = 1.0;
    };

    void handleWindowDeleted(EffectWindow *window);
    bool farewellWindow(EffectWindow *window) const;
    QList<EffectWindow *> snapshotWindows() const;
    void startFarewell(const QString &kind, const QList<EffectWindow *> &windows);
    void startRestore(qint64 durationMs);
    void advanceFadeOut(qint64 elapsedMs);
    void advanceRestore(qint64 elapsedMs);
    void finishFadeOut();
    void resetAnimation(const QString &reason);
    qint64 elapsedFadeMs() const;
    qint64 elapsedRestoreMs() const;
    QString phaseName() const;
    QJsonArray windowsJson() const;
    QJsonArray candidatesJson() const;
    QJsonArray diagnosticsJson() const;
    QString resultJson(bool alreadyRunning = false) const;

    QHash<EffectWindow *, Entry> m_entries;
    Phase m_phase = Phase::Idle;
    std::chrono::steady_clock::time_point m_started{};
    std::chrono::steady_clock::time_point m_restoreStarted{};
    // Delays the preview fade-in without rendering frames while the windows
    // are held at zero opacity.
    QTimer m_previewRestoreTimer;
    // Last-resort heal for a failed session commit: if the compositor is still
    // alive long after the fade-out, put the windows back instead of leaving an
    // interactive desktop with every window invisible. In the normal shutdown
    // path KWin is gone within a second and the opaque shell scrim hides the
    // restored windows even if it is not.
    QTimer m_autoRestoreTimer;
    QString m_kind;
    QStringList m_order;
    int m_windowCount = 0;
    int m_durationMs = 0;
    int m_staggerMs = 0;
    qint64 m_restoreMs = 0;
    bool m_preview = false;
    quint64 m_playCount = 0;
};

} // namespace KWin
