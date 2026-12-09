#include "titlebarblend.h"
#ifdef KOS_KWIN_PAINT_RESULT_API
#include <opengl/eglcontext.h>
#endif
#include "contentcolors.h"
#include "titlebarmetrics.h"
#include "../windowappearance/appearanceprotocol.h"

#include <core/output.h>
#include <core/rendertarget.h>
#include <core/renderviewport.h>
#include <effect/effecthandler.h>
#include <effect/effectwindow.h>
#include <opengl/glframebuffer.h>
#include <opengl/gltexture.h>
#include <window.h>
#include <KDecoration3/Decoration>
#include <QDBusConnection>
#include <QDebug>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QStandardPaths>
#include <algorithm>
#include <cmath>

namespace KOS {
namespace {
constexpr qint64 NanosecondsPerSecond = 1'000'000'000;
constexpr int ReadbackTimeout = 500;
constexpr int MaxWidth = 2048;
constexpr int MaxWindows = 64;

bool kosDecoration(KWin::EffectWindow *window)
{
    return window && window->window() && window->window()->decoration()
        && window->window()->decoration()->property(
            WindowAppearance::DecorationAppearanceSupportedProperty).toBool();
}

bool isMaximizedOrFullscreen(KWin::EffectWindow *window)
{
    return window && !window->isDeleted() && window->isVisible() && !window->isMinimized()
        && window->isManaged() && !window->isSpecialWindow() && !window->isSkipSwitcher()
        && (window->isNormalWindow() || window->isDialog())
        && window->window() && !window->window()->isInternal() && !window->window()->isHidden()
        && (window->window()->maximizeMode() == KWin::MaximizeFull || window->isFullScreen())
        && window->isOnCurrentDesktop();
}

KWin::EffectWindow *resolveMaximizedPanelWindow()
{
    if (!KWin::effects) return nullptr;
    if (auto *active = KWin::effects->activeWindow(); isMaximizedOrFullscreen(active)) {
        return active;
    }
    const auto windows = KWin::effects->stackingOrder();
    for (auto it = windows.crbegin(); it != windows.crend(); ++it) {
        if (isMaximizedOrFullscreen(*it)) {
            return *it;
        }
    }
    return nullptr;
}

bool maximizedPanelWindow(KWin::EffectWindow *window)
{
    return window && window == resolveMaximizedPanelWindow();
}

bool eligible(KWin::EffectWindow *window, bool panel)
{
    if (!window || !window->isVisible() || !window->isManaged()
        || window->isSpecialWindow() || window->isSkipSwitcher()
        || (!window->isNormalWindow() && !window->isDialog())
        || !window->window() || window->window()->isInternal()) return false;
    // The external panel follows fully maximized or fullscreen active windows.
    if (panel && maximizedPanelWindow(window)) return true;
    return !window->isFullScreen() && kosDecoration(window);
}

void damageClientEdge(KWin::EffectWindow *window)
{
    const QRectF client = window->window()->clientGeometry();
    const qreal scale = std::min<qreal>(1.0, MaxWidth / std::max<qreal>(1.0, client.width()));
    KWin::effects->addRepaint(KWin::RectF(client.x(), client.y(), client.width(),
        std::min(client.height(), 4.0 / scale + 1.0)));
}

bool similar(const QVariantList &old, const QVariantList &colors)
{
    if (old.size() != colors.size()) return false;
    for (qsizetype i = 0; i < colors.size(); ++i) {
        const QColor a = old[i].value<QColor>();
        const QColor b = colors[i].value<QColor>();
        if (!a.isValid() || std::abs(a.red() - b.red()) > 2
            || std::abs(a.green() - b.green()) > 2
            || std::abs(a.blue() - b.blue()) > 2) return false;
    }
    return true;
}
}

struct TitlebarBlend::Sample {
    QPointer<KWin::EffectWindow> window;
    QPointer<QObject> decoration;
    QSizeF clientSize;
    qreal scale = 0;
    bool dirty = true;
    bool captureRequested = false;
    QList<QColor> colors;
    QByteArray pixels;
    QString panelJson;
    QString panelPrefix;
    QString panelScreen;
    int segments = 0;
    quint64 serial = 0;
    QElapsedTimer pending;
    std::unique_ptr<KWin::GLTexture> texture;
    std::unique_ptr<KWin::GLFramebuffer> framebuffer;
    TitlebarPixelReadback readback;
};

TitlebarBlend::TitlebarBlend()
{
    m_pollTimer.setTimerType(Qt::PreciseTimer);
    m_pollTimer.setInterval(4);
    connect(&m_pollTimer, &QTimer::timeout, this, &TitlebarBlend::poll);
    m_panelTimer.setTimerType(Qt::PreciseTimer);
    m_panelTimer.setSingleShot(true);
    connect(&m_panelTimer, &QTimer::timeout, this, &TitlebarBlend::requestPanelSample);
    connect(KWin::effects, &KWin::EffectsHandler::windowActivated, this,
        [this](KWin::EffectWindow *window) {
            refreshPanelTarget();
            if (!m_enabled || !eligible(window, m_panelEnabled)) return;
            if (const auto sample = m_samples.value(window)) sample->dirty = true;
            KWin::effects->addRepaint(window->frameGeometry());
        });
    const auto watchMaximized = [this](KWin::EffectWindow *window) {
        connect(window, &KWin::EffectWindow::windowMaximizedStateChanged, this,
            [this](KWin::EffectWindow *, bool, bool) { refreshPanelTarget(); });
        connect(window, &KWin::EffectWindow::windowFullScreenChanged, this,
            [this](KWin::EffectWindow *) { refreshPanelTarget(); });
        connect(window, &KWin::EffectWindow::minimizedChanged, this,
            [this](KWin::EffectWindow *) { refreshPanelTarget(); });
        if (auto *native = window->window()) {
            connect(native, &KWin::Window::maximizedChanged, this,
                [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
            connect(native, &KWin::Window::minimizedChanged, this,
                [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
            connect(native, &KWin::Window::fullScreenChanged, this,
                [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
            connect(native, &KWin::Window::hiddenChanged, this,
                [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
            connect(native, &KWin::Window::desktopsChanged, this,
                [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
            connect(native, &KWin::Window::outputChanged, this,
                [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
        }
    };
    connect(KWin::effects, &KWin::EffectsHandler::windowAdded, this,
        [this, watchMaximized](KWin::EffectWindow *window) {
            watchMaximized(window);
            refreshPanelTarget();
        });
    connect(KWin::effects, &KWin::EffectsHandler::windowClosed, this,
        [this](KWin::EffectWindow *) { refreshPanelTarget(); }, Qt::QueuedConnection);
    connect(KWin::effects, &KWin::EffectsHandler::windowDeleted, this,
        [this](KWin::EffectWindow *window) {
            forget(window);
            refreshPanelTarget();
        });
    connect(KWin::effects, &KWin::EffectsHandler::desktopChanged, this,
        [this] { refreshPanelTarget(); });
    connect(KWin::effects, &KWin::EffectsHandler::stackingOrderChanged, this,
        [this] { refreshPanelTarget(); }, Qt::QueuedConnection);
    for (auto *window : KWin::effects->stackingOrder()) watchMaximized(window);
    auto bus = QDBusConnection::sessionBus();
    if (bus.registerService(QStringLiteral("org.kos.TitlebarBlend"))) {
        m_dbusRegistered = bus.registerObject(QStringLiteral("/org/kos/TitlebarBlend"),
            this, QDBusConnection::ExportScriptableSlots | QDBusConnection::ExportScriptableSignals);
        if (!m_dbusRegistered) bus.unregisterService(QStringLiteral("org.kos.TitlebarBlend"));
    }
    if (!m_dbusRegistered) qWarning() << "KOS: adaptive panel color interface unavailable";
    reload();
    armConfigWatch();
}

void TitlebarBlend::armConfigWatch()
{
    // Settings rewrites window-integration.json atomically, so the file inode
    // changes; watching the directory as well re-arms the watch. Without this
    // the appearance sliders would only reach KWin on the next reconfigure.
    if (!m_configWatcher.files().contains(m_configPath) && QFileInfo::exists(m_configPath)) {
        m_configWatcher.addPath(m_configPath);
    }
    const QString directory = QFileInfo(m_configPath).absolutePath();
    if (!m_configWatcher.directories().contains(directory)) {
        m_configWatcher.addPath(directory);
    }
    if (!m_configWatching) {
        m_configWatching = true;
        connect(&m_configWatcher, &QFileSystemWatcher::fileChanged, this,
            [this](const QString &) { configChanged(); });
        connect(&m_configWatcher, &QFileSystemWatcher::directoryChanged, this,
            [this](const QString &) { configChanged(); });
    }
}

void TitlebarBlend::configChanged()
{
    armConfigWatch();
    reload();
}

TitlebarBlend::~TitlebarBlend()
{
    if (m_dbusRegistered) {
        auto bus = QDBusConnection::sessionBus();
        bus.unregisterObject(QStringLiteral("/org/kos/TitlebarBlend"));
        bus.unregisterService(QStringLiteral("org.kos.TitlebarBlend"));
    }
    clear();
}

void TitlebarBlend::reload()
{
    m_configPath = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
        + QStringLiteral("/kos/window-integration.json");
    QFile file(m_configPath);
    bool decoration = false;
    bool panel = false;
    int segments = 32;
    int fps = 20;
    if (file.exists()) {
        if (!file.open(QIODevice::ReadOnly) || file.size() > 65536) return;
        QJsonParseError error;
        const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
        if (error.error != QJsonParseError::NoError || !doc.isObject()) return;
        decoration = doc.object().value(QStringLiteral("contentAdaptiveTitlebar")).toBool(false);
        panel = doc.object().value(QStringLiteral("contentAdaptivePanel")).toBool(false);
        segments = std::clamp(doc.object().value(QStringLiteral("adaptivePanelSegments")).toInt(32), 16, 320);
        fps = std::clamp(doc.object().value(QStringLiteral("adaptivePanelFps")).toInt(20), 1, 60);
    }
    m_decorationEnabled = decoration;
    m_panelEnabled = panel;
    m_panelSegments = segments;
    m_panelFps = fps;
    m_enabled = decoration || panel;
    clear();
    refreshPanelTarget();
}

QString TitlebarBlend::snapshot() const
{
    auto *target = resolveMaximizedPanelWindow();
    const auto sample = m_samples.value(target);
    if (!m_panelEnabled || !target || !sample
        || sample->panelJson.isEmpty() || sample->segments != m_panelSegments
        || !eligible(target, true)
        || QSizeF(target->window()->clientGeometry().size()) != sample->clientSize) {
        return QStringLiteral("{\"available\":false}");
    }
    // High-frequency consumers get an implicitly shared cached string: no per-call
    // color conversion, JSON allocation or luminance calculation.
    return sample->panelJson;
}

QString TitlebarBlend::titlebarSnapshot() const
{
    auto *active = KWin::effects->activeWindow();
    const auto sample = m_samples.value(active);
    if (!m_decorationEnabled || !wantsWindow(active) || !kosDecoration(active)
        || !sample || sample->colors.isEmpty()
        || QSizeF(active->window()->clientGeometry().size()) != sample->clientSize)
        return QStringLiteral("{\"available\":false}");
    const QJsonObject result{
        {QStringLiteral("available"), true}, {QStringLiteral("segments"), int(sample->colors.size())},
        {QStringLiteral("targetFps"), m_panelFps},
        {QStringLiteral("sampleSerial"), double(sample->serial)},
        {QStringLiteral("maximized"), maximizedPanelWindow(active)},
        {QStringLiteral("fullscreen"), false},
        {QStringLiteral("cachedWindows"), int(m_samples.size())}};
    return QString::fromUtf8(QJsonDocument(result).toJson(QJsonDocument::Compact));
}

bool TitlebarBlend::wantsWindow(KWin::EffectWindow *window) const
{
    if (!m_enabled || !eligible(window, m_panelEnabled) || !window->isOnCurrentDesktop()) return false;
    return (m_panelEnabled && maximizedPanelWindow(window))
        || (m_decorationEnabled && kosDecoration(window) && !window->isFullScreen());
}

std::shared_ptr<TitlebarBlend::Sample> TitlebarBlend::sampleFor(KWin::EffectWindow *window)
{
    auto sample = m_samples.value(window);
    if (!sample && m_samples.size() < MaxWindows) {
        sample = std::make_shared<Sample>();
        sample->window = window;
        m_samples.insert(window, sample);
    }
    return sample;
}

void TitlebarBlend::refreshPanelTarget()
{
    auto *target = m_panelEnabled ? resolveMaximizedPanelWindow() : nullptr;
    if (target && !eligible(target, true)) target = nullptr;
    if (target == m_panelWindow && m_panelTimer.isActive()
        && (target != nullptr ? m_panelPublished : !m_emittedAvailable)) return;
    // Compute targetChanged BEFORE forget(previous), because forget() clears
    // m_panelWindow and would otherwise hide transitions from a CSD window to nullptr.
    auto *previous = m_panelWindow.data();
    const bool targetChanged = (previous != target);
    if (previous && previous != target
        && (!m_decorationEnabled || !kosDecoration(previous))) forget(previous);
    m_panelWindow = target;
    if (targetChanged) {
        m_panelPublished = false;
    }
    if (!target) {
        if (m_emittedAvailable && m_dbusRegistered) {
            m_emittedAvailable = false;
            emit paletteChanged(QStringLiteral("{\"available\":false}"));
        }
    } else if (targetChanged || !m_panelPublished) {
        if (const auto sample = sampleFor(target)) {
            sample->captureRequested = true;
            sample->dirty = true;
            damageClientEdge(target);
        }
    }
    if (m_panelTimer.isActive()) return;
    const auto windows = KWin::effects->stackingOrder();
    const bool any = std::any_of(windows.cbegin(), windows.cend(),
        [this](auto *window) { return wantsWindow(window); });
    if (!any) return;
    m_panelClock.start();
    m_panelTick = 0;
    requestPanelSample();
}

void TitlebarBlend::requestPanelSample()
{
    // Reconcile the active maximized panel target first so any window that
    // minimized, closed, or changed desktops without firing a dedicated signal
    // immediately transitions out of the old palette.
    if (m_panelEnabled) {
        auto *expected = resolveMaximizedPanelWindow();
        if (expected && !eligible(expected, true)) expected = nullptr;
        if (expected != m_panelWindow) {
            auto *previous = m_panelWindow.data();
            if (previous && (!m_decorationEnabled || !kosDecoration(previous))) forget(previous);
            m_panelWindow = expected;
            m_panelPublished = false;
        }
        if (!m_panelWindow && m_emittedAvailable && m_dbusRegistered) {
            m_emittedAvailable = false;
            emit paletteChanged(QStringLiteral("{\"available\":false}"));
        }
    }

    // One shared deadline clock serves both consumers. Hidden/minimized and
    // off-desktop windows release their caches; ordinary visible SSD windows
    // retain the same resolution/cadence as the maximized panel source.
    QList<KWin::EffectWindow *> retired;
    for (auto it = m_samples.cbegin(); it != m_samples.cend(); ++it)
        if (!wantsWindow(it.key())) retired.append(it.key());
    for (auto *window : retired) forget(window);

    bool any = false;
    const auto windows = KWin::effects->stackingOrder();
    for (auto *window : windows) {
        if (!wantsWindow(window)) continue;
        const auto sample = sampleFor(window);
        if (!sample) continue;
        any = true;
        // If the panel target hasn't published its palette yet (e.g. its
        // previous damage landed during a transformed animation frame where
        // captureInScreenPass was skipped), re-damage it so it cannot stall.
        if (sample->captureRequested) {
            if (window == m_panelWindow && !m_panelPublished && !sample->readback.pending()) {
                sample->dirty = true;
                damageClientEdge(window);
            }
            continue;
        }
        sample->captureRequested = true;
        sample->dirty = true;
        damageClientEdge(window);
    }
    if (!any) {
        m_panelTimer.stop();
        if (m_emittedAvailable && m_dbusRegistered) {
            m_emittedAvailable = false;
            emit paletteChanged(QStringLiteral("{\"available\":false}"));
        }
        return;
    }

    // Fractional frame periods (60 Hz = 16.666... ms) use absolute deadlines.
    // Alternate 16/17 ms waits without drifting or generating catch-up bursts.
    const qint64 now = m_panelClock.nsecsElapsed();
    const auto deadline = [this](qint64 tick) {
        return (tick / m_panelFps) * NanosecondsPerSecond
            + (tick % m_panelFps) * NanosecondsPerSecond / m_panelFps;
    };
    ++m_panelTick;
    if (deadline(m_panelTick) <= now) {
        m_panelTick = (now / NanosecondsPerSecond) * m_panelFps
            + (now % NanosecondsPerSecond) * m_panelFps / NanosecondsPerSecond + 1;
    }
    const qint64 delay = deadline(m_panelTick) - now;
    m_panelTimer.start(std::max(1, int((delay + 999'999) / 1'000'000)));
}

void TitlebarBlend::clear()
{
    m_pollTimer.stop();
    m_panelTimer.stop();
    m_panelWindow.clear();
    m_panelPublished = false;
    if (m_emittedAvailable && m_dbusRegistered) {
        m_emittedAvailable = false;
        emit paletteChanged(QStringLiteral("{\"available\":false}"));
    }
    if (!m_samples.isEmpty()) KWin::effects->makeOpenGLContextCurrent();
    for (const auto &sample : std::as_const(m_samples)) {
        if (sample->decoration) {
            sample->decoration->setProperty(WindowAppearance::DecorationContentColorsProperty, QVariant());
        }
    }
    m_samples.clear();
}

void TitlebarBlend::forget(KWin::EffectWindow *window)
{
    const bool wasPanel = (m_panelWindow == window);
    if (wasPanel) {
        m_panelWindow.clear();
        m_panelPublished = false;
    }
    const auto sample = m_samples.take(window);
    if (!sample) return;
    KWin::effects->makeOpenGLContextCurrent();
    if (sample->decoration) {
        sample->decoration->setProperty(WindowAppearance::DecorationContentColorsProperty, QVariant());
    }
}

void TitlebarBlend::captureInScreenPass(const SourcePainter &paint)
{
    if (!m_enabled) return;
    // Self-heal if a client-initiated maximize/minimize/restore changed the
    // topmost maximized window without firing an EffectWindow signal first.
    if (m_panelEnabled) {
        auto *expected = resolveMaximizedPanelWindow();
        if (expected != m_panelWindow || (expected && !m_panelTimer.isActive())
            || (!expected && m_emittedAvailable)) {
            refreshPanelTarget();
        }
    }
    const auto windows = m_samples.keys();
    for (auto *window : windows) {
        const auto sample = m_samples.value(window);
        if (!sample || sample->readback.pending() || !sample->dirty
            || !sample->captureRequested)
            continue;
        captureWindow(window, paint);
    }
}

bool TitlebarBlend::captureWindow(KWin::EffectWindow *window, const SourcePainter &paint)
{
    if (!m_enabled) return false;
    if (!wantsWindow(window)) {
        forget(window);
        return false;
    }
    if (!m_panelTimer.isActive()) refreshPanelTarget();
    const int segments = m_panelSegments;
    const auto sample = sampleFor(window);
    if (!sample) return false;
    auto *native = window->window();
    QObject *decoration = native->decoration();
    const QRectF client = native->clientGeometry();
    if (client.width() < 16 || client.height() < 4) return false;
    // The small isolated target is sRGB; KWin performs its usual source color
    // conversion while drawing. It is independent of output origin/rotation.
    const qreal scale = std::min<qreal>(1.0, MaxWidth / client.width());
    if (sample->clientSize != client.size() || sample->decoration != decoration
        || sample->scale != scale || sample->segments != segments) {
        KWin::effects->makeOpenGLContextCurrent();
        sample->readback.discard();
        if (sample->decoration && sample->decoration != decoration)
            sample->decoration->setProperty(WindowAppearance::DecorationContentColorsProperty, QVariant());
        sample->colors.clear();
        sample->panelJson.clear();
        sample->panelPrefix.clear();
        sample->segments = segments;
        sample->clientSize = client.size();
        sample->decoration = decoration;
        sample->scale = scale;
        sample->dirty = true;
    }
    if (sample->readback.pending() || !sample->dirty || !sample->captureRequested) return false;

    // Round inward so the top sample row never crosses into the SSD itself.
    const int left = int(std::ceil(client.left() * scale));
    const int top = int(std::ceil(client.top() * scale));
    const int width = int(std::floor(client.right() * scale)) - left;
    const int height = std::min(4, int(std::floor(client.bottom() * scale)) - top);
    if (width <= 0 || height <= 0) return false;
    const QSize pixels(width, height);
    const KWin::RectF strip(left / scale, top / scale, width / scale, height / scale);
    KWin::effects->makeOpenGLContextCurrent();
    if (!sample->texture || sample->texture->size() != pixels) {
        sample->framebuffer.reset();
        sample->texture = KWin::GLTexture::allocate(GL_RGBA8, pixels);
        if (!sample->texture) { sample->captureRequested = false; return false; }
        sample->texture->setFilter(GL_LINEAR);
        sample->texture->setWrapMode(GL_CLAMP_TO_EDGE);
        sample->framebuffer = std::make_unique<KWin::GLFramebuffer>(sample->texture.get());
    }
    if (!sample->framebuffer || !sample->framebuffer->valid()) {
        sample->captureRequested = false;
        return false;
    }
    KWin::RenderTarget target(sample->framebuffer.get());
    KWin::RenderViewport viewport(strip, scale, target, QPoint());
#ifdef KOS_KWIN_PAINT_RESULT_API
    auto *sourceContext = KWin::EglContext::currentContext();
#endif
    KWin::GLFramebuffer::pushFramebuffer(sample->framebuffer.get());
    const bool scissor = glIsEnabled(GL_SCISSOR_TEST);
    GLfloat clearColor[4];
    glGetFloatv(GL_COLOR_CLEAR_VALUE, clearColor);
    glDisable(GL_SCISSOR_TEST);
    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT);
    glClearColor(clearColor[0], clearColor[1], clearColor[2], clearColor[3]);
    if (scissor) glEnable(GL_SCISSOR_TEST);
    const bool painted = paint(window, target, viewport);
#ifdef KOS_KWIN_PAINT_RESULT_API
    // A reset/multi-GPU upload may lose the context while drawing. Its FBO
    // stack cannot be popped from another (or null) context; retry later,
    // matching ContinuousClip's source-capture failure path.
    if (KWin::EglContext::currentContext() != sourceContext) {
        sample->dirty = true;
        sample->captureRequested = false;
        return false;
    }
#endif
    const bool queued = painted && sample->readback.enqueue(target, QRect(QPoint(), pixels));
    KWin::GLFramebuffer::popFramebuffer();
    sample->dirty = false;
    sample->captureRequested = false;
    if (queued) {
        sample->pending.start();
        if (!m_pollTimer.isActive()) m_pollTimer.start();
    }
    return queued;
}

void TitlebarBlend::poll()
{
    KWin::effects->makeOpenGLContextCurrent();
    bool pending = false;
    for (const auto &sample : std::as_const(m_samples)) {
        if (!sample->readback.pending()) continue;
        // Results captured before a resize/decoration switch must not leak into
        // the new window state, even if it has not painted again yet.
        if (!wantsWindow(sample->window)
            || sample->window->window()->decoration() != sample->decoration
            || QSizeF(sample->window->window()->clientGeometry().size()) != sample->clientSize) {
            sample->readback.discard();
            continue;
        }
        if (!sample->readback.take(sample->pixels)) {
            if (sample->pending.elapsed() > ReadbackTimeout) sample->readback.discard();
            if (!sample->readback.pending()) sample->captureRequested = false;
            pending = pending || sample->readback.pending();
            continue;
        }
        ++sample->serial;
        // If a tick arrived during an unusually slow GPU read, retry only the
        // latest retained request now that the one in-flight buffer is free.
        if (sample->captureRequested) damageClientEdge(sample->window);
        const auto colors = sampleContentEdge(sample->pixels, sample->readback.rect().size(), sample->segments);
        const bool colorsChanged = sample->colors != colors;
        sample->colors = colors;
        sample->panelJson.clear();
        if (m_panelEnabled && maximizedPanelWindow(sample->window)
            && sample->segments == m_panelSegments && !colors.isEmpty()) {
            const QString screen = sample->window->screen() ? sample->window->screen()->name() : QString();
            const bool fullscreen = sample->window->isFullScreen();
            const bool maximized = sample->window->window()->maximizeMode() == KWin::MaximizeFull;
            const bool prefixChanged = colorsChanged || sample->panelPrefix.isEmpty()
                || sample->panelScreen != screen;
            if (prefixChanged) {
                QJsonArray hex;
                qreal luminance = 0;
                const auto linear = [](qreal c) {
                    return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
                };
                for (const QColor &color : colors) {
                    hex.append(color.name());
                    luminance += 0.2126 * linear(color.redF())
                        + 0.7152 * linear(color.greenF()) + 0.0722 * linear(color.blueF());
                }
                luminance /= colors.size();
                const QString foreground = (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05)
                    ? QStringLiteral("#000000") : QStringLiteral("#ffffff");
                const QJsonObject result{
                    {QStringLiteral("available"), true}, {QStringLiteral("colors"), hex},
                    {QStringLiteral("foreground"), foreground},
                    {QStringLiteral("screen"), screen},
                    {QStringLiteral("fullscreen"), fullscreen}, {QStringLiteral("maximized"), maximized},
                    {QStringLiteral("segments"), m_panelSegments}, {QStringLiteral("targetFps"), m_panelFps}};
                sample->panelPrefix = QString::fromUtf8(QJsonDocument(result).toJson(QJsonDocument::Compact));
                sample->panelPrefix.chop(1);
                sample->panelScreen = screen;
            }
            // Static windows only update a counter, not 320 hex strings or
            // luminance calculations on every tick.
            sample->panelJson = sample->panelPrefix + QStringLiteral(",\"sampleSerial\":")
                + QString::number(++m_sampleSerial) + QLatin1Char('}');
            if ((prefixChanged || !m_panelPublished) && m_panelWindow == sample->window && m_dbusRegistered) {
                m_panelPublished = true;
                m_emittedAvailable = true;
                emit paletteChanged(sample->panelJson);
            }
        }
        if (!colorsChanged) continue;
        if (!sample->decoration || !m_decorationEnabled || !kosDecoration(sample->window)) continue;
        // Both destinations consume the same sampled palette. The decoration
        // caches its gradient/contrast instead of rebuilding them in paint().
        QVariantList value;
        for (const auto &color : colors) value.append(color);
        const auto old = sample->decoration->property(
            WindowAppearance::DecorationContentColorsProperty).toList();
        if (!similar(old, value)) {
            sample->decoration->setProperty(WindowAppearance::DecorationContentColorsProperty,
                value.isEmpty() ? QVariant() : QVariant(value));
        }
    }
    if (!pending) m_pollTimer.stop();
}

} // namespace KOS
