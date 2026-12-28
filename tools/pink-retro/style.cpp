#include <QApplication>
#include <QProxyStyle>
#include <QStylePlugin>
#include <QMainWindow>
#include <QDockWidget>
#include <QPainter>
#include <QEvent>
#include <QWindow>
#include <KWindowEffects>

// Only the main window owns the translucent backing. Leave delegate
// palettes, icon painting, text, selection and dialogs to Breeze.
class PinkStyle final : public QProxyStyle
{
public:
    PinkStyle() : QProxyStyle("Breeze") {
        // Request an alpha buffer before Dolphin creates its Wayland surface.
        // QWidget polish is too late on Fedora (opaque RGB backing store).
        qApp->installEventFilter(this);
    }

    void polish(QWidget *w) override
    {
        QProxyStyle::polish(w);
        if (w->parentWidget() && w->parentWidget()->inherits("KItemListContainerViewport"))
            w->setAutoFillBackground(false);
    }

    bool eventFilter(QObject *obj, QEvent *e) override
    {
        auto *w = qobject_cast<QMainWindow *>(obj);
        if (w && w->inherits("DolphinMainWindow")) {
            if (!w->testAttribute(Qt::WA_TranslucentBackground)) {
                w->setAttribute(Qt::WA_TranslucentBackground);
            }
            if (e->type() == QEvent::Show) {
                KWindowEffects::enableBlurBehind(w->windowHandle());
            } else if (e->type() == QEvent::Paint) {
                QPainter painter(w);
                painter.setCompositionMode(QPainter::CompositionMode_Source);
                auto fill = [&](const QRect &rect, QColor tint, int alpha) {
                    tint.setAlpha(alpha);
                    painter.fillRect(rect, tint);
                };
                const auto surface = w->palette().color(QPalette::Window);
                fill(w->rect(), surface, 160);
                if (auto *center = w->centralWidget())
                    fill(center->geometry(), w->palette().color(QPalette::Base), 175);
                for (auto *panel : w->findChildren<QDockWidget *>(Qt::FindDirectChildrenOnly)) {
                    if (panel->isVisible() && !panel->isFloating())
                        fill(panel->geometry(), surface, 130);
                }
            }
        }
        return QProxyStyle::eventFilter(obj, e);
    }
};

class PinkPlugin final : public QStylePlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID "org.qt-project.Qt.QStyleFactoryInterface" FILE "pink.json")
public:
    QStyle *create(const QString &key) override
    {
        if (key.compare("pinkglass", Qt::CaseInsensitive) != 0)
            return nullptr;
        return new PinkStyle;
    }
};
#include "style.moc"
