#include "TrashWatcher.h"

#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QStandardPaths>

namespace KosPlatform {

namespace {

constexpr int kCheckDelayMs = 200;

bool isPlainDirectory(const QString &path)
{
    const QFileInfo info(path);
    return info.isDir() && !info.isSymLink();
}

} // namespace

QString freedesktopTrashRoot()
{
    QString dataHome = qEnvironmentVariable("XDG_DATA_HOME");
    if (dataHome.isEmpty())
        dataHome = QDir(QStandardPaths::writableLocation(QStandardPaths::HomeLocation))
            .filePath(QStringLiteral(".local/share"));
    const QFileInfo info(dataHome);
    if (!info.isAbsolute())
        return {};
    return QDir(info.absoluteFilePath()).filePath(QStringLiteral("Trash"));
}

bool trashHasItems(const QString &root)
{
    const QString files = root + QStringLiteral("/files");
    return isPlainDirectory(files)
        && QDirIterator(files, QDir::NoDotAndDotDot | QDir::AllEntries
                                   | QDir::Hidden | QDir::System).hasNext();
}

TrashWatcher::TrashWatcher(const QString &root, QObject *parent)
    : QObject(parent), m_root(root)
{
    if (m_root.isEmpty())
        return;
    // One check for a burst of changes. The timer is not restarted while it
    // runs, so a long deletion cannot hold the check back.
    m_checkTimer.setSingleShot(true);
    m_checkTimer.setInterval(kCheckDelayMs);
    connect(&m_checkTimer, &QTimer::timeout, this, &TrashWatcher::check);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] {
        if (!m_checkTimer.isActive())
            m_checkTimer.start();
    });
    watch();
    m_hasItems = trashHasItems(m_root);
}

// Follow Trash/files. While it does not exist, follow the closest directory
// that does, so its creation is seen.
void TrashWatcher::watch()
{
    QString target = m_root + QStringLiteral("/files");
    if (!isPlainDirectory(target))
        target = isPlainDirectory(m_root) ? m_root : QFileInfo(m_root).absolutePath();
    const QStringList watched = m_watcher.directories();
    if (watched == QStringList{target})
        return;
    if (!watched.isEmpty())
        m_watcher.removePaths(watched);
    if (!QFileInfo(target).isDir() || !m_watcher.addPath(target))
        return;
    // The next directory can appear before the watch on its parent is in
    // place. Look again once instead of waiting for an unrelated change.
    m_checkTimer.start();
}

void TrashWatcher::check()
{
    watch();
    const bool hasItems = trashHasItems(m_root);
    if (hasItems == m_hasItems)
        return;
    m_hasItems = hasItems;
    emit hasItemsChanged(hasItems);
}

} // namespace KosPlatform
