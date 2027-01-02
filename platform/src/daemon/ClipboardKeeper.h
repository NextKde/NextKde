#pragma once

#include <QMap>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <cstdint>
#include <memory>

class QMimeData;
class QSocketNotifier;
struct wl_registry;
struct ext_data_control_manager_v1;
struct ext_data_control_source_v1;
struct ext_data_control_device_v1;
struct ext_data_control_offer_v1;

namespace KosPlatform {

// Capture the regular Wayland selection while the owner is still serving it.
// This in-memory copy is independent of the optional cliphist store.
class ClipboardKeeper final : public QObject
{
    Q_OBJECT
public:
    explicit ClipboardKeeper(QObject *parent);
    ~ClipboardKeeper() override;

    void clear();
    const QMimeData *fileData() const;
    bool tracksSelection() const { return m_device != nullptr; }
    bool readingFiles() const { return m_readingFiles; }

signals:
    void fileReadFinished();

private:
    void bindDevice(wl_registry *registry, uint32_t name);
    void selectionChanged(ext_data_control_offer_v1 *offer);
    void readFormat(ext_data_control_offer_v1 *offer, const QString &format);
    void releaseSource();
    void forget();
    void restore();

    wl_registry *m_registry = nullptr;
    ext_data_control_device_v1 *m_device = nullptr;
    ext_data_control_manager_v1 *m_manager = nullptr;
    ext_data_control_source_v1 *m_source = nullptr;
    std::unique_ptr<QMimeData> m_restored;
    QStringList m_formats;
    QMap<QString, QByteArray> m_data;
    QList<QSocketNotifier *> m_readers;
    qsizetype m_bytes = 0;
    bool m_empty = false;
    bool m_readingFiles = false;
    std::unique_ptr<QMimeData> m_files;
    QTimer m_readTimeout;
    QTimer m_restoreTimer;
};

} // namespace KosPlatform
