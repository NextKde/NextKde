#pragma once

#include <QFileSystemWatcher>
#include <QObject>
#include <QString>
#include <QTimer>

namespace KosPlatform {

// The home trash of the freedesktop.org specification, or an empty string when
// XDG_DATA_HOME is not an absolute path.
QString freedesktopTrashRoot();
bool trashHasItems(const QString &root);
// Deletes everything in the trash that can be deleted. False if something is
// left. Can take long: do not call it on the event loop.
bool emptyTrash(const QString &root);

// Reports when the trash gets its first item or loses its last one, whichever
// program did it.
class TrashWatcher final : public QObject {
    Q_OBJECT

public:
    explicit TrashWatcher(const QString &root, QObject *parent = nullptr);
    bool refresh();

signals:
    void hasItemsChanged(bool hasItems);

private:
    void check();
    void watch();

    const QString m_root;
    QFileSystemWatcher *m_watcher = nullptr;
    QTimer m_checkTimer;
    QTimer m_retryTimer;
    bool m_rewatch = true;
    bool m_hasItems = false;
};

} // namespace KosPlatform
