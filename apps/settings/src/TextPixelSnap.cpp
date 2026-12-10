#include "TextPixelSnap.h"

#include <QEvent>
#include <QHash>
#include <QPointer>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQmlListReference>
#include <QQuickItem>

#include <cmath>

namespace Kos::App {
namespace {

const QString &snapObjectName()
{
    static const QString name = QStringLiteral("kosDevicePixelSnap");
    return name;
}

bool isRasterText(const QQuickItem *item)
{
    for (const QMetaObject *meta = item->metaObject(); meta; meta = meta->superClass()) {
        const char *name = meta->className();
        if (qstrcmp(name, "QQuickText") == 0 || qstrcmp(name, "QQuickTextInput") == 0
            || qstrcmp(name, "QQuickTextEdit") == 0)
            return true;
    }
    return false;
}

// Identity scale and no rotation. Translation, including one we already
// applied, does not change the axis.
bool deviceAxisAligned(const QQuickItem *item)
{
    const QPointF origin = item->mapToScene(QPointF(0, 0));
    const QPointF xAxis = item->mapToScene(QPointF(1, 0)) - origin;
    const QPointF yAxis = item->mapToScene(QPointF(0, 1)) - origin;
    return qAbs(xAxis.x() - 1.0) < 0.001 && qAbs(xAxis.y()) < 0.001
        && qAbs(yAxis.y() - 1.0) < 0.001 && qAbs(yAxis.x()) < 0.001;
}

QQmlComponent *snapComponent(QQmlEngine *engine)
{
    static QHash<QQmlEngine *, QPointer<QQmlComponent>> components;
    QPointer<QQmlComponent> &slot = components[engine];
    if (slot)
        return slot;
    auto *created = new QQmlComponent(engine, engine);
    created->setData("import QtQuick\nTranslate {}\n", QUrl());
    QObject::connect(engine, &QObject::destroyed, [engine] { components.remove(engine); });
    slot = created;
    return created;
}

QObject *snapFor(const QQuickItem *item)
{
    return item->findChild<QObject *>(snapObjectName(), Qt::FindDirectChildrenOnly);
}

void resetSnap(QObject *snap)
{
    if (!snap)
        return;
    if (qAbs(snap->property("x").toDouble()) > 1e-4)
        snap->setProperty("x", 0.0);
    if (qAbs(snap->property("y").toDouble()) > 1e-4)
        snap->setProperty("y", 0.0);
}

QObject *ensureSnap(QQuickItem *item)
{
    if (QObject *existing = snapFor(item))
        return existing;

    QQmlEngine *engine = qmlEngine(item);
    if (!engine)
        return nullptr;
    QQmlComponent *component = snapComponent(engine);
    if (!component->isReady())
        return nullptr;
    QObject *created = component->create();
    if (!created)
        return nullptr;
    created->setObjectName(snapObjectName());
    created->setParent(item);
    QQmlListReference transforms(item, "transform");
    if (!transforms.isValid() || !transforms.append(created)) {
        delete created;
        return nullptr;
    }
    return created;
}

void snapOne(QQuickItem *item, qreal dpr)
{
    QObject *existing = snapFor(item);
    if (!deviceAxisAligned(item)) {
        // Scaled or rotated text does not use native glyphs, so a leftover
        // device-grid translation would only perturb its layout.
        resetSnap(existing);
        return;
    }
    // mapToScene includes the correction already applied. Remove it before
    // rounding, or each later move stacks another half pixel of error.
    const QPointF applied = existing
        ? QPointF(existing->property("x").toDouble(), existing->property("y").toDouble())
        : QPointF();
    const QPointF layout = item->mapToScene(QPointF(0, 0)) - applied;
    const QPointF correction((std::round(layout.x() * dpr) / dpr) - layout.x(),
        (std::round(layout.y() * dpr) / dpr) - layout.y());
    const bool aligned = qAbs(correction.x()) * dpr < 0.02 && qAbs(correction.y()) * dpr < 0.02;
    if (aligned) {
        resetSnap(existing);
        return;
    }
    QObject *snap = existing ? existing : ensureSnap(item);
    if (!snap)
        return;
    if (qAbs(snap->property("x").toDouble() - correction.x()) > 1e-4)
        snap->setProperty("x", correction.x());
    if (qAbs(snap->property("y").toDouble() - correction.y()) > 1e-4)
        snap->setProperty("y", correction.y());
}

void snapTree(QQuickItem *item, qreal dpr)
{
    if (isRasterText(item))
        snapOne(item, dpr);
    const auto children = item->childItems();
    for (QQuickItem *child : children)
        snapTree(child, dpr);
}

class TextPixelSnapFilter : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;

    void watch(QQuickWindow *window)
    {
        if (!window || window->property("kosTextPixelSnap").toBool())
            return;
        window->setProperty("kosTextPixelSnap", true);
        // GUI-thread signal after polish and before scene-graph sync, so this
        // frame samples the corrected position instead of flashing one soft
        // frame first.
        QObject::connect(window, &QQuickWindow::afterAnimating, window, [window] {
            snapTextToDevicePixels(window);
        });
        snapTextToDevicePixels(window);
    }

protected:
    bool eventFilter(QObject *watched, QEvent *event) override
    {
        if (event->type() == QEvent::Show || event->type() == QEvent::Expose) {
            if (auto *window = qobject_cast<QQuickWindow *>(watched))
                watch(window);
        }
        return QObject::eventFilter(watched, event);
    }
};

} // namespace

void snapTextToDevicePixels(QQuickWindow *window)
{
    if (!window || !window->contentItem())
        return;
    const qreal dpr = window->effectiveDevicePixelRatio();
    if (!(dpr > 0))
        return;
    snapTree(window->contentItem(), dpr);
}

void installTextPixelSnap(QGuiApplication &application)
{
    auto *filter = new TextPixelSnapFilter(&application);
    application.installEventFilter(filter);
    const auto windows = QGuiApplication::allWindows();
    for (QWindow *window : windows) {
        if (auto *quick = qobject_cast<QQuickWindow *>(window))
            filter->watch(quick);
    }
}

} // namespace Kos::App

#include "TextPixelSnap.moc"
