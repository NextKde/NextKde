#pragma once

#include <QFileSystemWatcher>
#include <QObject>
#include <QString>

// Keep watching a path across atomic replacement and deletion/recreation.
class FileChangeWatcher : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString path READ path WRITE setPath NOTIFY pathChanged)

public:
    explicit FileChangeWatcher(QObject *parent = nullptr);
    QString path() const { return m_path; }
    void setPath(const QString &path);

signals:
    void pathChanged();
    void changed();

private:
    void refreshWatches();

    QString m_path;
    QFileSystemWatcher m_watcher;
};
