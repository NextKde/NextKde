#pragma once

#include <QObject>
#include <QHash>
#include <QTimer>
#include <QPointer>
#include <QElapsedTimer>
#include <QFileSystemWatcher>
#include <functional>
#include <memory>

namespace KWin {
class EffectWindow;
class RenderTarget;
class RenderViewport;
}

namespace KOS {

// Own-window, asynchronous client-edge sampling. No screen readback: other
// windows and wallpaper never enter the decoration's color property.
class TitlebarBlend : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kos.TitlebarBlend")
public:
    using SourcePainter = std::function<bool(KWin::EffectWindow *,
                                             const KWin::RenderTarget &,
                                             const KWin::RenderViewport &)>;
    TitlebarBlend();
    ~TitlebarBlend() override;
    void reload();
    // Consumes the requests queued by the sampler timer. Called from the
    // effect's screen pass, never from a window's own draw: re-rendering a
    // window inside its own drawWindow nests the whole effect chain and can
    // leave the compositor's framebuffer stack pointing at the offscreen
    // target, which loses the very window being sampled.
    void captureInScreenPass(const SourcePainter &);
    void forget(KWin::EffectWindow *);

public Q_SLOTS:
    Q_SCRIPTABLE QString snapshot() const;
    Q_SCRIPTABLE QString titlebarSnapshot() const;

signals:
    // Pushed to the session bus whenever the maximized-window palette (or its
    // availability) changes. Consumers never poll: a static window emits
    // nothing even though its sampleSerial keeps counting.
    Q_SCRIPTABLE void paletteChanged(const QString &snapshot);

private:
    struct Sample;
    bool captureWindow(KWin::EffectWindow *, const SourcePainter &);
    void poll();
    void clear();
    void refreshPanelTarget();
    void requestPanelSample();
    bool wantsWindow(KWin::EffectWindow *) const;
    std::shared_ptr<Sample> sampleFor(KWin::EffectWindow *);
    bool m_enabled = false;
    bool m_decorationEnabled = false;
    bool m_panelEnabled = false;
    int m_panelSegments = 32;
    int m_panelFps = 20;
    bool m_dbusRegistered = false;
    QString m_configPath;
    QFileSystemWatcher m_configWatcher;
    bool m_configWatching = false;
    void armConfigWatch();
    void configChanged();
    QHash<KWin::EffectWindow *, std::shared_ptr<Sample>> m_samples;
    QTimer m_pollTimer;
    QTimer m_panelTimer;
    QElapsedTimer m_panelClock;
    qint64 m_panelTick = 0;
    QPointer<KWin::EffectWindow> m_panelWindow;
    bool m_panelPublished = false;
    bool m_emittedAvailable = false;
    quint64 m_sampleSerial = 0;
};

} // namespace KOS
