#pragma once

#include <QMap>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QTimer>
#include <cstdint>

class KSystemClipboard;
class QMimeData;
class QSocketNotifier;
struct wl_registry;
struct ext_data_control_device_v1;
struct ext_data_control_offer_v1;

namespace KosPlatform {

// Capture the regular Wayland selection while the owner is still serving it.
// Only completed copies live in memory, never in the clipboard history store.
class ClipboardKeeper final : public QObject
{
public:
    explicit ClipboardKeeper(QObject *parent);
    ~ClipboardKeeper() override;

    void clear();
    const QMimeData *restoredData() const;

private:
    void bindDevice(wl_registry *registry, uint32_t name);
    void selectionChanged(ext_data_control_offer_v1 *offer);
    void readFormat(ext_data_control_offer_v1 *offer, const QString &format);
    void forget();
    void restore();

    wl_registry *m_registry = nullptr;
    ext_data_control_device_v1 *m_device = nullptr;
    KSystemClipboard *m_clipboard;
    QPointer<QMimeData> m_restored;
    QStringList m_formats;
    QMap<QString, QByteArray> m_data;
    QList<QSocketNotifier *> m_readers;
    qsizetype m_bytes = 0;
    bool m_empty = false;
    QTimer m_readTimeout;
    QTimer m_restoreTimer;
};

} // namespace KosPlatform
