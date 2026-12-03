#pragma once

#include <QJsonObject>
#include <QObject>
#include <QString>

namespace KosPlatform {

// Forwards the KWin bridge's maximized-window palette to the Shell.
//
// The sampler lives in the compositor (kos_bridge) because only the paint path
// can read a window's own pixels. It publishes org.kos.TitlebarBlend on the
// session bus; this bridge keeps the last snapshot and re-broadcasts it to
// every Shell socket, so QML never needs a D-Bus client of its own (Quickshell
// has none) and no consumer polls at frame rate.
class TitlebarBlendBridge final : public QObject {
    Q_OBJECT
public:
    explicit TitlebarBlendBridge(QObject *parent = nullptr);

    // Last snapshot received from the compositor. Unavailable until the first
    // maximized window reports a palette.
    QJsonObject cached() const { return m_snapshot; }

    // Asks the compositor for the current snapshot. Cheap: the sampler answers
    // from its cache and the reply arrives on the event loop.
    void refresh();

signals:
    void snapshotChanged(const QJsonObject &snapshot);

private slots:
    void onPaletteChanged(const QString &snapshot);

private:
    void accept(const QString &raw);
    QJsonObject m_snapshot;
    QString m_raw;
    bool m_pending = false;
};

} // namespace KosPlatform
