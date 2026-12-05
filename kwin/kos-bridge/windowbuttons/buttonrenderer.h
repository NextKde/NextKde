#pragma once

#include <QColor>
#include <QHash>
#include <QImage>
#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QRectF>
#include <QSet>
#include <QSizeF>
#include <QString>
#include <chrono>
#include <map>
#include <memory>
#include <optional>

#include "adjustbar.h"
#include "buttonglyph.h"
#include "buttonconfig.h"
#include "titlebarmetrics.h"
#include "titlebargputint.h"
#include "titlebartint.h"
#include "tilemenu.h"
#include "painttransform.h"

namespace KWin
{
class EffectWindow;
class RenderTarget;
class RenderViewport;
class Region;
class GLTexture;
}

namespace KOS
{

// Draws an iPadOS-style rounded panel behind three traffic-light buttons,
// covering the window controls that a client-side decorated application drew
// for itself. The panel is opaque so it covers them rather than floating
// transparently above them.
//
// Where it goes is configured, not measured: see AppConfig::offset. Only its
// tint is read from the window, because a bar's colour is a property of the
// whole bar and a median over it is right even where nothing in it is
// understood -- see titlebarmetrics.h.
class ButtonRenderer : public QObject
{
    Q_OBJECT
public:
    ButtonRenderer();
    ~ButtonRenderer() override;

    struct DecorationButtonVisual {
        QRectF dot; // window-local logical 14x14 rect (empty = absent)
        bool hovered = false;
        bool pressed = false;
        bool enabled = true;
    };

    // Paint native kos_decoration traffic-light dots directly in the compositor
    // pass so SSD windows match the exact 4x supersampled HDR-vivid appearance
    // of floating and cooperative controls while keeping native decoration input.
    void paintDecorationButtons(const KWin::RenderViewport &viewport,
                                KWin::EffectWindow *window,
                                const KWin::Region &deviceRegion,
                                const std::array<DecorationButtonVisual, TypeCount> &buttons,
                                bool showGlyphs,
                                const PaintTransform &transform);

    void paint(const KWin::RenderTarget &renderTarget,
               const KWin::RenderViewport &viewport,
               KWin::EffectWindow *window,
               const AppConfig &config,
               const KWin::Region &deviceRegion,
               const PaintTransform &transform, bool sourceCapture = false,
               bool coverOnly = false);

    enum class Action { None, Close, Minimize, Maximize };

    // Hit-test a global logical pointer position against the panels currently
    // on screen. Returns the action and, via `window`, the owning window.
    // `insidePanel` (optional) is set to true whenever the point is anywhere
    // the panel takes the pointer, even between the dots or in the margin
    // around it, so the caller can swallow the event instead of letting it
    // reach the application's own controls underneath.
    //
    // The point has to be over a part of the window that is not covered by
    // anything above it, and the topmost window wins where two panels overlap.
    Action hitTest(const QPointF &logicalPos, KWin::EffectWindow **window,
                   bool *insidePanel = nullptr,
                   bool *nearLights = nullptr) const;

    // Update which dot is hovered. Repaints the affected window when it changes.
    void setHovered(KWin::EffectWindow *window, Action action,
                    bool insidePanel = false, bool nearLights = false);

    // Damage the panels of two windows: the one that just stopped being the
    // active window and the one that just became it (`b` may be `a`). The lights
    // are coloured by which window is active, and the focus moving damages
    // nothing on its own -- an application may redraw its own title bar and a
    // decoration may follow the state, but neither is promised -- so without
    // this a panel shows the colours of the window that used to be active until
    // something else happens to repaint it.
    void repaintPanels(KWin::EffectWindow *a, KWin::EffectWindow *b);
    void contentChanged(KWin::EffectWindow *window);
    void captionChanged(KWin::EffectWindow *window, const AppConfig &config);

    // ---- the tiling menu --------------------------------------------------
    //
    // A menu of tiling presets that hangs from the panel's bottom edge, opened
    // by the input filter when the pointer is over the zoom light with Alt
    // held. Only one is open at a time, so the state below is a single menu
    // rather than one per window.
    //
    // It is drawn in the same pass as the panel, clipped to the same region, so
    // it is inside the window it belongs to: a window stacked above covers the
    // menu exactly as it would cover the window's own content.

    // Opens the menu under the window's zoom light -- the light whose action is
    // Action::Maximize, wherever the order puts it. False when the window has
    // no panel on screen this frame (nothing for the menu to hang from) or no
    // room under it, in which case nothing is drawn and nothing takes the
    // pointer.
    bool openTileMenu(KWin::EffectWindow *window);
    void closeTileMenu();
    // The window the open menu belongs to, or null when there is none.
    KWin::EffectWindow *tileMenuWindow() const;

    // Whether a point belongs to the open menu: the menu box, the panel it
    // hangs from, or the column of window between them. That region is what
    // keeps the walk from the light down into the menu unbroken -- it is wider
    // than the menu itself, because the menu is centred on the light and then
    // slid back inside the window, and the two ends of that walk do not always
    // line up.
    //
    // The region is where the menu *is*, worked out from the panel and the
    // window, and not from what the last frame happened to draw: a frame that
    // repaints the window's content damages none of the menu, and the menu is
    // still there. What is left is the one thing geometry cannot answer, whether
    // something is stacked over the menu, which is asked about the point the
    // same way the panel's own hit test asks it.
    bool tileMenuRegionContains(const QPointF &logicalPos) const;
    // The preset of the cell under a point, if it is in one.
    std::optional<TilePreset> tileMenuPresetAt(const QPointF &logicalPos) const;
    // Update which cell is highlighted, repainting the menu when it changes.
    void setTileMenuHovered(const QPointF &logicalPos);

    // ---- the adjust draft -------------------------------------------------
    //
    // A window being adjusted draws the draft geometry instead of the one the
    // configuration resolved to. It is kept here rather than in the session so
    // that everything downstream of the config in paint() -- the drawn panel,
    // the hit rects, the tint band, hitTest() -- follows it without knowing
    // about it.

    // Draw the window's panel with this geometry from now on, and repaint both
    // the panel that is on screen and the one that will be. The two are
    // different rectangles and both have to be damaged, or the panel leaves a
    // copy of itself behind at every step of a drag.
    void setPendingGeometry(KWin::EffectWindow *, const PanelGeometry &draft);
    // Back to the resolved configuration. `base` is the geometry the
    // configuration resolves to for this window, which is what the frame after
    // this one will draw -- this class does not know it, and the caller does.
    void clearPendingGeometry(KWin::EffectWindow *, const PanelGeometry &base);
    bool hasPendingGeometry(KWin::EffectWindow *) const;
    PanelGeometry pendingGeometry(KWin::EffectWindow *) const;

    // Whether the window is the one being adjusted, which draws the panel with
    // the adjust ring and suppresses the hover ring.
    void setAdjusting(KWin::EffectWindow *, bool adjusting);
    bool adjusting(KWin::EffectWindow *) const;
    void setAdjustOptions(KWin::EffectWindow *, OverlayMode mode,
                          MatchScope scope, bool canToggleScope,
                          bool hasRole, bool hasExistingRule);
    bool adjustBarContains(const QPointF &logicalPos) const;
    std::optional<AdjustAction> adjustBarActionAt(const QPointF &logicalPos) const;
    void setAdjustBarHovered(const QPointF &logicalPos);

    // Drop cached geometry for a window that has gone away.
    void forget(KWin::EffectWindow *window);
    void dropSamplingCache(KWin::EffectWindow *window);

    // Drop the hit rects of a window whose panel is not on screen this frame,
    // keeping its cached tint. A panel that is not drawn must not take the
    // pointer: the window is being animated, or it is not one this effect
    // draws a panel for at all.
    void syncHits(KWin::EffectWindow *window);
    void clearHits(KWin::EffectWindow *window, bool clearSource = false);

    // Drop every cached tint. Called when the configuration changes, since the
    // configuration decides which band is sampled.
    void invalidateAll();
    bool cooperativeControls(KWin::EffectWindow *) const;
    QJsonObject controlDiagnostics(KWin::EffectWindow *) const;
    int samplingWindowCount() const { return m_cache.size(); }

    // Whether this window carries any panel state that a caption change could
    // move: a sampled tint or published hit rects. A caption can change at
    // frame rate (a terminal's title), and the handler that reacts to it only
    // has to resolve the window's configuration when there is panel state to
    // repaint; otherwise the next paint resolves it anyway.
    bool tracksWindow(KWin::EffectWindow *window) const
    {
        return m_cache.contains(window) || m_hits.contains(window);
    }

private:
    // The light drawn in each of the three positions, left to right. `Type` is
    // what a light *is* -- its colour, its glyph, the action it performs -- and
    // where it sits is a separate decision, so the order lives in this one
    // function and nowhere else: the same three lights can be laid out in any
    // order without touching the colours, the glyphs, the hit-testing or the
    // actions. The lights themselves are drawn by buttonglyph.h, which owns
    // everything about one light and nothing about where it goes.
    static Type typeAt(int index, ButtonPosition position = ButtonPosition::Right);
    // The action a light performs. The inverse of nothing: `typeAt` says where a
    // light is, this says what it does.
    static Action actionFor(Type type);

    // Sample visible titlebars and preserve validated RGB between observations.
    // Returns false until two consistent usable readings confirm the first tint.
    //
    // Reading is easy; deciding when a reading is the bar rather than something
    // that happens to be under the panel for a moment is not, and is what most
    // of the state below is for.
    bool tintFor(const KWin::RenderTarget &renderTarget,
                 const KWin::RenderViewport &viewport,
                 KWin::EffectWindow *window,
                 const QRectF &panel,
                 const QRectF &cover,
                 const KWin::Region &deviceRegion,
                 bool *dark,
                 QColor *color = nullptr);

    // Poll in-flight reads without repainting; request a fresh capture at the
    // next sampling deadline. The timer is
    // cancelled with this renderer. Inactive windows finish bounded refreshes
    // after focus/damage; deleted windows are always skipped.
    void scheduleSample(KWin::EffectWindow *window);
    static void requestSample(KWin::EffectWindow *window, const QRectF &panel, const QRectF &probe = {});

    // The geometry the window's panel is drawn with: the draft while one is
    // being adjusted, otherwise the configuration's.
    PanelGeometry effectiveGeometry(KWin::EffectWindow *window,
                                    const AppConfig &config) const;

    // The panel's rectangle on screen in global logical pixels for a given
    // geometry, exactly as paint() draws it.
    QRectF panelRectFor(KWin::EffectWindow *, const PanelGeometry &) const;
    // The same for the geometry the panel currently has: the draft if there is
    // one, otherwise the rectangle it was last drawn at. Empty for a window
    // with no panel on screen.
    QRectF currentRect(KWin::EffectWindow *) const;

    // Damage one rectangle of the composited frame. Everything here repaints
    // through this: EffectWindow::addRepaintFull() called from a pointer
    // handler has been crashing KWin, and a panel is a small fixed rectangle.
    static void repaintRect(const QRectF &globalRect);

    KWin::GLTexture *backgroundTexture(const QSizeF &panelSize, qreal scale,
                                       const PanelGeometry &geometry, const PanelWindowContour &contour);
    KWin::GLTexture *panelTexture(const QSizeF &panelSize, qreal scale, bool active,
                                  bool dark, const PanelGeometry &geometry,
                                  Action hovered, bool adjusting, bool maximized, bool showGlyphs, const PanelWindowContour &contour);
    KWin::GLTexture *cooperativeTexture(const QSizeF &, qreal, Type, bool, bool, bool, bool);
    KWin::GLTexture *cacheTexture(const QString &key, QImage image);
    QImage buildPanel(const QSizeF &panelSize, qreal scale, bool active, bool dark,
                      const PanelGeometry &geometry, Action hovered,
                      bool adjusting, bool maximized, bool showGlyphs, const PanelWindowContour &contour) const;

    KWin::GLTexture *tileMenuTexture(qreal scale, bool dark, std::optional<TilePreset> hovered);
    QImage buildTileMenu(qreal scale, bool dark, std::optional<TilePreset> hovered) const;
    KWin::GLTexture *adjustBarTexture(qreal scale, const AdjustBarLayout &layout,
                                      const AdjustBarState &state);

    // Blit one of this effect's textures over a rectangle of the frame, clipped
    // to the part of the window that is actually being painted. The panel and
    // the tile menu both come through here, so the shader setup, the blend
    // state and its restoration exist once.
    void blit(const KWin::RenderViewport &viewport, const KWin::Region &clip,
              const QRectF &logicalRect, KWin::GLTexture *texture,
              const QColor &modulation = Qt::white,
              bool sameFrameTint = false, bool tintBackground = true,
              qreal opacity = 1.0, qreal brightness = 1.0);

    // The light that opens the tiling menu: the one that performs Action::Maximize.
    // Found through typeAt() so that reordering the panel moves the menu's
    // anchor with the light it belongs to.
    static int zoomDotIndex(ButtonPosition position = ButtonPosition::Right);

    std::map<QString, std::unique_ptr<KWin::GLTexture>> m_textures;
    qsizetype m_textureBytes = 0;
    TitlebarGpuTint m_gpuTint;

    // Times are read against this clock, which does not jump when the wall
    // clock does.
    using Clock = std::chrono::steady_clock;

    struct CacheEntry : TitlebarTintState {
        std::shared_ptr<TitlebarSampler> sampler = std::make_shared<TitlebarSampler>();
        bool sampleScheduled = false;
        Clock::time_point sampleDue{};
        quint64 sampleToken = 0;
        // Latest geometry for the timer's repaint. A resize updates these
        // without restarting the fast sampling phase.
        QSizeF windowSize;
        QRectF panel;
        QRectF cover;
        bool resetReadback = false;
        bool sameFrameTint = false;
        qreal backgroundBottom = -1;
        qreal pendingBottom = -1;
        int bottomVotes = 0;
        int bottomAttempts = 0;
        bool needsFollowup() const {
            return TitlebarTintState::needsFollowup() || (bottomVotes == 1 && bottomAttempts < WarmupReads);
        }
        std::chrono::milliseconds interval() const {
            return bottomVotes == 1 && bottomAttempts < WarmupReads
                ? WarmupInterval : TitlebarTintState::interval();
        }
    };
    static bool consumeSample(CacheEntry &entry, Clock::time_point now);
    QHash<KWin::EffectWindow *, CacheEntry> m_cache;
    quint64 m_nextSampleToken = 0;

    struct HitRects {
        bool cooperative = false;
        ButtonPosition position = ButtonPosition::Right;
        // A transparent overlay draws no plate, so gaps between the lights
        // stay the application's drag area -- except while that window is
        // being adjusted, when the whole draft panel has to remain grabbable.
        OverlayMode overlayMode = OverlayMode::Cover;
        QPointF windowOrigin;
        // The drawn panel, and the pointer area it claims: the panel expanded
        // by the intercept margin, never beyond the window's own edge.
        QRectF panelRect;
        QRectF interceptRect;
        // Bounding rectangle of the traffic light buttons cluster for hover feedback.
        QRectF clusterRect;
        // The three lights, by position rather than by action: which action a
        // position means is typeAt()'s business, and asking it here is what
        // keeps a reordered panel clickable at the position it is drawn in.
        QRectF dots[TypeCount];
    };
    QHash<KWin::EffectWindow *, HitRects> m_hits;
    // Source geometry survives temporary suppression during transformed paints.
    QHash<KWin::EffectWindow *, HitRects> m_sourceHits;

    // The tiling menu, if one is open. Its rectangle is recomputed from the
    // current panel and window rectangles on every frame that draws the panel
    // and cleared on the frames that do not -- so a window that moves under an
    // open menu takes the menu with it instead of leaving it behind, and a
    // window whose panel goes away takes the menu with it too. It is what the
    // input filter hit-tests, and it is deliberately not a record of which
    // pixels the last frame painted: those are two different questions, and
    // answering the second one here is what once left the menu on screen taking
    // no clicks.
    struct TileMenuState {
        KWin::EffectWindow *window = nullptr;
        QRectF rect;
        std::optional<TilePreset> hovered;
        bool dark = true;
    };
    TileMenuState m_menu;

    // The geometry an adjust session has dragged into place but not yet
    // committed. Survives invalidateAll(): it belongs to a session that is still
    // running, and a configuration reload is not a reason to throw away what
    // the user is in the middle of doing.
    struct AdjustOptions {
        OverlayMode mode = OverlayMode::Cover;
        MatchScope scope = MatchScope::Window;
        bool canToggleScope = true;
        bool hasRole = false;
        bool hasExistingRule = false;
    };
    struct AdjustBarCache {
        KWin::EffectWindow *window = nullptr;
        AdjustBarLayout layout;
        AdjustBarState state;
        bool hasLayout = false;
    };

    QHash<KWin::EffectWindow *, PanelGeometry> m_pending;
    QSet<KWin::EffectWindow *> m_adjusting;
    QHash<KWin::EffectWindow *, AdjustOptions> m_adjustOptions;
    AdjustBarCache m_adjustBar;

    KWin::EffectWindow *m_hoverWindow = nullptr;
    Action m_hovered = Action::None;
    bool m_insidePanel = false;
    bool m_nearLights = false;
};

} // namespace KOS
