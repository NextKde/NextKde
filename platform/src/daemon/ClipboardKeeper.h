#pragma once

#include <QByteArray>
#include <QList>
#include <QObject>
#include <QPair>
#include <QPointer>
#include <QProcess>
#include <QString>
#include <QStringList>
#include <QTimer>

class KSystemClipboard;

namespace KosPlatform {

// A Wayland selection lives in the application that made it and is gone when
// that application closes. Plasma's Klipper offers the last copy again; it runs
// inside the system tray, which the KOS desktop does not load, so this does it.
//
// The copy stays in memory only. It is offered again only while the clipboard
// is empty, never over a selection that another application holds.
class ClipboardKeeper : public QObject
{
    Q_OBJECT

public:
    explicit ClipboardKeeper(const QString &wlPaste, QObject *parent = nullptr);

    // Empties the clipboard and forgets the kept copy.
    void clear();

private:
    void selectionChanged();
    void readNextFormat();
    void forget();
    void restore();

    KSystemClipboard *m_clipboard;
    const QString m_wlPaste;
    QList<QPair<QString, QByteArray>> m_kept;
    QStringList m_unread;
    QPointer<QProcess> m_reader;
    QTimer m_restoreTimer;
};

} // namespace KosPlatform
