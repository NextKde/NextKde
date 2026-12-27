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
    m_retryTimer.setSingleShot(true);
    m_retryTimer.setInterval(1000);
    connect(&m_retryTimer, &QTimer::timeout, this, [this] {
        m_retryTimer.setInterval(qMin(30000, 2 * m_retryTimer.interval()));
        check();
    });
    watch();
    m_hasItems = trashHasItems(m_root);
}

void TrashWatcher::watch()
{
    const QString files = m_root + QStringLiteral("/files");
    const QString dataHome = QFileInfo(m_root).absolutePath();
    const auto closestAncestor = [](QString path) {
        while (!QFileInfo(path).isDir() && !QDir(path).isRoot())
            path = QFileInfo(path).absolutePath();
        return path;
    };
    const QString ancestor = closestAncestor(dataHome);

    // A rename can leave inotify attached to the old inode at the same path.
    auto *next = new QFileSystemWatcher(this);
    connect(next, &QFileSystemWatcher::directoryChanged, this, [this, files](const QString &path) {
        if (path != files || !m_watcher->directories().contains(files))
            m_rewatch = true;
        if (!m_checkTimer.isActive())
            m_checkTimer.start();
    });
    // Install parents first so creation during registration cannot be missed.
    if (!next->addPath(ancestor)
        || (ancestor != dataHome && closestAncestor(dataHome) != ancestor)
        || (isPlainDirectory(m_root) && !next->addPath(m_root))
        || (isPlainDirectory(files) && !next->addPath(files))) {
        delete next;
        if (!m_retryTimer.isActive())
            m_retryTimer.start();
        return;
    }
    delete m_watcher;
    m_watcher = next;
    m_rewatch = false;
    m_retryTimer.stop();
    m_retryTimer.setInterval(1000);
}

void TrashWatcher::check()
{
    if (m_rewatch)
        watch();
    refresh();
}

bool TrashWatcher::refresh()
{
    if (m_root.isEmpty())
        return false;
    const bool hasItems = trashHasItems(m_root);
    if (hasItems != m_hasItems) {
        m_hasItems = hasItems;
        emit hasItemsChanged(hasItems);
    }
    return hasItems;
}

} // namespace KosPlatform
