#include "windowfarewelleffect.h"

#include <effect/effecthandler.h>
#include <main.h>
#include <window.h>

#include <QDBusConnection>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLoggingCategory>

#include <algorithm>
#include <cmath>

Q_LOGGING_CATEGORY(KWIN_KOS_FAREWELL, "kwin_effect_kos_farewell")

namespace KWin
{

namespace
{
constexpr auto dbusPath = "/KOSWindowFarewell";

// Per-window fade, stagger budget and the total cap are a hard contract with
// the Shell's SessionDeparture state machine: it blacks the screen and commits
// the logout right after durationMs + a small margin, so the effect must never
// outlive the reported duration.
constexpr qint64 kFadePerWindowMs = 260;
constexpr qint64 kStaggerCapMs = 90;
constexpr qint64 kStaggerSpreadMs = 720;
constexpr qint64 kMaxDurationMs = 1200;
// Preview only: the Shell fades its black scrim in right after durationMs, so
// hold the windows hidden while the scrim is opaque and restore them together
// with the scrim's own 320ms fade back.
constexpr qint64 kPreviewHoldMs = 420;
constexpr qint64 kRestoreMs = 380;
// restore(): a caller-driven cancellation that runs before the compositor is
// torn down; shorter than the preview restore because it is a correction.
constexpr qint64 kCancelRestoreMs = 220;
// Non-preview fade-outs hold the windows hidden until the compositor exits. If
// it is still alive ten seconds later the session commit must have failed, so
// the windows are brought back behind the Shell's (already opaque) scrim.
constexpr int kAutoRestoreAfterMs = 10000;

qreal smoothStep(qreal value)
{
    const qreal clamped = std::clamp(value, 0.0, 1.0);
    return clamped * clamped * (3.0 - 2.0 * clamped);
}

} // namespace

WindowFarewellEffect::WindowFarewellEffect()
{
    reconfigure(ReconfigureAll);

    m_previewRestoreTimer.setSingleShot(true);
    connect(&m_previewRestoreTimer, &QTimer::timeout, this, [this]() {
        if (m_phase == Phase::Hidden)
            startRestore(kRestoreMs);
    });
    m_autoRestoreTimer.setSingleShot(true);
    connect(&m_autoRestoreTimer, &QTimer::timeout, this, [this]() {
        if (m_phase != Phase::Hidden || m_preview)
            return;
        qCWarning(KWIN_KOS_FAREWELL)
            << "compositor still alive" << kAutoRestoreAfterMs
            << "ms after the farewell; restoring the windows in case the"
               " session commit failed";
        startRestore(kCancelRestoreMs);
    });

    // A tracked window can be destroyed mid-animation (clients exit on logout).
    // Dropping its entry is the only cleanup needed: this effect never holds a
    // window reference, so there is nothing to release and nothing to reenter.
    connect(effects, &EffectsHandler::windowDeleted,
            this, &WindowFarewellEffect::handleWindowDeleted);

    auto bus = QDBusConnection::sessionBus();
    if (!bus.registerObject(QString::fromLatin1(dbusPath), this,
                            QDBusConnection::ExportScriptableSlots
                                | QDBusConnection::ExportAllSignals)) {
        qCWarning(KWIN_KOS_FAREWELL)
            << "Unable to register window farewell D-Bus endpoint";
    }
    qCInfo(KWIN_KOS_FAREWELL) << "Loaded window farewell effect; D-Bus ready at"
                              << dbusPath;
}

WindowFarewellEffect::~WindowFarewellEffect()
{
    m_previewRestoreTimer.stop();
    m_autoRestoreTimer.stop();
    QDBusConnection::sessionBus().unregisterObject(QString::fromLatin1(dbusPath));
    // Plain EffectWindow pointers are keys only; windowDeleted drops them while
    // they are alive. Clearing here can never reenter the window system, so
    // effect unload and compositor teardown both stay safe.
    m_entries.clear();
    m_order.clear();
}

bool WindowFarewellEffect::supported()
{
    return effects->animationsSupported();
}

void WindowFarewellEffect::reconfigure(ReconfigureFlags flags)
{
    Q_UNUSED(flags)
}

void WindowFarewellEffect::handleWindowDeleted(EffectWindow *window)
{
    m_entries.remove(window);
    if (m_phase == Phase::Hidden && m_entries.isEmpty())
        resetAnimation(QStringLiteral("all-windows-deleted"));
}

bool WindowFarewellEffect::farewellWindow(EffectWindow *window) const
{
    if (!window || window->isDeleted() || window->isMinimized()
            || !window->isVisible() || !window->isOnCurrentDesktop()) {
        return false;
    }
    // Application windows only: the Shell's own panels, docks, notification
    // popups and the farewell overlay are layer-shell surfaces and must stay
    // on screen until the compositor exits.
    const WindowType type = window->windowType();
    if (type != WindowType::Normal && type != WindowType::Dialog
            && type != WindowType::Utility) {
        return false;
    }
    // Wayland layer-shell surfaces (the Shell's panels, notification popups
    // and the farewell overlay itself) report a managed window type but are
    // not placeable; they must stay on screen until the compositor exits.
    if (Window *internal = window->window()) {
        if (!internal->isPlaceable())
            return false;
    }
    return !window->isSpecialWindow();
}

QList<EffectWindow *> WindowFarewellEffect::snapshotWindows() const
{
    QList<EffectWindow *> windows;
    // EffectsHandler::stackingOrder() is bottom-to-top; the farewell plays
    // top-to-bottom so the frontmost window starts leaving first.
    const QList<EffectWindow *> stacking = effects->stackingOrder();
    windows.reserve(stacking.size());
    for (auto it = stacking.crbegin(); it != stacking.crend(); ++it) {
        if (farewellWindow(*it))
            windows.append(*it);
    }
    return windows;
}

void WindowFarewellEffect::startFarewell(const QString &kind,
                                         const QList<EffectWindow *> &windows)
{
    m_entries.clear();
    m_order.clear();
    m_windowCount = static_cast<int>(windows.size());
    m_staggerMs = 0;
    if (m_windowCount > 1) {
        m_staggerMs = static_cast<int>(std::min<qint64>(
            kStaggerCapMs, kStaggerSpreadMs / (m_windowCount - 1)));
    }
    m_durationMs = static_cast<int>(std::min<qint64>(
        kMaxDurationMs,
        qint64(m_staggerMs) * (m_windowCount - 1) + kFadePerWindowMs));
    const qint64 spread = m_windowCount > 1 ? m_durationMs - kFadePerWindowMs : 0;
    for (int index = 0; index < m_windowCount; ++index) {
        Entry entry;
        entry.startMs = m_windowCount > 1
            ? std::llround(qreal(index) * spread / (m_windowCount - 1))
            : 0;
        entry.opacity = 1.0;
        entry.restoreFrom = 1.0;
        m_entries.insert(windows.at(index), entry);
        m_order.append(windows.at(index)->internalId().toString());
    }
    m_kind = kind;
    m_preview = kind == QLatin1String("preview");
    m_restoreMs = 0;
    m_started = std::chrono::steady_clock::now();
    m_phase = Phase::FadingOut;
    ++m_playCount;

    qCInfo(KWIN_KOS_FAREWELL).nospace()
        << "farewell start kind=" << kind << " windows=" << m_windowCount
        << " staggerMs=" << m_staggerMs << " durationMs=" << m_durationMs
        << " order(top-bottom)=" << m_order.join(QLatin1Char(','));
    effects->addRepaintFull();
}

void WindowFarewellEffect::advanceFadeOut(qint64 elapsedMs)
{
    for (auto it = m_entries.begin(); it != m_entries.end(); ++it) {
        const qreal progress = std::clamp(
            qreal(elapsedMs - it->startMs) / qreal(kFadePerWindowMs), 0.0, 1.0);
        it->opacity = 1.0 - smoothStep(progress);
    }
    if (elapsedMs >= m_durationMs) {
        finishFadeOut();
        return;
    }
    effects->addRepaintFull();
}

void WindowFarewellEffect::finishFadeOut()
{
    if (m_entries.isEmpty()) {
        // Every snapshot window was destroyed while fading (clients exiting on
        // logout). Nothing is left to hold hidden.
        resetAnimation(QStringLiteral("fade-out-empty"));
        return;
    }
    for (auto it = m_entries.begin(); it != m_entries.end(); ++it)
        it->opacity = 0.0;
    m_phase = Phase::Hidden;
    Q_EMIT finished(m_durationMs);
    if (m_preview) {
        qCInfo(KWIN_KOS_FAREWELL)
            << "farewell fade-out complete (preview), restoring after"
            << kPreviewHoldMs << "ms at durationMs=" << m_durationMs;
        m_restoreMs = kRestoreMs;
        m_previewRestoreTimer.start(static_cast<int>(kPreviewHoldMs));
    } else {
        qCInfo(KWIN_KOS_FAREWELL)
            << "farewell fade-out complete, windows held hidden durationMs="
            << m_durationMs;
        m_autoRestoreTimer.start(kAutoRestoreAfterMs);
    }
    effects->addRepaintFull();
}

void WindowFarewellEffect::startRestore(qint64 durationMs)
{
    if (m_phase == Phase::Idle)
        return;
    m_previewRestoreTimer.stop();
    m_autoRestoreTimer.stop();
    for (auto it = m_entries.begin(); it != m_entries.end(); ++it)
        it->restoreFrom = it->opacity;
    m_restoreMs = std::max<qint64>(durationMs, 1);
    m_restoreStarted = std::chrono::steady_clock::now();
    m_phase = Phase::Restoring;
    qCInfo(KWIN_KOS_FAREWELL).nospace()
        << "farewell restore start windows=" << m_entries.size()
        << " durationMs=" << m_restoreMs;
    effects->addRepaintFull();
}

void WindowFarewellEffect::advanceRestore(qint64 elapsedMs)
{
    const qreal progress = std::clamp(qreal(elapsedMs) / qreal(m_restoreMs),
                                      0.0, 1.0);
    const qreal eased = smoothStep(progress);
    for (auto it = m_entries.begin(); it != m_entries.end(); ++it)
        it->opacity = it->restoreFrom + (1.0 - it->restoreFrom) * eased;
    if (elapsedMs >= m_restoreMs) {
        qCInfo(KWIN_KOS_FAREWELL)
            << "farewell restore complete, windows are back";
        resetAnimation(QStringLiteral("restored"));
        return;
    }
    effects->addRepaintFull();
}

void WindowFarewellEffect::resetAnimation(const QString &reason)
{
    Q_UNUSED(reason)
    m_entries.clear();
    m_order.clear();
    m_phase = Phase::Idle;
    m_kind.clear();
    m_windowCount = 0;
    m_durationMs = 0;
    m_staggerMs = 0;
    m_restoreMs = 0;
    m_preview = false;
    effects->addRepaintFull();
}

qint64 WindowFarewellEffect::elapsedFadeMs() const
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::steady_clock::now() - m_started)
        .count();
}

qint64 WindowFarewellEffect::elapsedRestoreMs() const
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::steady_clock::now() - m_restoreStarted)
        .count();
}

#ifdef KOS_KWIN_PAINT_TIME_API
void WindowFarewellEffect::prePaintScreen(ScreenPrePaintData &data,
                                          std::chrono::milliseconds presentTime)
#else
void WindowFarewellEffect::prePaintScreen(ScreenPrePaintData &data)
#endif
{
    switch (m_phase) {
    case Phase::FadingOut:
        advanceFadeOut(elapsedFadeMs());
        break;
    case Phase::Restoring:
        advanceRestore(elapsedRestoreMs());
        break;
    case Phase::Hidden:
    case Phase::Idle:
        break;
    }
#ifdef KOS_KWIN_PAINT_TIME_API
    effects->prePaintScreen(data, presentTime);
#else
    effects->prePaintScreen(data);
#endif
}

void WindowFarewellEffect::postPaintScreen()
{
    effects->postPaintScreen();
}

bool WindowFarewellEffect::isActive() const
{
    // Hidden is active on purpose: the windows are drawn at zero opacity, so
    // dropping out of the chain would make them pop back before the compositor
    // exits. No repaints are requested in that phase.
    return m_phase != Phase::Idle;
}

#ifdef KOS_KWIN_PAINT_RESULT_API
bool
#else
void
#endif
WindowFarewellEffect::drawWindow(const RenderTarget &renderTarget,
                                 const RenderViewport &viewport,
                                 EffectWindow *window, int mask,
                                 const Region &deviceRegion,
                                 WindowPaintData &data)
{
    const auto it = m_entries.constFind(window);
    if (it != m_entries.cend() && it->opacity < 1.0)
        data.multiplyOpacity(std::clamp(it->opacity, 0.0, 1.0));
#ifdef KOS_KWIN_PAINT_RESULT_API
    return
#endif
        effects->drawWindow(renderTarget, viewport, window, mask, deviceRegion,
                            data);
}

QString WindowFarewellEffect::play(const QString &kind)
{
    if (m_phase != Phase::Idle) {
        qCInfo(KWIN_KOS_FAREWELL)
            << "farewell play ignored, already" << phaseName() << "kind="
            << m_kind << "requested=" << kind;
        return resultJson(true);
    }
    const QList<EffectWindow *> windows = snapshotWindows();
    if (windows.isEmpty()) {
        qCInfo(KWIN_KOS_FAREWELL)
            << "farewell play kind=" << kind << "found no application windows";
        const QJsonObject object{
            {QStringLiteral("ok"), true},
            {QStringLiteral("kind"), kind},
            {QStringLiteral("durationMs"), 0},
            {QStringLiteral("windowCount"), 0},
            {QStringLiteral("staggerMs"), 0},
            {QStringLiteral("phase"), phaseName()},
        };
        return QString::fromUtf8(
            QJsonDocument(object).toJson(QJsonDocument::Compact));
    }
    startFarewell(kind, windows);
    return resultJson();
}

QString WindowFarewellEffect::restore()
{
    if (m_phase == Phase::Idle) {
        return QStringLiteral(
            "{\"ok\":true,\"restored\":false,\"windowCount\":0}");
    }
    const int windows = static_cast<int>(m_entries.size());
    startRestore(kCancelRestoreMs);
    QJsonObject object{
        {QStringLiteral("ok"), true},
        {QStringLiteral("restored"), true},
        {QStringLiteral("windowCount"), windows},
        {QStringLiteral("durationMs"), kCancelRestoreMs},
    };
    return QString::fromUtf8(QJsonDocument(object).toJson(QJsonDocument::Compact));
}

QString WindowFarewellEffect::status() const
{
    const QJsonObject object{
        {QStringLiteral("phase"), phaseName()},
        {QStringLiteral("kind"), m_kind},
        {QStringLiteral("windowCount"), m_windowCount},
        {QStringLiteral("durationMs"), m_durationMs},
        {QStringLiteral("staggerMs"), m_staggerMs},
        {QStringLiteral("fadeMs"), static_cast<qint64>(kFadePerWindowMs)},
        {QStringLiteral("restoreDelayMs"), static_cast<qint64>(kPreviewHoldMs)},
        {QStringLiteral("restoreMs"), m_restoreMs},
        {QStringLiteral("autoRestorePendingMs"),
         m_autoRestoreTimer.isActive() ? m_autoRestoreTimer.remainingTime() : -1},
        {QStringLiteral("elapsedMs"),
         m_phase == Phase::Idle ? 0 : elapsedFadeMs()},
        {QStringLiteral("fadeElapsedMs"),
         m_phase == Phase::Idle ? 0 : elapsedFadeMs()},
        {QStringLiteral("restoreElapsedMs"),
         m_phase == Phase::Restoring ? elapsedRestoreMs() : 0},
        {QStringLiteral("preview"), m_preview},
        {QStringLiteral("playCount"), static_cast<qint64>(m_playCount)},
        {QStringLiteral("active"), isActive()},
        {QStringLiteral("windows"), windowsJson()},
        {QStringLiteral("candidates"), candidatesJson()},
        {QStringLiteral("allWindows"), diagnosticsJson()},
    };
    return QString::fromUtf8(QJsonDocument(object).toJson(QJsonDocument::Compact));
}

QJsonArray WindowFarewellEffect::windowsJson() const
{
    QHash<QString, EffectWindow *> byId;
    byId.reserve(m_entries.size());
    for (auto it = m_entries.cbegin(); it != m_entries.cend(); ++it)
        byId.insert(it.key()->internalId().toString(), it.key());

    QJsonArray array;
    for (const QString &id : m_order) {
        const auto windowIt = byId.constFind(id);
        if (windowIt == byId.cend() || !m_entries.contains(*windowIt))
            continue;
        const EffectWindow *window = *windowIt;
        const Entry &entry = m_entries.value(*windowIt);
        array.append(QJsonObject{
            {QStringLiteral("id"), id},
            {QStringLiteral("title"), window->caption()},
            {QStringLiteral("startMs"), entry.startMs},
            {QStringLiteral("opacity"), entry.opacity},
            {QStringLiteral("x"), window->frameGeometry().x()},
            {QStringLiteral("y"), window->frameGeometry().y()},
            {QStringLiteral("width"), window->frameGeometry().width()},
            {QStringLiteral("height"), window->frameGeometry().height()},
        });
    }
    return array;
}

QJsonArray WindowFarewellEffect::candidatesJson() const
{
    QJsonArray array;
    const QList<EffectWindow *> windows = snapshotWindows();
    for (const EffectWindow *window : windows) {
        array.append(QJsonObject{
            {QStringLiteral("id"), window->internalId().toString()},
            {QStringLiteral("title"), window->caption()},
            {QStringLiteral("type"), window->windowTypeInt()},
            {QStringLiteral("minimized"), window->isMinimized()},
        });
    }
    return array;
}

QJsonArray WindowFarewellEffect::diagnosticsJson() const
{
    QJsonArray array;
    const QList<EffectWindow *> stacking = effects->stackingOrder();
    for (auto it = stacking.crbegin(); it != stacking.crend(); ++it) {
        EffectWindow *window = *it;
        QJsonObject object{
            {QStringLiteral("id"), window->internalId().toString()},
            {QStringLiteral("title"), window->caption()},
            {QStringLiteral("type"), window->windowTypeInt()},
            {QStringLiteral("normal"), window->isNormalWindow()},
            {QStringLiteral("dialog"), window->isDialog()},
            {QStringLiteral("utility"), window->isUtility()},
            {QStringLiteral("special"), window->isSpecialWindow()},
            {QStringLiteral("minimized"), window->isMinimized()},
            {QStringLiteral("visible"), window->isVisible()},
            {QStringLiteral("onCurrentDesktop"), window->isOnCurrentDesktop()},
            {QStringLiteral("movable"), window->isMovable()},
            {QStringLiteral("farewell"), farewellWindow(window)},
        };
        if (Window *internal = window->window())
            object.insert(QStringLiteral("placeable"), internal->isPlaceable());
        array.append(object);
    }
    return array;
}

QString WindowFarewellEffect::resultJson(bool alreadyRunning) const
{
    QJsonObject object{
        {QStringLiteral("ok"), true},
        {QStringLiteral("kind"), m_kind},
        {QStringLiteral("durationMs"), m_durationMs},
        {QStringLiteral("windowCount"), m_windowCount},
        {QStringLiteral("staggerMs"), m_staggerMs},
        {QStringLiteral("phase"), phaseName()},
    };
    if (alreadyRunning)
        object.insert(QStringLiteral("alreadyRunning"), true);
    return QString::fromUtf8(QJsonDocument(object).toJson(QJsonDocument::Compact));
}

QString WindowFarewellEffect::phaseName() const
{
    switch (m_phase) {
    case Phase::FadingOut:
        return QStringLiteral("fading-out");
    case Phase::Restoring:
        return QStringLiteral("restoring");
    case Phase::Hidden:
        return QStringLiteral("hidden");
    case Phase::Idle:
        break;
    }
    return QStringLiteral("idle");
}

} // namespace KWin
