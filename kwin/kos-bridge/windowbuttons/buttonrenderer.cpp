#include "buttonrenderer.h"
#include "buttonconfig.h"
#include "../windowappearance/geometryprotocol.h"

#include <effect/effectwindow.h>
#include <effect/effecthandler.h>
#include <window.h>
#include <core/rendertarget.h>
#include <core/renderviewport.h>
#include <opengl/gltexture.h>
#include <opengl/glshader.h>
#include <opengl/glshadermanager.h>
#include <opengl/glframebuffer.h>

#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QTimer>
#include <QJsonArray>
#include <QVector4D>

#include <epoxy/gl.h>

#include <algorithm>
#include <chrono>
#include <cmath>

namespace KOS
{

namespace
{
// Supersampling factor used when rasterising the panel image.
constexpr int Supersample = 4;
// Bound textures created by repeated panel size/spacing adjustments. These
// are GPU uploads kept for reuse, not per-window resources.
constexpr qsizetype MaxTextureCacheBytes = 16 * 1024 * 1024;
constexpr auto ReadbackTimeout = std::chrono::milliseconds(250);
// Window sizes are compared with this tolerance, in logical pixels. KWin's
// geometry is fractional -- a restored window reports a width like
// 1345.9999999999998 -- so comparing exactly re-reads the tint on sub-pixel
// jitter.
constexpr qreal SizeTolerance = 0.5;

// `cooperativeButtons` slots are indexed by the protocol action -- 0 maximize,
// 1 minimize, 2 close -- not by the legacy panel's left-to-right position.
// Keep this mapping independent of typeAt(): reordering the overlay must not
// relabel the lights an application declared for its own window.
constexpr Type CooperativeSlotType[TypeCount] = {Maximize, Minimize, Close};

// Extra logical pixels around the panel in which pointer events are swallowed
// as well -- see AppConfig::interceptMargin. The controls an application draws
// are larger than the panel that covers them, and a pointer that reaches the
// difference makes them light up around the panel's edge.
qreal interceptMargin(const AppConfig &config)
{
    return std::max(0.0, config.interceptMargin);
}

PanelWindowContour resolvedWindowContour(const KWin::EffectWindow *window)
{
    const QSizeF size = window ? window->frameGeometry().size() : QSizeF();
    const KWin::Window *w = window ? window->window() : nullptr;
    if (!w) {
        return {size, {}, 0.0};
    }
    const QVariant visualVar = w->property(WindowAppearance::VisualRadiiProperty);
    const bool hasVisualRadii = visualVar.isValid() && visualVar.canConvert<QVector4D>();
    const QVector4D radii = hasVisualRadii
        ? visualVar.value<QVector4D>()
        : w->borderRadius().toVector();
    qreal smoothness = 0.0;
    if (hasVisualRadii) {
        const QVariant expVar = w->property(WindowAppearance::CurveExponentProperty);
        if (expVar.isValid()) {
            bool ok = false;
            const qreal exponent = expVar.toReal(&ok);
            if (ok) {
                smoothness = std::clamp((exponent - 2.0) / 2.0, 0.0, 1.0);
            }
        }
    }
    return {size, {radii.x(), radii.y(), radii.z(), radii.w()}, smoothness};
}

bool sameSize(const QSizeF &a, const QSizeF &b)
{
    return std::abs(a.width() - b.width()) <= SizeTolerance
        && std::abs(a.height() - b.height()) <= SizeTolerance;
}

// Whether `point` (global logical) is available for this window's controls.
// Unlike the paint clip in BridgeEffect::visibleRegionFor, input must respect
// shell surfaces' actual input regions: a revealed Bar blocks its covered
// controls, while the transparent space outside its mask remains pass-through.
// Check at event time so a newly revealed surface cannot close a window below.
bool exposedAt(KWin::EffectWindow *window, const QPointF &point)
{
    if (!KWin::effects) {
        return true;
    }
    const QList<KWin::EffectWindow *> windows = KWin::effects->stackingOrder();
    const int index = windows.indexOf(window);
    if (index < 0) {
        return true;
    }
    for (int j = index + 1; j < windows.size(); ++j) {
        KWin::EffectWindow *above = windows[j];
        if (!above || !above->isVisible() || above->isDeleted() || above->isDesktop()) {
            continue;
        }
        const bool shellSurface = above->isSkipSwitcher() || above->isDock()
            || above->isOnScreenDisplay() || above->isNotification();
        if (KWin::Window *w = above->window()) {
            // A window that has been closed but is still stacked only because an
            // effect keeps it alive for its close animation is not an input target.
            if (w->isDeleted()) {
                continue;
            }
            // Internal windows (KRunner, OSDs, outlines, tab switchers) are owned by KWin.
            // When an internal window is being torn down, its QWindow handle may already
            // be destroyed while the InternalWindow object remains in the stacking order;
            // calling InternalWindow::hitTest() dereferences m_handle->mask() and segfaults.
            if (w->isInternal()) {
                // Preserve the internal shell-surface exemption: its frame
                // alone cannot describe transparent or output-only areas.
                if (shellSurface || !above->internalWindow()) {
                    continue;
                }
                if (above->frameGeometry().contains(point)) {
                    return false;
                }
                continue;
            }
            // Live client surfaces publish their input masks to KWin. Do not
            // exempt docks here: the Bar uses this path even in auto-hide mode.
            if (w->hitTest(point)) {
                return false;
            }
            continue;
        }
        // Without a backing window there is no input mask to consult. Keep
        // shell surfaces out of this coarse rectangle-only fallback.
        if (shellSurface) {
            continue;
        }
        if (above->frameGeometry().contains(point)) {
            return false;
        }
    }
    return true;
}

// The part of a rectangle this effect draws for a window that the compositor
// has not already covered: `deviceRegion` is the region of this window that is
// actually being painted (KWin has subtracted every opaque window stacked
// above it), intersected with the rectangle itself.
KWin::Region clippedToWindow(const KWin::Region &deviceRegion,
                             const KWin::RenderViewport &viewport,
                             const QRectF &logicalRect)
{
    const QRect relRect =
        viewport.mapToDeviceCoordinates(logicalRect).toAlignedRect();
    return deviceRegion
        & KWin::Region(relRect.x(), relRect.y(), relRect.width(), relRect.height());
}

// The pictogram in one cell of the tiling menu: a screen with the part of it
// the preset gives the window drawn filled.
//
// There are no words in the menu. The cells are 30 pixels square, so a label
// would be smaller than the picture it names, and the whole point of the
// pictogram is that the arrangement is what is being chosen -- the same way the
// three lights are read as colours rather than as the words close, minimize and
// zoom.
void drawTilePictogram(QPainter &painter, const QRectF &cell, TilePreset preset,
                       bool dark)
{
    // The screen, inset from the cell so that the pictograms of two
    // neighbouring cells cannot come near each other.
    const QRectF screen = cell.adjusted(4.5, 5.5, -4.5, -5.5);
    const QColor outline = dark ? QColor(255, 255, 255, 0x8C) : QColor(0, 0, 0, 0x66);

    painter.setPen(QPen(outline, 1.1));
    painter.setBrush(Qt::NoBrush);
    painter.drawRoundedRect(screen, 2.5, 2.5);

    if (preset == TilePreset::Restore) {
        // An arrow turning back on itself. Every other cell is a part of the
        // screen, and this one is not a part of anything: it is the window
        // going back to the size it had before it was placed.
        const QPointF centre = screen.center();
        const qreal radius = std::min(screen.width(), screen.height()) / 2.0 - 1.0;
        const QRectF circle(centre.x() - radius, centre.y() - radius,
                            radius * 2.0, radius * 2.0);
        painter.setPen(QPen(outline, 1.3, Qt::SolidLine, Qt::RoundCap));
        // Three quarters of the way round, clockwise from the top and stopping
        // at the left: the quarter that is left out is where the head goes.
        painter.drawArc(circle, 90 * 16, -270 * 16);

        // The head, at the end of the arc and pointing the way the arc was
        // travelling when it got there.
        QPainterPath head;
        head.moveTo(centre.x() - radius, centre.y() - 0.5);
        head.lineTo(centre.x() - radius - 2.8, centre.y() + 3.0);
        head.lineTo(centre.x() - radius + 2.8, centre.y() + 3.0);
        head.closeSubpath();
        painter.setPen(Qt::NoPen);
        painter.setBrush(outline);
        painter.drawPath(head);
        return;
    }

    // The region the preset gives the window. The thirds come from
    // tilePresetRect -- the same function the placements themselves are made
    // with, so a pictogram cannot promise somewhere the window would not go.
    // Its screen is the work area here, which is exactly the substitution the
    // picture is: the shape is the whole of what is being chosen.
    QRectF region = tilePresetRect(preset, screen);
    switch (preset) {
    case TilePreset::Fill:
        region = screen;
        break;
    case TilePreset::LeftHalf:
        region = QRectF(screen.left(), screen.top(), screen.width() / 2.0,
                        screen.height());
        break;
    case TilePreset::RightHalf:
        region = QRectF(screen.center().x(), screen.top(), screen.width() / 2.0,
                        screen.height());
        break;
    default:
        break;
    }
    if (region.isEmpty()) {
        return;
    }

    painter.setPen(Qt::NoPen);
    painter.setBrush(QColor(0x0A, 0x84, 0xFF));
    painter.drawRoundedRect(region, 2.0, 2.0);
}
}

ButtonRenderer::ButtonRenderer() = default;
ButtonRenderer::~ButtonRenderer() = default;

void ButtonRenderer::paintDecorationButtons(const KWin::RenderViewport &viewport,
                                            KWin::EffectWindow *window,
                                            const KWin::Region &deviceRegion,
                                            const std::array<DecorationButtonVisual, TypeCount> &buttons,
                                            bool showGlyphs,
                                            const PaintTransform &transform)
{
    if (!window || deviceRegion.isEmpty()) {
        return;
    }
    const QPointF windowTopLeft = window->frameGeometry().topLeft();
    const QPointF origin = windowTopLeft + QPointF(transform.xTranslate, transform.yTranslate);
    const qreal scale = viewport.scale();
    const bool active = KWin::effects && KWin::effects->activeWindow() == window;
    const KWin::Window *w = window->window();
    const bool maximized = w && w->maximizeMode() == KWin::MaximizeFull;
    for (int i = 0; i < TypeCount; ++i) {
        const auto &btn = buttons[i];
        if (btn.dot.isEmpty()) continue;
        const QRectF padded = btn.dot.adjusted(-CooperativeLightPadding, -CooperativeLightPadding,
                                               CooperativeLightPadding, CooperativeLightPadding);
        const QRectF drawn(origin + QPointF(padded.x() * transform.xScale, padded.y() * transform.yScale),
                           QSizeF(padded.width() * transform.xScale, padded.height() * transform.yScale));
        const auto dotClip = clippedToWindow(deviceRegion, viewport, drawn);
        if (dotClip.isEmpty()) continue;
        const bool dotActive = active && btn.enabled;
        const qreal dotOpacity = transform.opacity * (btn.pressed ? 0.8 : 1.0);
        if (auto *texture = cooperativeTexture(btn.dot.size(), scale, CooperativeSlotType[i],
                dotActive, btn.hovered, maximized, showGlyphs)) {
            blit(viewport, dotClip, drawn, texture, Qt::white, false, true,
                 dotOpacity, transform.brightness);
        }
    }
}

void ButtonRenderer::paint(const KWin::RenderTarget &renderTarget,
                            const KWin::RenderViewport &viewport,
                            KWin::EffectWindow *window,
                            const AppConfig &config,
                            const KWin::Region &deviceRegion,
                            const PaintTransform &transform, bool sourceCapture,
                            bool coverOnly)
{
    if (!window) {
        return;
    }

    // The panel is reconsidered from scratch on every paint: the hit rects are
    // added back at the end of this function, so an early return below -- a
    // window being animated, one the panel is not drawn for, a window whose
    // panel is entirely covered -- leaves it with none, and a panel that is not
    // on screen never takes the pointer.
    m_hits.remove(window);
    if (sourceCapture) m_sourceHits.remove(window);

    // The same rule for the tiling menu, whose rectangle is what the input filter
    // hit-tests: cleared here and published again at the end of this function, so
    // that a frame which returns early -- a window with no panel for the menu to
    // hang from -- leaves it with none. It is published from the panel's and the
    // window's geometry and NOT from what this frame repaints, for the reason
    // spelled out where it is set.
    if (m_menu.window == window) {
        m_menu.rect = QRectF();
    }

    if (window->isFullScreen()) {
        if (m_menu.window == window) {
            closeTileMenu();
        }
        return;
    }

    // Screen-space animation pixels are not the titlebar at its resting
    // coordinates: sampling them can confirm the black backdrop during an
    // opening animation. Raw source captures still sample and carry the panel
    // through offscreen animations; 2D screen-space animations reuse an
    // already confirmed tint without sampling or publishing input hits.
    if (!sourceCapture && !transform.canPaintOverlay()) {
        return;
    }
    const bool liveOnScreen = window->isVisible() && !window->isDeleted();
    const bool canSample = sourceCapture || (liveOnScreen && transform.canSampleTitlebar());
    const bool canPublishHits = !sourceCapture && liveOnScreen && transform.canSampleTitlebar();

    // KWin's own user interface is not an application window. The OSD the
    // desktop-change script draws, the outline, the tab switcher, the tile
    // editor: those are internal windows, made in this process for a QWindow
    // that has no client behind it (see the QPA plugin), so there is no title
    // bar of its own to cover and no application the controls could belong to.
    // Nothing above catches them either -- an internal window reports itself as
    // a managed, undecorated normal window, which is how the desktop-change OSD
    // -- a 57x35 pill in the middle of the screen -- used to grow three
    // buttons.
    if (KWin::Window *w = window->window(); w && w->isInternal()) {
        return;
    }

    // Undecorated dialogs and other transients draw their own chrome: a GTK
    // header bar, an application footer or a frameless dialog already carries
    // the actions that belong there. A KOS panel pinned into a file chooser's
    // header covers its Cancel/Save instead of replacing a missing control.
    // The same goes for a fixed-size splash/loading surface (Electron's intro
    // animation, for one): KWin reports it as a normal toplevel, but it is
    // neither resizable nor maximizable and has no title bar to cover.
    // Cooperative apps declare their controls explicitly, so they stay; a
    // decorated transient still gets the panel only through the explicit
    // `decoratedWindows: "always"` override below.
    if (!config.cooperativeControls && !window->hasDecoration()
        && (window->isDialog()
            || (window->window() && window->window()->isTransient())
            || (window->window() && (!window->window()->isResizable()
                || !window->window()->isMaximizable())))) {
        return;
    }

    const bool dockHost = config.cooperativeControls && window->isDock();

    // Only standalone normal application windows (and explicitly cooperative
    // dock/bar surfaces) are candidates now.
    if (!dockHost && !window->isNormalWindow() && !window->isDialog()) {
        return;
    }

    // Unmanaged (override-redirect) windows are not real top-levels: this is
    // how many toolkits implement tooltips, menus and drop-downs, even though
    // they otherwise look like normal windows.
    if (!window->isManaged()) {
        return;
    }

    // Reject every popup-like role explicitly. Transient surfaces such as
    // tooltips, menus and combo boxes can otherwise slip through as "normal"
    // on some backends and end up with their own panel.
    if (!dockHost && (window->isSpecialWindow()
        || window->isPopupWindow()
        || window->isPopupMenu()
        || window->isDropdownMenu()
        || window->isComboBox()
        || window->isMenu()
        || window->isTooltip()
        || window->isAppletPopup()
        || window->isOnScreenDisplay()
        || window->isNotification()
        || window->isCriticalNotification()
        || window->isSplash()
        || window->isUtility()
        || window->isDock()
        || window->isDesktop()
        || window->isDNDIcon())) {
        return;
    }

    // Panels, docks and other shell surfaces (e.g. the Quickshell bar) claim to
    // be normal windows but are skipped by the task switcher.
    if (!dockHost && window->isSkipSwitcher()) {
        return;
    }

    const QString appId = window->windowClass();
    if (appId.contains(QStringLiteral("fcitx"), Qt::CaseInsensitive)
        || appId.contains(QStringLiteral("ibus"), Qt::CaseInsensitive)
        || appId.contains(QStringLiteral("inputmethod"), Qt::CaseInsensitive)) {
        return;
    }

    // The panel is the KOS decoration's window controls: the decoration draws a
    // title bar and a caption and nothing else, so the panel is where a window
    // wearing it gets its three lights. Selecting a different decoration in
    // System Settings therefore has to take the panel with it. It is not drawn
    // anywhere then -- not on a server-side window, where the other decoration
    // is painting controls of its own, and not on a client-side one either: an
    // application that draws its own title bar draws its own controls in it,
    // and a KOS panel in the corner of that is a panel nobody asked for. That
    // second half is why this is not just a rule about decorated windows.
    //
    // `decoratedWindows: "always"` is the exception, and the only way to ask
    // for the panel without the decoration. It is an explicit choice in the
    // user's own hand-written file -- the rules this plugin writes never carry
    // it -- so it is honoured rather than filtered out here.
    //
    // KWin does not tell an effect which decoration is in use, so the flag is
    // read out of kwinrc by the configuration and the redraw for a change comes
    // from its watcher (ButtonConfig::recheckDecoration).
    if (!config.cooperativeControls && !config.kosDecorationSelected
        && config.decoratedWindows != DecoratedWindows::Always) {
        return;
    }

    // Server-side decorations: KWin paints their controls itself, so the panel
    // would sit on top of Breeze's own buttons. `drawOnDecoratedWindows` is how
    // that is overridden, and it resolves to true by itself when the decoration
    // in use is ours -- a decoration draws its frame and no buttons at all, so
    // without the panel a KOS-decorated window would have none.
    //
    // It is resolved here rather than by asking which decoration the window has,
    // because a decoration cannot be asked: `window->decoration()` is on the
    // decoration's side of the API, and an effect sees only whether KWin
    // decorated the window.
    if (window->hasDecoration() && !config.drawOnDecoratedWindows) {
        return;
    }

    // Everything below this line draws the window's panel with one geometry.
    // A window being adjusted uses the draft, and nothing else in this function
    // has to know which of the two it is: the drawn panel, the hit rects, the
    // tint band and hitTest() all follow from `geometry`.
    const PanelGeometry geometry = config.cooperativeControls ? config.geometry : effectiveGeometry(window, config);

    // The panel goes where the configuration says, not where the application's
    // own controls happen to be: those can be told apart from a logo, a
    // toolbar or a half-painted frame only by guesswork, and a panel that
    // lands in the wrong place is worse than one that is a few pixels off the
    // controls it covers.
    const QPointF windowTopLeft = window->frameGeometry().topLeft();
    const QRectF local = config.cooperativeControls ? config.cooperativeRect
        : geometry.independentBackground ? panelRectUnclipped(geometry, window->frameGeometry().size())
                                         : panelRect(geometry, window->frameGeometry().size());
    // Growing the cover into application content must not move the title-bar
    // sampling band down into that content.
    auto tintGeometry = geometry;
    tintGeometry.coverage = {};
    const QRectF tintPanel = geometry.independentBackground
        ? panelRect(tintGeometry, window->frameGeometry().size()) : local;

    // A startup cover uses the current frame's GPU median, not a previous
    // asynchronous observation. CPU confirmation remains the fallback and
    // controls input publication; invalid GPU pixels never become black.
    bool dark = false;
    bool tintKnown = true;
    bool sameFrameTint = false;
    QColor panelColor;
    if (!config.cooperativeControls) switch (config.background) {
    case PanelBackground::Dark:
        dark = true;
        panelColor = QColor(28, 28, 32);
        break;
    case PanelBackground::Light:
        dark = false;
        panelColor = QColor(242, 242, 245);
        break;
    case PanelBackground::Custom:
        panelColor = config.customBackground;
        dark = ((54 * panelColor.red() + 183 * panelColor.green()
                 + 19 * panelColor.blue()) >> 8) < 128;
        break;
    case PanelBackground::Auto: {
        const bool retiring = window->isMinimized() || window->isDeleted();
        if (canSample) {
            tintKnown = tintFor(renderTarget, viewport, window,
                                tintPanel, local, deviceRegion, &dark, &panelColor);
            auto cached = m_cache.find(window);
            if (cached != m_cache.end()) {
                if (retiring && tintKnown) {
                    sameFrameTint = false;
                } else {
                    const QRect gutter = visibleTitlebarGutter(renderTarget, viewport,
                        window->frameGeometry(), deviceRegion, tintPanel, local);
                    sameFrameTint = !gutter.isEmpty() && m_gpuTint.update(renderTarget, gutter);
                }
                cached->sameFrameTint = sameFrameTint;
            }
        } else {
            const auto cached = m_cache.constFind(window);
            tintKnown = cached != m_cache.constEnd() && cached->known;
            if (tintKnown) {
                dark = cached->dark;
                panelColor = cached->color;
            }
        }
        if (!tintKnown && sameFrameTint) {
            // The shader hides both layers if the current gutter is unusable.
            // Do not substitute a guessed palette for a new CSD window.
            panelColor = Qt::transparent;
        } else if (!tintKnown) {
            // Fallback while the title bar has not been sampled yet
            if (config.kosDecorationSelected && window->hasDecoration()
                && window->window()) {
                panelColor = window->window()->palette().color(QPalette::Window);
                const int luma = (54 * panelColor.red() + 183 * panelColor.green()
                                  + 19 * panelColor.blue()) >> 8;
                dark = luma < 128;
            } else {
                // No panel this frame, so no click should land on one either.
                m_hits.remove(window);
                return;
            }
        }
        break;
    }
    }
    // GPU alpha is not read synchronously. Until the CPU validates a sample,
    // leave input with the client rather than intercepting an invisible cover.
    const bool controlsReady = !sameFrameTint || tintKnown;

    QRectF drawnLocal = local;
    qreal confirmedBottom = -1;
    if (!config.cooperativeControls && config.background == PanelBackground::Auto) {
        const auto cached = m_cache.constFind(window);
        if (cached != m_cache.constEnd()) {
            confirmedBottom = cached->backgroundBottom;
        }
    }
    const bool adjustingNow = m_adjusting.contains(window);
    const OverlayMode overlayMode = adjustingNow
        ? m_adjustOptions.value(window).mode
        : config.overlayMode;
    if (!adjustingNow && overlayMode == OverlayMode::Cover
        && !geometry.independentBackground && confirmedBottom > 0
        && drawnLocal.top() < confirmedBottom && drawnLocal.bottom() > confirmedBottom
        && confirmedBottom >= drawnLocal.top() + effectiveButtonSize(geometry) + 2.0) {
        drawnLocal.setBottom(confirmedBottom);
    }
    const QSizeF drawnPanelSize = drawnLocal.size();

    // Apply the window's animation transform: scale about the window's
    // top-left, then translate, matching what KWin does to the window itself.
    const QPointF origin = windowTopLeft
        + QPointF(transform.xTranslate, transform.yTranslate);
    const QPointF localScaled(drawnLocal.x() * transform.xScale,
                              drawnLocal.y() * transform.yScale);
    const QSizeF sizeScaled(drawnPanelSize.width() * transform.xScale,
                            drawnPanelSize.height() * transform.yScale);
    const QRectF logicalRect(origin + localScaled, sizeScaled);

    // Remember the panel and the three dots in global logical coordinates so
    // the input filter can hit-test clicks against them. The dots come from
    // the same layout buildPanel() draws, so the two cannot drift apart.
    const QPointF panelOrigin = windowTopLeft + drawnLocal.topLeft();
    HitRects hit;
    hit.cooperative = config.cooperativeControls;
    hit.position = geometry.position;
    hit.overlayMode = overlayMode;
    hit.windowOrigin = windowTopLeft;
    hit.panelRect = QRectF(panelOrigin, drawnPanelSize);
    // The margin is part of the panel as far as the pointer is concerned --
    // see AppConfig::interceptMargin -- but it is not allowed outside the
    // window: a margin hanging over the edge would swallow clicks aimed at
    // whatever is behind the window, which is not what the panel is for.
    const qreal margin = interceptMargin(config);
    hit.interceptRect =
        hit.panelRect.adjusted(-margin, -margin, margin, margin)
            .intersected(QRectF(windowTopLeft, window->frameGeometry().size()));
    QRectF cluster;
    for (int i = 0; i < TypeCount; ++i) {
        hit.dots[i] = config.cooperativeControls
            ? config.cooperativeButtons[i].translated(windowTopLeft)
            : dotRect(drawnPanelSize, geometry, i).translated(panelOrigin);
        cluster = cluster.isEmpty() ? hit.dots[i] : cluster.united(hit.dots[i]);
    }
    hit.clusterRect = cluster.adjusted(-1.0, -1.0, 1.0, 1.0);

    // The tiling menu, if one is open on this window. It hangs from the panel
    // being drawn now -- the draft, while the panel is being positioned -- and
    // from the light that opens it, and it is drawn under the same transform
    // and the same clip as the panel: it belongs to this window, so a window
    // stacked above covers it exactly as it covers anything else here.
    //
    // Where it is, though, is a question about the panel and the window and
    // nothing else -- not about which pixels this frame happens to repaint. It
    // is set here on every frame that gets this far, and the menu's rectangle is
    // the one the input filter hit-tests, so a frame that repaints the panel and
    // not the menu (the hover ring going out under the light, say) must leave it
    // exactly where it is. Making it depend on the frame's damage instead is how
    // a menu ends up on screen taking no clicks: damaged once at the moment it
    // opened, then never again while its pixels sit there undisturbed.
    //
    // Empty when the menu has nowhere to go -- the window was made shorter under
    // it -- and the input filter closes it on the next event.
    QRectF menuRect;
    QRectF menuLogical;
    KWin::Region menuClip;
    if (m_menu.window == window && controlsReady && canPublishHits) {
        const auto menu = tileMenuRect(hit.panelRect, window->frameGeometry(),
                                       hit.dots[zoomDotIndex(geometry.position)].center());
        m_menu.rect = menu.value_or(QRectF());
        m_menu.dark = dark;
        if (menu) {
            menuRect = *menu;
            const QRectF menuLocal = menuRect.translated(-windowTopLeft);
            menuLogical = QRectF(origin
                                     + QPointF(menuLocal.x() * transform.xScale,
                                               menuLocal.y() * transform.yScale),
                                 QSizeF(menuLocal.width() * transform.xScale,
                                        menuLocal.height() * transform.yScale));
            menuClip = clippedToWindow(deviceRegion, viewport, menuLogical);
        }
    }
    QRectF adjustBarLogical;
    KWin::Region adjustBarClip;
    if (adjustingNow && !config.cooperativeControls && controlsReady) {
        const AdjustOptions opts = m_adjustOptions.value(window);
        const AdjustBarLayout layout = adjustBarLayout(
            hit.panelRect, window->frameGeometry(),
            opts.canToggleScope, opts.hasExistingRule);
        m_adjustBar.window = window;
        m_adjustBar.layout = layout;
        m_adjustBar.state.mode = opts.mode;
        m_adjustBar.state.scope = opts.scope;
        m_adjustBar.state.canToggleScope = opts.canToggleScope;
        m_adjustBar.state.hasRole = opts.hasRole;
        m_adjustBar.state.hasExistingRule = opts.hasExistingRule;
        m_adjustBar.state.dark = dark;
        m_adjustBar.hasLayout = !layout.isEmpty();
        if (!layout.isEmpty()) {
            const QRectF barLocal = layout.rect.translated(-windowTopLeft);
            adjustBarLogical = QRectF(
                origin + QPointF(barLocal.x() * transform.xScale,
                                 barLocal.y() * transform.yScale),
                QSizeF(barLocal.width() * transform.xScale,
                       barLocal.height() * transform.yScale));
            adjustBarClip = clippedToWindow(deviceRegion, viewport, adjustBarLogical);
        }
    } else if (m_adjustBar.window == window) {
        m_adjustBar = AdjustBarCache{};
    }
    const bool coverOnlyMode = coverOnly && !dockHost && !config.cooperativeControls
        && overlayMode == OverlayMode::Cover && !adjustingNow;
    if (controlsReady) {
        if (canPublishHits && !dockHost && !coverOnlyMode) m_hits[window] = hit;
        if (sourceCapture && !dockHost && !coverOnlyMode) m_sourceHits[window] = hit;
    }

    // What this frame has to draw: the panel, and then the menu under it if one
    // is open. `deviceRegion` is this frame's damage, not a statement about
    // where either of the two is -- and the two are different rectangles, the
    // menu hanging below the panel, so it is ordinary for one of them to have
    // nothing to paint while the other has plenty. An application repainting
    // its content under an open menu damages the menu and not the panel, and
    // that is the normal case whenever the pointer is anywhere over the window.
    //
    // So neither is allowed to decide whether the other is drawn. A single early
    // return on the panel's clip used to: the menu's pixels were then left for
    // the window's own content to paint over -- the menu flicking out and
    // patches of the application showing through it, once per repaint
    // underneath, until something damaged the menu again.
    //
    // Both are asked after the hit rects are published rather than before, so
    // that a frame with nothing to paint still ends with the panel and the menu
    // where they are, and taking the pointer with them.
    const QRectF paintBounds = config.cooperativeControls
        ? logicalRect.adjusted(-CooperativeLightPadding*transform.xScale, -CooperativeLightPadding*transform.yScale,
                               CooperativeLightPadding*transform.xScale, CooperativeLightPadding*transform.yScale)
        : logicalRect;
    // The independent cover can extend beyond an edge. Crop its painting,
    // without re-centering or clipping the layout used by the button hit rects.
    const QRectF transformedFrame(origin, QSizeF(window->frameGeometry().width() * transform.xScale,
                                                window->frameGeometry().height() * transform.yScale));
    const auto panelRegion = geometry.independentBackground && !config.cooperativeControls
        ? clippedToWindow(deviceRegion, viewport, transformedFrame) : deviceRegion;
    const KWin::Region clip = clippedToWindow(panelRegion, viewport, paintBounds);
    if (!clip.isEmpty()) {
        const bool retiring = window->isMinimized() || window->isDeleted();
        const bool active = dockHost || (!retiring && (KWin::effects->activeWindow() == window));
        // The hover ring is not drawn while the window is being adjusted: the
        // panel is being positioned, and a ring following the pointer across it
        // says nothing about that. Minimizing/closing windows also drop hover.
        const bool adjusting = !retiring && adjustingNow;
        Action hovered = Action::None;
        bool lightsHovered = false;
        if (dockHost) {
            const QPointF cursor = KWin::effects ? KWin::effects->cursorPos() : QPointF(-1e9, -1e9);
            lightsHovered = hit.clusterRect.contains(cursor);
            for (int i = 0; i < TypeCount; ++i) {
                if (hit.dots[i].contains(cursor)) {
                    hovered = actionFor(CooperativeSlotType[i]);
                    lightsHovered = true;
                    break;
                }
            }
        } else {
            const bool interactiveHover = !retiring && !adjusting && m_hoverWindow == window;
            hovered = interactiveHover ? m_hovered : Action::None;
            lightsHovered = interactiveHover && (m_hovered != Action::None || m_nearLights);
        }
        const bool showGlyphs = (config.glyphMode == GlyphMode::Always) || lightsHovered;
        // What the green dot's glyph is drawn from. `performAction` toggles on
        // exactly this test, so the mark and the click agree by construction
        // rather than by two conditions that happen to match today.
        const KWin::Window *w = window->window();
        const bool maximized =
            dockHost || (w && w->maximizeMode() == KWin::MaximizeFull);
        // RGB changes only a uniform, not three supersampled button textures.
        const qreal scale = viewport.scale();
        const PanelWindowContour contour = resolvedWindowContour(window);
        if (!config.cooperativeControls && overlayMode != OverlayMode::Transparent) {
            auto backgroundClip = clip;
            // Where the Auto background plate may reach this frame. For the
            // independent cover the plate extends to the sampled title-bar
            // bottom and needs the cache's own confirmation; otherwise
            // drawnLocal has already been clipped to that bottom. The crop is
            // painting only -- the layout the hit rects keep is unchanged.
            if (!adjustingNow && overlayMode == OverlayMode::Cover
                && (geometry.independentBackground
                    ? confirmedBottom >= tintPanel.bottom()
                    : confirmedBottom > drawnLocal.top())) {
                QRectF backgroundBounds = transformedFrame;
                backgroundBounds.setHeight(confirmedBottom * transform.yScale);
                backgroundClip = clippedToWindow(backgroundClip, viewport, backgroundBounds);
            }
            if (KWin::GLTexture *background = backgroundTexture(drawnPanelSize, scale, geometry, contour))
                blit(viewport, backgroundClip, logicalRect, background, panelColor,
                     sameFrameTint, true, transform.opacity, transform.brightness);
        }
        if (config.cooperativeControls) {
            for (int i = 0; i < TypeCount; ++i) {
                const auto dot = config.cooperativeButtons[i];
                if (dot.isEmpty()) continue;
                const QRectF padded = dot.adjusted(-CooperativeLightPadding, -CooperativeLightPadding,
                                                   CooperativeLightPadding, CooperativeLightPadding);
                const QRectF drawn(origin + QPointF(padded.x()*transform.xScale, padded.y()*transform.yScale),
                                   QSizeF(padded.width()*transform.xScale, padded.height()*transform.yScale));
                const auto dotClip = clippedToWindow(deviceRegion, viewport, drawn);
                if (dotClip.isEmpty()) continue;
                if (auto *texture = cooperativeTexture(dot.size(), scale, CooperativeSlotType[i], active,
                        hovered == actionFor(CooperativeSlotType[i]), maximized, showGlyphs))
                    blit(viewport, dotClip, drawn, texture, Qt::white, false, true,
                         transform.opacity, transform.brightness);
            }
        } else if (!coverOnlyMode) {
            if (KWin::GLTexture *tex = panelTexture(drawnPanelSize, scale, active, dark,
                                                    geometry, hovered, adjusting,
                                                    maximized, showGlyphs, contour)) {
                blit(viewport, clip, logicalRect, tex, sameFrameTint ? panelColor : QColor(Qt::white),
                     sameFrameTint, false, transform.opacity, transform.brightness);
            }
        }
    }

    // The menu, over the panel. The two do not overlap -- the menu's top edge
    // is the panel's bottom edge, and the panel is a rounded chip inside its
    // own rectangle -- so the order between them does not matter; drawing it
    // second is simply the order they are stacked in if that ever changes.
    //
    // Its clip is its own, and it is drawn whether or not the panel was: the
    // clip is the part of the menu this frame repaints, and nothing to draw
    // there is the only reason not to draw it.
    if (!menuClip.isEmpty()) {
        const qreal scale = viewport.scale();
        if (KWin::GLTexture *menu = tileMenuTexture(scale, m_menu.dark, m_menu.hovered)) {
            blit(viewport, menuClip, menuLogical, menu, Qt::white, false, true,
                 transform.opacity, transform.brightness);
        }
    }
    if (!adjustBarClip.isEmpty() && m_adjustBar.hasLayout) {
        const qreal scale = viewport.scale();
        if (KWin::GLTexture *bar = adjustBarTexture(scale, m_adjustBar.layout, m_adjustBar.state)) {
            blit(viewport, adjustBarClip, adjustBarLogical, bar);
        }
    }
}

void ButtonRenderer::blit(const KWin::RenderViewport &viewport,
                          const KWin::Region &clip, const QRectF &logicalRect,
                          KWin::GLTexture *texture, const QColor &modulation,
                          bool sameFrameTint, bool tintBackground,
                          qreal opacity, qreal brightness)
{
    if (!texture || clip.isEmpty()) {
        return;
    }

    // The projection matrix takes scaled global coordinates, while damage and
    // visible regions are in viewport device coordinates. Keep both origins so
    // a visible piece can be positioned and sampled from the same panel image.
    const qreal scale = viewport.scale();
    const QRectF deviceAbs(logicalRect.topLeft() * scale, logicalRect.size() * scale);
    const QRectF panelDevice = viewport.mapToDeviceCoordinates(logicalRect);
    if (panelDevice.isEmpty()) {
        return;
    }
    const KWin::Rect panelBounds = panelDevice.toAlignedRect();
    const KWin::Region visiblePieces = clip & KWin::Region(panelBounds);
    if (visiblePieces.isEmpty()) {
        return;
    }

    auto *shaderManager = KWin::ShaderManager::instance();
    // Explicit premultiplied modulation, including alpha; never inherit an
    // unset/stale uniform that would make transparent corners render black.
    GLint previousActiveTexture = 0, previousTintTexture = 0;
    if (sameFrameTint) {
        glGetIntegerv(GL_ACTIVE_TEXTURE, &previousActiveTexture);
        glActiveTexture(GL_TEXTURE1);
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &previousTintTexture);
        m_gpuTint.texture()->bind();
        glActiveTexture(GL_TEXTURE0);
        shaderManager->pushShader(m_gpuTint.panelShader());
    } else {
        shaderManager->pushShader(KWin::ShaderTrait::MapTexture | KWin::ShaderTrait::Modulate);
    }
    KWin::GLShader *shader = shaderManager->getBoundShader();
    if (sameFrameTint) {
        shader->setUniform("sampler", 0);
        shader->setUniform("tintSampler", 1);
        shader->setUniform("tintBackground", int(tintBackground));
    }
    const float effectiveOpacity = std::clamp(float(opacity), 0.0f, 1.0f);
    const float effectiveBrightness = std::clamp(float(brightness), 0.0f, 1.0f);
    const float alpha = modulation.alphaF() * effectiveOpacity;
    shader->setUniform(KWin::GLShader::Vec4Uniform::ModulationConstant,
                       QVector4D(modulation.redF() * effectiveBrightness * alpha,
                                 modulation.greenF() * effectiveBrightness * alpha,
                                 modulation.blueF() * effectiveBrightness * alpha,
                                 alpha));
    shader->setUniform(KWin::GLShader::IntUniform::TextureWidth, texture->width());
    shader->setUniform(KWin::GLShader::IntUniform::TextureHeight, texture->height());

    // These textures are premultiplied ARGB with transparent rounded corners.
    // Without an explicit blend the corners would be written straight into the
    // framebuffer as alpha 0 (which shows up as opaque black), so blend them
    // properly and restore the previous state afterwards.
    const GLboolean blendWasEnabled = glIsEnabled(GL_BLEND);
    GLint prevSrcRgb = 0;
    GLint prevDstRgb = 0;
    GLint prevSrcAlpha = 0;
    GLint prevDstAlpha = 0;
    glGetIntegerv(GL_BLEND_SRC_RGB, &prevSrcRgb);
    glGetIntegerv(GL_BLEND_DST_RGB, &prevDstRgb);
    glGetIntegerv(GL_BLEND_SRC_ALPHA, &prevSrcAlpha);
    glGetIntegerv(GL_BLEND_DST_ALPHA, &prevDstAlpha);

    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_ONE, GL_ONE_MINUS_SRC_ALPHA,
                        GL_ONE, GL_ONE_MINUS_SRC_ALPHA);

    // GLTexture's hardware-clipping path needs framebuffer-local scissor
    // coordinates. The effect's region is in viewport device coordinates, so
    // feeding it to that path can either ignore the cover or hide the whole
    // panel. Draw only the visible geometry instead: each rectangle maps to
    // the corresponding source slice of the cached panel texture.
    if (visiblePieces.contains(panelBounds)) {
        QMatrix4x4 mvp = viewport.projectionMatrix();
        mvp.translate(deviceAbs.x(), deviceAbs.y());
        shader->setUniform(KWin::GLShader::Mat4Uniform::ModelViewProjectionMatrix,
                           mvp);
        texture->render(deviceAbs.size());
    } else {
        const qreal sourceScaleX = texture->width() / panelDevice.width();
        const qreal sourceScaleY = texture->height() / panelDevice.height();
        for (const KWin::Rect &piece : visiblePieces.rects()) {
            const qreal dx = piece.x() - panelDevice.x();
            const qreal dy = piece.y() - panelDevice.y();
            const QRectF source(dx * sourceScaleX, dy * sourceScaleY,
                                piece.width() * sourceScaleX,
                                piece.height() * sourceScaleY);
            QMatrix4x4 mvp = viewport.projectionMatrix();
            mvp.translate(deviceAbs.x() + dx, deviceAbs.y() + dy);
            shader->setUniform(KWin::GLShader::Mat4Uniform::ModelViewProjectionMatrix,
                               mvp);
            texture->render(source, KWin::Region::infinite(), piece.size());
        }
    }

    glBlendFuncSeparate(prevSrcRgb, prevDstRgb, prevSrcAlpha, prevDstAlpha);
    if (!blendWasEnabled) {
        glDisable(GL_BLEND);
    }

    shaderManager->popShader();
    if (sameFrameTint) {
        glActiveTexture(GL_TEXTURE1);
        glBindTexture(GL_TEXTURE_2D, previousTintTexture);
        glActiveTexture(previousActiveTexture);
    }
}

bool ButtonRenderer::tintFor(const KWin::RenderTarget &renderTarget,
                              const KWin::RenderViewport &viewport,
                              KWin::EffectWindow *window,
                              const QRectF &panel,
                              const QRectF &cover,
                              const KWin::Region &deviceRegion,
                              bool *dark,
                              QColor *color)
{
    if (window->isMinimized() || window->isDeleted()) {
        const auto existing = m_cache.constFind(window);
        if (existing != m_cache.constEnd() && existing->known) {
            *dark = existing->dark;
            if (color) *color = existing->color;
            return true;
        }
    }
    const bool isActive = (KWin::effects && KWin::effects->activeWindow() == window);
    const QSizeF windowSize = window->frameGeometry().size();
    const Clock::time_point now = Clock::now();

    auto it = m_cache.find(window);
    if (it == m_cache.end()) {
        it = m_cache.insert(window, CacheEntry{});
        it->sampleToken = ++m_nextSampleToken;
    } else if (it->resetReadback || !sameSize(it->windowSize, windowSize)
               || !sameSize(it->panel.size(), panel.size())
               || std::abs(it->panel.x() - panel.x()) > SizeTolerance
               || std::abs(it->panel.y() - panel.y()) > SizeTolerance
               || !sameSize(it->cover.size(), cover.size())
               || std::abs(it->cover.x() - cover.x()) > SizeTolerance
               || std::abs(it->cover.y() - cover.y()) > SizeTolerance) {
        // A completed transfer belongs to the geometry at enqueue time.
        it->sampler->discard();
        it->requestRefresh();
        it->backgroundBottom = -1;
        it->bottomVotes = 0;
        it->bottomAttempts = 0;
        it->resetReadback = false;
    }
    it->windowSize = windowSize;
    it->panel = panel;
    it->cover = cover;

    // This paint will use the accepted tint immediately; invalidating its
    // source here would only force another full-window capture.
    if (consumeSample(*it, now)) {
        const QRectF frame = window->frameGeometry();
        repaintRect(it->cover.translated(frame.topLeft()).intersected(frame));
    }
    if (!it->sampler->pending()
        && (it->lastRead == Clock::time_point{} || now - it->lastRead >= it->interval())) {
        // Failed/occluded attempts also consume the cadence budget.
        it->attempted(now);
        if (!it->sampler->enqueue(renderTarget, viewport, window, deviceRegion, panel, cover))
            it->rejectSample();
    }

    if (isActive || it->sampler->pending() || it->needsFollowup()) scheduleSample(window);
    if (!it->known) return false;
    *dark = it->dark;
    if (color) *color = it->color;
    return true;
}

bool ButtonRenderer::consumeSample(CacheEntry &entry, Clock::time_point now)
{
    const bool wasPending = entry.sampler->pending();
    bool sampledDark = false;
    QColor sampledColor;
    if (entry.sampler->take(&sampledDark, &sampledColor)) {
        // Confirmation measures separation between captures, not variable GPU
        // completion/poll times; otherwise two valid frames can need a third.
        const bool changed = entry.accept(sampledDark, sampledColor, entry.lastRead);
        // Publish the boundary only with a confirmed background color.
        if (entry.known && !entry.pending) {
            const qreal bottom = entry.sampler->backgroundBottom();
            entry.bottomAttempts = std::min(entry.bottomAttempts + 1, TitlebarTintState::WarmupReads);
            if (entry.bottomVotes == 0 || std::abs(bottom - entry.pendingBottom) > 0.5) {
                entry.pendingBottom = bottom;
                entry.bottomVotes = 1;
            } else {
                entry.bottomVotes = 2;
                entry.bottomAttempts = 0;
                if (std::abs(bottom - entry.backgroundBottom) > 0.5) {
                    entry.backgroundBottom = bottom;
                    return true;
                }
            }
        }
        return changed;
    }
    if (entry.sampler->pending() && now - entry.lastRead >= ReadbackTimeout) {
        entry.sampler->discard();
    }
    if (wasPending && !entry.sampler->pending()) {
        entry.rejectSample();
        entry.bottomVotes = 0;
    }
    return false;
}

void ButtonRenderer::scheduleSample(KWin::EffectWindow *window)
{
    auto it = m_cache.find(window);
    if (it == m_cache.end()) return;
    const auto now = Clock::now();
    const auto due = it->sampler->pending() ? now + it->readbackPollInterval(now)
                                          : it->lastRead + it->interval();
    // A natural paint may queue a read before the idle timer fires. Replace
    // that timer with the earlier GPU poll; its old callback is token-guarded.
    if (it->sampleScheduled && it->sampleDue <= due) return;
    const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(due - now);
    const int delay = std::max(1, int(remaining.count()) + 1);
    const quint64 token = it->sampleToken = ++m_nextSampleToken;
    it->sampleScheduled = true;
    it->sampleDue = due;
    QTimer::singleShot(delay, this,
                       [this, guarded = QPointer<KWin::EffectWindow>(window), token]() {
        if (!guarded) return;
        auto entry = m_cache.find(guarded);
        if (entry == m_cache.end() || entry->sampleToken != token) return;
        entry->sampleScheduled = false;
        if (!KWin::effects) return;
        if (guarded->isMinimized()) return; // Delayed eviction preserves the animation capture.
        const bool active = KWin::effects->activeWindow() == guarded;
        if (entry->resetReadback) {
            // Focus callbacks only mark CPU state. Retire the old GPU read in
            // the next paint, where the correct context is already current.
            requestSample(guarded, entry->panel.united(entry->cover));
            return;
        }
        if (entry->sampler->pending()) {
            // Fence polling and mapping need a context, but no scene repaint.
            // A source repaint invalidates ContinuousClip's whole-window FBO.
            KWin::effects->makeOpenGLContextCurrent();
            if (!sameSize(entry->windowSize, guarded->frameGeometry().size())) {
                entry->sampler->discard();
                entry->requestRefresh();
            } else if (consumeSample(*entry, Clock::now())) {
                const QRectF frame = guarded->frameGeometry();
                // The initial confirmed tint has no published hit rect yet.
                // Repaint the cached cover, including its expanded margins.
                repaintRect(entry->cover.translated(frame.topLeft()).intersected(frame));
            }
            if (active || entry->sampler->pending() || entry->needsFollowup()) scheduleSample(guarded);
        } else if (active || entry->needsFollowup()) {
            requestSample(guarded, entry->panel.united(entry->cover), entry->sampler->probeRect());
        }
    });
}

void ButtonRenderer::requestSample(KWin::EffectWindow *window, const QRectF &panel, const QRectF &probe)
{
    if (!KWin::effects || !window) {
        return;
    }
    const QRectF frame = window->frameGeometry();
    // Include the top-anchored RGB gutter and the whole vertical boundary
    // probe, even when the configured controls start lower down the window.
    const QRectF band = probe.isEmpty()
        ? QRectF(frame.x(), frame.y(), frame.width(), std::min(frame.height(), panel.bottom() + 4))
        : probe.translated(frame.topLeft()).adjusted(-1, -1, 1, 1).intersected(frame);
    repaintRect(band);
}

void ButtonRenderer::repaintRect(const QRectF &globalRect)
{
    if (!KWin::effects || globalRect.isEmpty()) {
        return;
    }
    KWin::effects->addRepaint(KWin::RectF(globalRect.x(), globalRect.y(),
                                          globalRect.width(),
                                          globalRect.height()));
}

PanelGeometry ButtonRenderer::effectiveGeometry(KWin::EffectWindow *window,
                                                const AppConfig &config) const
{
    const auto it = m_pending.constFind(window);
    return it == m_pending.constEnd() ? config.geometry : it.value();
}

QRectF ButtonRenderer::panelRectFor(KWin::EffectWindow *window,
                                    const PanelGeometry &geometry) const
{
    if (!window) {
        return {};
    }
    const QRectF frame = window->frameGeometry();
    return panelRect(geometry, frame.size()).translated(frame.topLeft());
}

QRectF ButtonRenderer::currentRect(KWin::EffectWindow *window) const
{
    const auto pending = m_pending.constFind(window);
    if (pending != m_pending.constEnd()) {
        return panelRectFor(window, pending.value());
    }
    // No draft: the rectangle the panel was last drawn at, which is what is on
    // screen. Absent for a window whose panel is not drawn at all -- a window
    // being animated, or one the guards reject -- and then there is nothing to
    // damage.
    const auto hit = m_hits.constFind(window);
    if (hit == m_hits.constEnd()) return {};
    return hit->cooperative ? hit->panelRect.adjusted(-CooperativeLightPadding, -CooperativeLightPadding,
                                                     CooperativeLightPadding, CooperativeLightPadding)
                            : hit->panelRect;
}

PanelGeometry ButtonRenderer::pendingGeometry(KWin::EffectWindow *window) const
{
    return m_pending.value(window);
}

bool ButtonRenderer::hasPendingGeometry(KWin::EffectWindow *window) const
{
    return m_pending.contains(window);
}

void ButtonRenderer::setPendingGeometry(KWin::EffectWindow *window,
                                        const PanelGeometry &draft)
{
    if (!window) {
        return;
    }
    const auto existing = m_pending.constFind(window);
    if (existing != m_pending.constEnd()
        && sameGeometry(existing.value(), draft)) {
        return;
    }

    // The panel that is on screen now has to be repainted as well as the one
    // that is about to be, or the draft leaves a copy of itself behind at every
    // step of a drag.
    if (m_adjustBar.window == window && m_adjustBar.hasLayout) {
        repaintRect(m_adjustBar.layout.rect);
    }
    repaintRect(currentRect(window));
    m_pending[window] = draft;
    const QRectF nextPanel = panelRectFor(window, draft);
    repaintRect(nextPanel);
    if (m_adjusting.contains(window)) {
        const AdjustOptions opts = m_adjustOptions.value(window);
        repaintRect(adjustBarLayout(nextPanel, window->frameGeometry(),
                                    opts.canToggleScope, opts.hasExistingRule).rect);
    }
}

void ButtonRenderer::clearPendingGeometry(KWin::EffectWindow *window,
                                          const PanelGeometry &base)
{
    if (!window || !m_pending.contains(window)) {
        return;
    }
    if (m_adjustBar.window == window && m_adjustBar.hasLayout) {
        repaintRect(m_adjustBar.layout.rect);
    }
    repaintRect(panelRectFor(window, m_pending.value(window)));
    m_pending.remove(window);
    // `base` rather than currentRect(): after the removal the hit rects still
    // hold the draft, because that is what the last frame was painted with. The
    // geometry the configuration resolves to is the one the next frame draws,
    // and only the caller knows it.
    repaintRect(panelRectFor(window, base));
}

void ButtonRenderer::setAdjusting(KWin::EffectWindow *window, bool adjusting)
{
    if (!window) {
        return;
    }
    const bool was = m_adjusting.contains(window);
    if (was == adjusting) {
        return;
    }
    const QRectF rect = currentRect(window);
    if (adjusting) {
        m_adjusting.insert(window);
        // The hover ring goes away with the adjust ring.
        if (m_hoverWindow == window) {
            m_hovered = Action::None;
            m_insidePanel = false;
            m_nearLights = false;
        }
    } else {
        m_adjusting.remove(window);
        m_adjustOptions.remove(window);
        if (m_adjustBar.window == window) {
            if (m_adjustBar.hasLayout) {
                repaintRect(m_adjustBar.layout.rect);
            }
            m_adjustBar = AdjustBarCache{};
        }
    }
    // The panel is drawn differently either way, and the texture is keyed on
    // which, so the whole rectangle has to be redrawn.
    repaintRect(rect);
}

bool ButtonRenderer::adjusting(KWin::EffectWindow *window) const
{
    return m_adjusting.contains(window);
}

void ButtonRenderer::setAdjustOptions(KWin::EffectWindow *window,
                                      OverlayMode mode,
                                      MatchScope scope,
                                      bool canToggleScope,
                                      bool hasRole,
                                      bool hasExistingRule)
{
    if (!window) {
        return;
    }
    m_adjustOptions[window] = AdjustOptions{
        mode, scope, canToggleScope, hasRole, hasExistingRule
    };
    if (m_adjustBar.window == window) {
        m_adjustBar.state.mode = mode;
        m_adjustBar.state.scope = scope;
        m_adjustBar.state.canToggleScope = canToggleScope;
        m_adjustBar.state.hasRole = hasRole;
        m_adjustBar.state.hasExistingRule = hasExistingRule;
        if (m_adjustBar.hasLayout) {
            repaintRect(m_adjustBar.layout.rect);
        }
    } else {
        const QRectF panel = currentRect(window);
        if (!panel.isEmpty()) {
            repaintRect(adjustBarLayout(panel, window->frameGeometry(),
                                        canToggleScope, hasExistingRule).rect);
        }
    }
    repaintRect(currentRect(window));
}

bool ButtonRenderer::adjustBarContains(const QPointF &logicalPos) const
{
    if (!m_adjustBar.window || !m_adjustBar.hasLayout
        || !m_adjustBar.layout.rect.contains(logicalPos)) {
        return false;
    }
    return exposedAt(m_adjustBar.window, logicalPos);
}

std::optional<AdjustAction> ButtonRenderer::adjustBarActionAt(const QPointF &logicalPos) const
{
    if (!adjustBarContains(logicalPos)) {
        return std::nullopt;
    }
    return KOS::adjustBarActionAt(m_adjustBar.layout, logicalPos);
}

void ButtonRenderer::setAdjustBarHovered(const QPointF &logicalPos)
{
    if (!m_adjustBar.window || !m_adjustBar.hasLayout) {
        return;
    }
    const std::optional<AdjustAction> hovered = adjustBarActionAt(logicalPos);
    if (hovered == m_adjustBar.state.hovered) {
        return;
    }
    m_adjustBar.state.hovered = hovered;
    repaintRect(m_adjustBar.layout.rect);
}

KWin::GLTexture *ButtonRenderer::adjustBarTexture(qreal scale,
                                                  const AdjustBarLayout &layout,
                                                  const AdjustBarState &state)
{
    const QString key = adjustBarTextureKey(scale, layout, state);
    const auto it = m_textures.find(key);
    if (it != m_textures.end()) {
        return it->second.get();
    }
    return cacheTexture(key, buildAdjustBar(scale, layout, state));
}

KWin::GLTexture *ButtonRenderer::backgroundTexture(const QSizeF &panelSize, qreal scale,
                                                   const PanelGeometry &geometry, const PanelWindowContour &contour)
{
    const QSize deviceSize(std::max(1, qRound(panelSize.width() * scale)),
                           std::max(1, qRound(panelSize.height() * scale)));
    const QString key = QStringLiteral("background_%1x%2@%3_f%4")
                            .arg(deviceSize.width())
                            .arg(deviceSize.height())
                            .arg(qRound(scale * 100))
                            .arg(panelBackgroundKey(geometry, contour));
    const auto found = m_textures.find(key);
    if (found != m_textures.end()) return found->second.get();

    const QSize superSize(deviceSize.width() * Supersample,
                          deviceSize.height() * Supersample);
    QImage superImage(superSize, QImage::Format_ARGB32_Premultiplied);
    superImage.fill(Qt::transparent);

    QPainter painter(&superImage);
    painter.setRenderHint(QPainter::Antialiasing);
    const qreal sx = qreal(superSize.width()) / panelSize.width();
    const qreal sy = qreal(superSize.height()) / panelSize.height();
    painter.scale(sx, sy);
    painter.setPen(Qt::NoPen);
    painter.setBrush(Qt::white);
    painter.drawPath(panelBackgroundPath(QRectF(QPointF(), panelSize), geometry, contour));
    painter.end();

    QImage image = superImage.scaled(deviceSize, Qt::IgnoreAspectRatio,
                                     Qt::SmoothTransformation);
    return cacheTexture(key, std::move(image));
}

KWin::GLTexture *ButtonRenderer::panelTexture(const QSizeF &panelSize, qreal scale,
                                               bool active, bool dark,
                                               const PanelGeometry &geometry,
                                               Action hovered, bool adjusting,
                                               bool maximized, bool showGlyphs, const PanelWindowContour &contour)
{
    // The device size and scale are part of the key so each output scale gets
    // pixel-perfect rasterisation. The maximized flag is part of it for the same
    // reason: it is the same panel with the restore glyph on its green dot.
    const QSize deviceSize(std::max(1, qRound(panelSize.width() * scale)),
                           std::max(1, qRound(panelSize.height() * scale)));
    const QString shapeKey = adjusting ? panelBackgroundKey(geometry, contour) : QStringLiteral("none");
    const QString key = QStringLiteral("%1x%2@%3_%4_%5_%6_%7_%8_%9_%10_%11_%12_%13_f%14")
                            .arg(deviceSize.width())
                            .arg(deviceSize.height())
                            .arg(qRound(scale * 100))
                            .arg(active ? 1 : 0)
                            .arg(dark ? 1 : 0)
                            .arg(geometry.buttonSize)
                            .arg(geometry.buttonSpacing)
                            .arg(static_cast<int>(hovered))
                            .arg(qRound(geometry.panelPadding))
                            // Horizontal padding, which is not the panel's
                            // height: two panels can agree on every rounded
                            // value above and still be different widths.
                            .arg(qRound(effectivePanelPaddingX(geometry) * 4))
                            .arg(adjusting ? 1 : 0)
                            .arg(maximized ? 1 : 0)
                            .arg(showGlyphs ? 1 : 0)
                            .arg(shapeKey)
        + QStringLiteral("_%1_%2_%3_%4_%5_%6").arg(geometry.independentBackground)
            .arg(geometry.coverage.left()).arg(geometry.coverage.top())
            .arg(geometry.coverage.right()).arg(geometry.coverage.bottom())
            .arg(static_cast<int>(geometry.position));
    auto it = m_textures.find(key);
    if (it == m_textures.end()) {
        return cacheTexture(key, buildPanel(panelSize, scale, active, dark,
                                            geometry, hovered, adjusting,
                                            maximized, showGlyphs, contour));
    }
    return it->second.get();
}

KWin::GLTexture *ButtonRenderer::cooperativeTexture(const QSizeF &size, qreal scale,
    Type type, bool active, bool hovered, bool maximized, bool glyphs)
{
    const QString key = QStringLiteral("cooperative:%1:%2:%3:%4:%5:%6:%7:%8")
        .arg(size.width()).arg(size.height()).arg(scale).arg(int(type)).arg(active).arg(hovered).arg(maximized).arg(glyphs);
    if (auto found = m_textures.find(key); found != m_textures.end()) return found->second.get();
    return cacheTexture(key, renderCooperativeLight(size, scale, type, active, hovered, maximized, glyphs));
}

KWin::GLTexture *ButtonRenderer::cacheTexture(const QString &key, QImage image)
{
    const qsizetype bytes = image.sizeInBytes();
    if (m_textureBytes + bytes > MaxTextureCacheBytes) {
        m_textures.clear();
        m_textureBytes = 0;
    }
    auto texture = KWin::GLTexture::upload(image);
    if (!texture) {
        return nullptr;
    }
    // Sliced draws can sample just beyond an outer texel at a fractional-scale
    // edge. Repeating would pull pixels from the opposite side of the panel.
    texture->setWrapMode(GL_CLAMP_TO_EDGE);
    texture->setFilter(GL_LINEAR);
    m_textureBytes += bytes;
    return m_textures.emplace(key, std::move(texture)).first->second.get();
}

void ButtonRenderer::setHovered(KWin::EffectWindow *window, Action action, bool insidePanel, bool nearLights)
{
    const bool panelIn = (window != nullptr && insidePanel);
    const bool lightsIn = (window != nullptr && (action != Action::None || nearLights));
    if (m_hoverWindow == window && m_hovered == action && m_insidePanel == panelIn && m_nearLights == lightsIn) {
        return;
    }

    // Through the compositor rather than through the window:
    // EffectWindow::addRepaintFull() called from a pointer-motion handler has
    // been crashing KWin, and only the panel rectangle changes anyway.
    repaintRect(currentRect(m_hoverWindow));
    m_hoverWindow = window;
    m_hovered = action;
    m_insidePanel = panelIn;
    m_nearLights = lightsIn;
    repaintRect(currentRect(window));
}

void ButtonRenderer::repaintPanels(KWin::EffectWindow *a, KWin::EffectWindow *b)
{
    for (auto *window : {a, b}) {
        const auto entry = m_cache.find(window);
        if (entry == m_cache.end()) continue;
        entry->requestRefresh();
        entry->resetReadback = true;
        // Updating only the chip would leave the adjacent sampling strip out
        // of this frame's damage, delaying the new focus color again.
        requestSample(window, entry->panel.united(entry->cover));
    }
    // Through the compositor, for the reason setHovered() gives. Only the panels
    // that are on screen: currentRect() is the rectangle a panel was last drawn
    // at, and empty for a window that has none.
    repaintRect(currentRect(a));
    if (b != a) {
        const QRectF panel = currentRect(b);
        // An inactive CSD window may have no cached tint and therefore no
        // panel yet. Give it one paint on activation so its first read runs.
        repaintRect(panel.isEmpty() && b ? QRectF(b->frameGeometry()) : panel);
    }
}

void ButtonRenderer::contentChanged(KWin::EffectWindow *window)
{
    const auto entry = m_cache.find(window);
    if (entry == m_cache.end()) return;
    if (window->isMinimized()) return;
    entry->contentChanged();
    // Client damage requests one refresh even for an inactive window. Keep
    // the last attempt time so video/scroll damage cannot bypass the budget.
    scheduleSample(window);
}

void ButtonRenderer::captionChanged(KWin::EffectWindow *window, const AppConfig &config)
{
    if (!window || m_adjusting.contains(window) || config.cooperativeControls) {
        return;
    }
    const QRectF previous = currentRect(window).intersected(window->frameGeometry());
    const QRectF next = config.showButtons ? panelRectFor(window, config.geometry) : QRectF();
    if (sameSize(previous.size(), next.size())
        && std::abs(previous.x() - next.x()) <= SizeTolerance
        && std::abs(previous.y() - next.y()) <= SizeTolerance) {
        return;
    }
    repaintRect(previous);
    repaintRect(next);
}

int ButtonRenderer::zoomDotIndex(ButtonPosition position)
{
    // The light the tiling menu hangs from: the one that performs the action
    // the menu is about. Asked through the order table rather than written down
    // as a number, so that reordering the panel moves the anchor with the light
    // it belongs to -- the same reason hitTest() asks.
    for (int i = 0; i < TypeCount; ++i) {
        if (actionFor(typeAt(i, position)) == Action::Maximize) {
            return i;
        }
    }
    return 0;
}

bool ButtonRenderer::openTileMenu(KWin::EffectWindow *window)
{
    if (!window) {
        return false;
    }
    if (m_menu.window == window) {
        return true;
    }

    // A window that cannot be resized has nothing to choose here: every cell but
    // Restore is a size the window takes on, and KWin's own tiling refuses a
    // window without a resize -- as does maximizing it. Offering eight cells of
    // which seven do nothing is worse than offering none, so there is no menu to
    // open.
    if (KWin::Window *w = window->window(); !w || !w->isResizable()) {
        return false;
    }

    // The menu hangs from a panel that is on screen. A window whose panel was
    // not drawn this frame -- one being animated, one that is covered, one
    // whose tint has not been read yet -- has nothing for it to hang from, and
    // m_hits holds nothing for it either.
    const auto hit = m_hits.constFind(window);
    if (hit == m_hits.constEnd()) {
        return false;
    }
    const QRectF panelRect = hit.value().panelRect;
    const std::optional<QRectF> menu =
        tileMenuRect(panelRect, window->frameGeometry(),
                     hit.value().dots[zoomDotIndex(hit.value().position)].center());
    if (!menu) {
        return false;
    }

    // One at a time. Opening a second one is what the input filter does when
    // the pointer moves from one window's panel to another's.
    closeTileMenu();
    m_menu.window = window;
    m_menu.hovered = std::nullopt;
    // Where it is, known before the frame that draws it: the motion that is
    // already on its way must find the menu where it is about to be, or it
    // would arrive outside it and close it again. Every later frame recomputes
    // this from where the panel and the window are then.
    m_menu.rect = *menu;
    repaintRect(panelRect);
    repaintRect(*menu);
    return true;
}

void ButtonRenderer::closeTileMenu()
{
    if (!m_menu.window) {
        return;
    }
    const QRectF rect = m_menu.rect;
    m_menu = TileMenuState{};
    // The menu is not there any more, so the pixels it was drawn over have to
    // be painted again.
    repaintRect(rect);
}

KWin::EffectWindow *ButtonRenderer::tileMenuWindow() const
{
    return m_menu.window;
}

bool ButtonRenderer::tileMenuRegionContains(const QPointF &logicalPos) const
{
    // The menu's rectangle is set from the panel's and the window's geometry on
    // every frame the panel is drawn, and cleared on the frames it is not: empty
    // means there is no menu, wherever the pointer is.
    if (!m_menu.window || m_menu.rect.isEmpty()) {
        return false;
    }
    const auto hit = m_hits.constFind(m_menu.window);
    if (hit == m_hits.constEnd()) {
        return false;
    }

    // And, as for the panel itself, a part of the window that something is
    // stacked above belongs to that window rather than to this one. That is what
    // the drawing's clip used to stand in for -- and no longer can, now that the
    // clip is the frame's damage rather than the window's visible region.
    if (!exposedAt(m_menu.window, logicalPos)) {
        return false;
    }
    if (m_menu.rect.contains(logicalPos)) {
        return true;
    }

    const HitRects &rects = hit.value();
    if (rects.interceptRect.contains(logicalPos)) {
        return true;
    }

    // The column between the panel and the menu, as wide as the panel. The
    // menu's top edge is the panel's bottom edge, so in the ordinary case this
    // is a column of no height and the walk from the light down into the menu
    // passes from one straight into the other. It has height when the menu was
    // slid sideways to fit inside the window: then the pointer can leave the
    // panel's columns above the menu's, and this is what keeps the two ends of
    // that walk joined.
    const QRectF column(rects.panelRect.left(), rects.panelRect.bottom(),
                        rects.panelRect.width(),
                        m_menu.rect.bottom() - rects.panelRect.bottom());
    return column.contains(logicalPos);
}

std::optional<TilePreset> ButtonRenderer::tileMenuPresetAt(
    const QPointF &logicalPos) const
{
    return KOS::tileMenuPresetAt(m_menu.rect, logicalPos);
}

void ButtonRenderer::setTileMenuHovered(const QPointF &logicalPos)
{
    if (!m_menu.window) {
        return;
    }
    const std::optional<TilePreset> preset =
        KOS::tileMenuPresetAt(m_menu.rect, logicalPos);
    if (preset == m_menu.hovered) {
        return;
    }
    // The whole box rather than the two cells: it is 139x73, and a highlight
    // that moved from one cell to the next would otherwise have to be drawn out
    // of one rectangle and into another on the same frame.
    repaintRect(m_menu.rect);
    m_menu.hovered = preset;
}

QImage ButtonRenderer::buildPanel(const QSizeF &panelSize, qreal scale, bool active,
                                   bool dark, const PanelGeometry &geometry,
                                   Action hovered, bool adjusting,
                                   bool maximized, bool showGlyphs, const PanelWindowContour &contour) const
{
    const QSize deviceSize(std::max(1, qRound(panelSize.width() * scale)),
                           std::max(1, qRound(panelSize.height() * scale)));
    const QSize superSize(deviceSize.width() * Supersample,
                          deviceSize.height() * Supersample);

    QImage superImage(superSize, QImage::Format_ARGB32_Premultiplied);
    superImage.fill(Qt::transparent);

    QPainter painter(&superImage);
    painter.setRenderHint(QPainter::Antialiasing, true);
    const qreal sx = qreal(superSize.width()) / panelSize.width();
    const qreal sy = qreal(superSize.height()) / panelSize.height();
    painter.scale(sx, sy);

    const qreal w = panelSize.width();
    const qreal h = panelSize.height();

    if (adjusting) {
        // The panel is being positioned. A ring says which panel is being
        // positioned without covering any of it -- and without a numeric
        // readout, which would need a second texture over the thing whose
        // position is the whole point of the exercise. The file the commit
        // writes is the readout.
        constexpr qreal RingWidth = 1.5;
        painter.setPen(QPen(QColor(0x0A, 0x84, 0xFF), RingWidth));
        painter.setBrush(Qt::NoBrush);
        const QRectF ringRect = QRectF(0, 0, w, h).adjusted(
            RingWidth / 2.0, RingWidth / 2.0, -RingWidth / 2.0, -RingWidth / 2.0);
        painter.drawPath(panelBackgroundPath(ringRect, geometry, contour));

        // The grips, one bar on each edge. They are what makes the width and the
        // height adjustable on their own rather than through the dot size, and
        // they are drawn from gripRect() -- the same rects the session
        // hit-tests -- so the handle that is under the pointer is always the
        // handle that moves.
        painter.setPen(QPen(dark ? QColor(255, 255, 255, 0x90)
                                 : QColor(0, 0, 0, 0x30),
                            0.75));
        painter.setBrush(QColor(0x0A, 0x84, 0xFF));
        for (const PanelEdge edge : {PanelEdge::Left, PanelEdge::Right,
                                     PanelEdge::Top, PanelEdge::Bottom}) {
            painter.drawRect(gripRect(geometry, edge));
        }
    }

    for (int i = 0; i < TypeCount; ++i) {
        const Type type = typeAt(i, geometry.position);
        const QRectF disc = dotRect(panelSize, geometry, i);

        // Hover: a delicate, smooth focus halo around the hovered dot.
        if (actionFor(type) == hovered) {
            drawHoverRing(painter, disc, type, dark);
        }

        drawLight(painter, disc, type, active, maximized, showGlyphs);
    }

    painter.end();
    return superImage.scaled(deviceSize, Qt::IgnoreAspectRatio,
                             Qt::SmoothTransformation);
}

KWin::GLTexture *ButtonRenderer::tileMenuTexture(qreal scale, bool dark,
                                                 std::optional<TilePreset> hovered)
{
    const QSizeF size = tileMenuSize();
    const QSize deviceSize(std::max(1, qRound(size.width() * scale)),
                           std::max(1, qRound(size.height() * scale)));
    const QString key = QStringLiteral("menu_%1x%2@%3_%4_%5")
                            .arg(deviceSize.width())
                            .arg(deviceSize.height())
                            .arg(qRound(scale * 100))
                            .arg(dark ? 1 : 0)
                            .arg(hovered ? static_cast<int>(*hovered) : -1);
    auto it = m_textures.find(key);
    if (it == m_textures.end()) {
        return cacheTexture(key, buildTileMenu(scale, dark, hovered));
    }
    return it->second.get();
}

QImage ButtonRenderer::buildTileMenu(qreal scale, bool dark,
                                     std::optional<TilePreset> hovered) const
{
    const QSizeF size = tileMenuSize();
    const QSize deviceSize(std::max(1, qRound(size.width() * scale)),
                           std::max(1, qRound(size.height() * scale)));
    const QSize superSize(deviceSize.width() * Supersample,
                          deviceSize.height() * Supersample);

    QImage superImage(superSize, QImage::Format_ARGB32_Premultiplied);
    superImage.fill(Qt::transparent);

    QPainter painter(&superImage);
    painter.setRenderHint(QPainter::Antialiasing, true);
    const qreal sx = qreal(superSize.width()) / size.width();
    const qreal sy = qreal(superSize.height()) / size.height();
    painter.scale(sx, sy);

    // Opaque, like the panel, and with a hairline of its own: the menu hangs
    // over the window's own content rather than over its title bar, and a menu
    // that happened to match what is behind it would have no edge at all.
    const QRectF box(QPointF(0, 0), size);
    painter.setPen(QPen(dark ? QColor(255, 255, 255, 0x1A) : QColor(0, 0, 0, 0x1A),
                        0.75));
    painter.setBrush(dark ? QColor(28, 28, 32) : QColor(242, 242, 245));
    painter.drawRoundedRect(box, TileMenuRadius, TileMenuRadius);

    const TileMenuCells cells = tileMenuCells(box);
    for (int i = 0; i < TilePresetCount; ++i) {
        const TilePreset preset = tilePresetAt(i);

        if (hovered && *hovered == preset) {
            painter.setPen(Qt::NoPen);
            painter.setBrush(dark ? QColor(255, 255, 255, 0x1F)
                                  : QColor(0, 0, 0, 0x16));
            painter.drawRoundedRect(cells[i], 6.0, 6.0);
        }

        drawTilePictogram(painter, cells[i], preset, dark);
    }

    painter.end();
    return superImage.scaled(deviceSize, Qt::IgnoreAspectRatio,
                             Qt::SmoothTransformation);
}

Type ButtonRenderer::typeAt(int index, ButtonPosition position)
{
    // Which light sits in each of the three positions of the legacy panel,
    // left to right. The colours, the glyphs, the hit-testing and the actions
    // all follow this, so reordering the panel is this line and nothing else.
    // Right-pinned panels match KDE/Windows layout (IAX = minimize, maximize,
    // close); left-pinned panels match macOS layout (XIA = close, minimize,
    // maximize). Cooperative buttons use CooperativeSlotType instead: their
    // slots are protocol action indices, not panel positions.
    constexpr Type RightOrder[TypeCount] = {Minimize, Maximize, Close};
    constexpr Type LeftOrder[TypeCount] = {Close, Minimize, Maximize};

    if (index < 0 || index >= TypeCount) {
        return Close;
    }
    return position == ButtonPosition::Left ? LeftOrder[index] : RightOrder[index];
}

ButtonRenderer::Action ButtonRenderer::actionFor(Type type)
{
    switch (type) {
    case Close: return Action::Close;
    case Minimize: return Action::Minimize;
    case Maximize: return Action::Maximize;
    case TypeCount: break;
    }
    return Action::None;
}

ButtonRenderer::Action ButtonRenderer::hitTest(const QPointF &logicalPos,
                                               KWin::EffectWindow **window,
                                               bool *insidePanel,
                                               bool *nearLights) const
{
    if (window) {
        *window = nullptr;
    }
    if (insidePanel) {
        *insidePanel = false;
    }
    if (nearLights) {
        *nearLights = false;
    }

    // Most motion events land nowhere near a panel, and the stacking order is
    // only needed for the ones that do.
    bool nearPanel = false;
    for (auto it = m_hits.constBegin(); it != m_hits.constEnd(); ++it) {
        if (it.value().interceptRect.contains(logicalPos)) {
            nearPanel = true;
            break;
        }
    }
    if (!nearPanel || !KWin::effects) {
        return Action::None;
    }

    // Topmost first. Two windows can have their panels over the same pixels --
    // a stacked pair sharing a top-left corner, say -- and only the one on top
    // is on screen; taking the other would act on a window the pointer is not
    // even pointing at.
    const QList<KWin::EffectWindow *> windows = KWin::effects->stackingOrder();
    for (int i = windows.size() - 1; i >= 0; --i) {
        KWin::EffectWindow *w = windows[i];
        if (!w || !w->isVisible() || w->isDeleted() || w->isFullScreen()) {
            continue;
        }
        const auto found = m_hits.constFind(w);
        if (found == m_hits.constEnd()) {
            continue;
        }
        const HitRects &hit = found.value();
        if (!hit.interceptRect.contains(logicalPos)) {
            continue;
        }
        if (!exposedAt(w, logicalPos)) {
            continue;
        }

        if (hit.cooperative) {
            bool onButton = false;
            for (const auto &dot : hit.dots) onButton = onButton || dot.contains(logicalPos);
            if (!onButton) continue; // Transparent gaps remain the application's drag area.
        } else if (hit.overlayMode == OverlayMode::Transparent
                   && !m_adjusting.contains(w)) {
            // Same principle for a transparent overlay without a plate: gaps
            // between the lights stay the application's drag area. While the
            // window is being adjusted the whole draft panel must stay
            // grabbable, so the adjust session keeps the full interception.
            bool onButton = false;
            for (const auto &dot : hit.dots) onButton = onButton || dot.contains(logicalPos);
            if (!onButton) continue;
        }

        if (window) {
            *window = w;
        }
        if (insidePanel) {
            *insidePanel = true;
        }
        if (nearLights) {
            *nearLights = hit.clusterRect.contains(logicalPos);
        }

        for (int i = 0; i < TypeCount; ++i) {
            if (hit.dots[i].contains(logicalPos)) {
                return actionFor(hit.cooperative ? CooperativeSlotType[i] : typeAt(i, hit.position));
            }
        }
        // Inside the panel but not on a dot: swallow the click, no action.
        return Action::None;
    }

    return Action::None;
}

void ButtonRenderer::syncHits(KWin::EffectWindow *window)
{
    if (!m_hits.contains(window)) {
        const auto source = m_sourceHits.constFind(window);
        if (source == m_sourceHits.cend()) return;
        m_hits.insert(window, source.value());
    }
    auto it = m_hits.find(window);
    if (it == m_hits.end()) return;
    const QPointF origin = window->frameGeometry().topLeft();
    const QPointF delta = origin - it->windowOrigin;
    it->windowOrigin = origin;
    it->panelRect.translate(delta);
    it->interceptRect.translate(delta);
    it->clusterRect.translate(delta);
    for (auto &dot : it->dots) dot.translate(delta);
    if (m_menu.window == window) {
        m_menu.rect = tileMenuRect(it->panelRect, window->frameGeometry(),
            it->dots[zoomDotIndex(it->position)].center()).value_or(QRectF());
    }
    if (m_adjustBar.window == window && m_adjustBar.hasLayout) {
        m_adjustBar.layout.rect.translate(delta);
        for (auto &button : m_adjustBar.layout.buttons) {
            button.rect.translate(delta);
        }
    }
}

void ButtonRenderer::clearHits(KWin::EffectWindow *window, bool clearSource)
{
    m_hits.remove(window);
    if (clearSource) m_sourceHits.remove(window);
    if (m_menu.window == window) {
        if (window->isFullScreen()) {
            closeTileMenu();
        } else {
            m_menu.rect = QRectF();
        }
    }
}

void ButtonRenderer::dropSamplingCache(KWin::EffectWindow *window)
{
    m_cache.remove(window); // Destructor retires the PBO in a current GL context.
}

void ButtonRenderer::forget(KWin::EffectWindow *window)
{
    m_hits.remove(window);
    m_sourceHits.remove(window);
    m_cache.remove(window);
    // A draft and an adjust ring belong to a window that has gone away. The
    // session that was holding them is told separately by AdjustSession, which
    // is the only thing that could still be pointing at the pointer.
    m_pending.remove(window);
    m_adjusting.remove(window);
    m_adjustOptions.remove(window);

    // The menu hangs from this window's panel, so it goes with it. Nothing is
    // repainted -- there is no window to repaint -- and the hit rects it was
    // tested against are gone with m_hits above.
    if (m_menu.window == window) {
        m_menu = TileMenuState{};
    }
    if (m_adjustBar.window == window) {
        m_adjustBar = AdjustBarCache{};
    }

    // Critical: drop the hover reference too. Otherwise the next mouse move
    // would call addRepaintFull() on a window that has already been destroyed.
    if (m_hoverWindow == window) {
        m_hoverWindow = nullptr;
        m_hovered = Action::None;
        m_insidePanel = false;
        m_nearLights = false;
    }
}

void ButtonRenderer::invalidateAll()
{
    m_cache.clear();
    m_hits.clear();
    m_sourceHits.clear();
    m_hoverWindow = nullptr;
    m_hovered = Action::None;
    m_insidePanel = false;
    m_nearLights = false;
    if (m_adjustBar.window && m_adjustBar.hasLayout) {
        repaintRect(m_adjustBar.layout.rect);
    }
    m_adjustBar.hasLayout = false;
    // m_pending and m_adjusting are deliberately kept: they belong to a session
    // that is still running, and reloading the configuration is not a reason to
    // throw away the panel the user is in the middle of positioning.
}

bool ButtonRenderer::cooperativeControls(KWin::EffectWindow *window) const
{
    const auto it = m_hits.constFind(window);
    return it != m_hits.constEnd() && it->cooperative;
}

QJsonObject ButtonRenderer::controlDiagnostics(KWin::EffectWindow *window) const
{
    QJsonObject result{{"sampling", m_cache.contains(window)}};
    const auto cached = m_cache.constFind(window);
    if (cached != m_cache.constEnd()) {
        result.insert("tintKnown", cached->known);
        result.insert("tintColor", cached->color.name());
        result.insert("tintSameFrame", cached->sameFrameTint);
        result.insert("tintStartingUp", cached->startingUp(Clock::now()));
        result.insert("tintIntervalMs", int(cached->interval().count()));
        result.insert("tintReadbackPending", cached->sampler->pending());
        result.insert("tintChangePending", cached->pending);
        result.insert("backgroundBottom", cached->backgroundBottom);
    }
    const auto it = m_hits.constFind(window);
    if (it == m_hits.constEnd()) { result.insert("painted", false); return result; }
    const auto rectJson = [](const QRectF &rect) {
        return QJsonArray{rect.x(), rect.y(), rect.width(), rect.height()};
    };
    result.insert("painted", true);
    result.insert("cooperative", it->cooperative);
    result.insert("background", !it->cooperative);
    result.insert("localRect", rectJson(it->panelRect.translated(-window->frameGeometry().topLeft())));
    QJsonArray buttons;
    for (const auto &rect : it->dots) buttons.append(rectJson(rect));
    result.insert("buttons", buttons);
    return result;
}

} // namespace KOS
