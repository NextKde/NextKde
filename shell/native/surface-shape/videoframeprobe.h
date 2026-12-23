#pragma once
#include <QElapsedTimer>
#include <QMutex>
#include <QMutexLocker>
#include <QObject>
#include <QPointer>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSGRendererInterface>
#include <QVariantMap>
#include <QVector>
#include <algorithm>
#include <memory>
// Diagnostic only: no frame callbacks are connected until start().
// The render-thread callback captures shared state, never a GUI object.
class VideoFrameProbe : public QObject {
  Q_OBJECT
  Q_PROPERTY(QQuickItem *item READ item WRITE setItem NOTIFY itemChanged)
  struct Samples {
    QMutex mutex;
    QElapsedTimer clock;
    bool enabled = false;
    qint64 last = 0;
    QVector<double> intervals;
    Samples() { clock.start(); }
  };
  std::shared_ptr<Samples> m_samples = std::make_shared<Samples>();
  QPointer<QQuickItem> m_item;
  QPointer<QQuickWindow> m_window;
  QMetaObject::Connection m_itemConnection, m_swapConnection;
  void bindWindow(QQuickWindow *window) {
    QObject::disconnect(m_swapConnection);
    m_window = window;
    {
      QMutexLocker guard(&m_samples->mutex);
      if (!window || !m_samples->enabled)
        return;
    }
    const auto data = m_samples;
    m_swapConnection = connect(
        window, &QQuickWindow::frameSwapped, window,
        [data]() {
          QMutexLocker guard(&data->mutex);
          if (!data->enabled)
            return;
          const auto now = data->clock.nsecsElapsed();
          if (data->last && data->intervals.size() < 1800)
            data->intervals.append(double(now - data->last) / 1000000.);
          data->last = now;
        },
        Qt::DirectConnection);
  }

public:
  explicit VideoFrameProbe(QObject *parent = nullptr) : QObject(parent) {}
  ~VideoFrameProbe() override { QObject::disconnect(m_swapConnection); }
  QQuickItem *item() const { return m_item; }
  void setItem(QQuickItem *item) {
    if (m_item == item)
      return;
    QObject::disconnect(m_itemConnection);
    m_item = item;
    if (item)
      m_itemConnection = connect(item, &QQuickItem::windowChanged, this,
                                 &VideoFrameProbe::bindWindow);
    bindWindow(item ? item->window() : nullptr);
    emit itemChanged();
  }
  Q_INVOKABLE void start() {
    {
      QMutexLocker guard(&m_samples->mutex);
      m_samples->intervals.clear();
      m_samples->last = 0;
      m_samples->enabled = true;
    }
    // Quickshell can replace its staging window after QML construction.
    bindWindow(m_item ? m_item->window() : nullptr);
  }
  Q_INVOKABLE QVariantMap finish() {
    QObject::disconnect(m_swapConnection);
    QMutexLocker guard(&m_samples->mutex);
    m_samples->enabled = false;
    auto samples = m_samples->intervals;
    std::sort(samples.begin(), samples.end());
    double total = 0;
    int slow = 0;
    for (double value : samples) {
      total += value;
      if (value > 35)
        ++slow;
    }
    QString api = "unknown";
    if (m_window) {
      auto type = m_window->rendererInterface()->graphicsApi();
      api = type == QSGRendererInterface::OpenGL   ? "OpenGL"
            : type == QSGRendererInterface::Vulkan ? "Vulkan"
                                                   : QString::number(type);
    }
    return {{"count", samples.size()},
            {"fps", total > 0 ? samples.size() * 1000. / total : 0},
            {"p50ms", samples.isEmpty() ? 0 : samples[samples.size() / 2]},
            {"p95ms", samples.isEmpty()
                          ? 0
                          : samples[qMin(samples.size() - 1,
                                         qsizetype(samples.size() * .95))]},
            {"maxms", samples.isEmpty() ? 0 : samples.last()},
            {"over35ms", slow},
            {"renderApi", api},
            {"hasWindow", bool(m_window)},
            {"exposed", m_window ? m_window->isExposed() : false},
            {"visible", m_window ? m_window->isVisible() : false},
            {"itemVisible", m_item ? m_item->isVisible() : false}};
  }
signals:
  void itemChanged();
};
