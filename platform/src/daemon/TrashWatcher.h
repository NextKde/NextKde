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

// Reports when the trash gets its first item or loses its last one, whichever
// program did it.
class TrashWatcher final : public QObject {
    Q_OBJECT

public:
    explicit TrashWatcher(const QString &root, QObject *parent = nullptr);

signals:
    void hasItemsChanged(bool hasItems);

private:
    void check();
    void watch();

    const QString m_root;
    QFileSystemWatcher m_watcher;
    QTimer m_checkTimer;
    bool m_hasItems = false;
};

} // namespace KosPlatform
