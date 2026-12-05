#include "filechangewatcher.h"

#include <QFileInfo>

FileChangeWatcher::FileChangeWatcher(QObject *parent)
    : QObject(parent)
{
    const auto handleChange = [this](const QString &) {
        refreshWatches();
        emit changed();
    };
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, handleChange);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, handleChange);
}

void FileChangeWatcher::setPath(const QString &path)
{
    if (m_path == path)
        return;

    const auto watchedPaths = m_watcher.files() + m_watcher.directories();
    if (!watchedPaths.isEmpty())
        m_watcher.removePaths(watchedPaths);

    m_path = path;
    refreshWatches();
    emit pathChanged();
}

void FileChangeWatcher::refreshWatches()
{
    if (m_path.isEmpty())
        return;

    const QFileInfo info(m_path);
    const QString parentDir = info.absolutePath();
    // Watch the directory first so it can report a replacement even if the
    // file does not exist when we try to (re)attach its watch.
    if (!m_watcher.directories().contains(parentDir))
        m_watcher.addPath(parentDir);
    if (!m_watcher.files().contains(m_path) && info.isFile())
        m_watcher.addPath(m_path);
}
