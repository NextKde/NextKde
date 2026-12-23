#include "FileSearch.h"

#include <KFuzzyMatcher>
#include <KRecentDocument>
#include <QBitArray>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QMimeDatabase>
#include <QRegularExpression>
#include <QSet>
#include <QSocketNotifier>
#include <QStandardPaths>
#include <QTimer>
#include <algorithm>
#include <cerrno>
#include <dirent.h>
#include <fcntl.h>
#include <limits>
#include <linux/openat2.h>
#include <queue>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <utility>

namespace KosPlatform {
namespace {

constexpr int maxEntries = 300000;
constexpr int maxDirectories = 30000;
constexpr int maxDepth = 48;

QString folded(const QString &s)
{
    return s.normalized(QString::NormalizationForm_C).toCaseFolded();
}

bool excluded(const QString &name, bool directory)
{
    if (name.startsWith('.') || name.endsWith('~') || name.startsWith("~$"))
        return true;
    if (!directory)
        return name.endsWith(".part") || name.endsWith(".crdownload");
    static const QSet<QString> skip{
        "node_modules", "build", "dist", "target", "__pycache__", "venv", "vendor",
        "out", "cache", "CMakeFiles", "site-packages", "__MACOSX"
    };
    return skip.contains(name) || name.startsWith("cmake-build-");
}

// A necessary (never sufficient) condition for both substring and KDE
// subsequence matches. One word fits in Entry's existing alignment padding.
// Collisions only cause an extra exact check, never a false result.
quint32 characterMask(QStringView text)
{
    quint32 mask = 0;
    for (QChar c : text)
        mask |= 1u << (c.unicode() & 31);
    return mask;
}

struct Entry {
    QString name;
    QString key;
    qint64 bytes;
    qint64 modified;
    bool directory;
    quint32 mask = characterMask(key);
};

// The shared path is stored once per directory, never repeated for its files.
struct Directory {
    QString prefix;
    QString key;
    QList<Entry> files;
    QSet<QString> children;
    int depth;
    int watch;
    ino_t inode;
    qint64 modified = 0;
    quint32 mask = characterMask(key);
};

struct Query {
    QStringList terms;
    QList<qsizetype> slashes;
    QList<quint32> masks;
    quint32 required = 0;
    QString phrase;
    QString extension;
    QString parent;
    int kind = -1; // 0 = regular file, 1 = directory
    qint64 minBytes = 0;
    qint64 maxBytes = std::numeric_limits<qint64>::max();
    qint64 since = std::numeric_limits<qint64>::min();
    qint64 until = std::numeric_limits<qint64>::max();
    bool sizeFilter = false;
    bool plain = false;
    bool allowFuzzy = false;

    explicit Query(const QString &raw)
    {
        static const QRegularExpression sizeExpr(
            R"(^size:([<>]=?|=)?([0-9]{1,10}(?:\.[0-9]+)?)([kmgt]?)(?:i?b)?$)");
        static const QRegularExpression ageExpr(R"(^(?:modified|mtime):([0-9]{1,4})d$)");
        static const QRegularExpression words(R"((?:[^\s"]|"[^"]*")+)");
        auto it = words.globalMatch(folded(raw));
        while (it.hasNext()) {
            auto word = it.next().captured().remove('"');
            if (word.isEmpty())
                continue;
            if (word.startsWith("~/"))
                word.replace(0, 1, folded(QDir::homePath()));
            if (word == "type:folder" || word == "type:dir" || word == "类型:文件夹") {
                kind = 1;
            } else if (word == "type:file" || word == "类型:文件") {
                kind = 0;
            } else if (word.startsWith("ext:") || word.startsWith("type:")) {
                extension = word.section(':', 1);
                if (!extension.startsWith('.'))
                    extension.prepend('.');
            } else if (word.startsWith("path:")) {
                parent = word.mid(5);
                if (parent.startsWith("~/"))
                    parent.replace(0, 1, folded(QDir::homePath()));
            } else if (auto m = sizeExpr.match(word); m.hasMatch()) {
                const auto op = m.captured(1);
                const int power = QStringLiteral("kmgt").indexOf(m.captured(3)) + 1;
                const double factor = m.captured(3).isEmpty() ? 1. : double(1LL << (10 * power));
                const auto bytes = qint64(std::min(m.captured(2).toDouble() * factor, 9.0e18));
                sizeFilter = true;
                if (!op.startsWith('<'))
                    minBytes = std::max(minBytes, bytes + (op == ">"));
                if (!op.startsWith('>'))
                    maxBytes = std::min(maxBytes, bytes - (op == "<"));
            } else if (auto m = ageExpr.match(word); m.hasMatch()) {
                since = QDateTime::currentSecsSinceEpoch() - m.captured(1).toLongLong() * 86400;
            } else if (word.startsWith("modified:") || word.startsWith("mtime:")) {
                const auto date = word.section(':', 1);
                const auto day = date == "today" ? QDate::currentDate() : QDate::fromString(date, Qt::ISODate);
                if (day.isValid()) {
                    since = day.startOfDay().toSecsSinceEpoch();
                    until = day.addDays(1).startOfDay().toSecsSinceEpoch();
                } else {
                    terms.append(word);
                }
            } else {
                terms.append(word);
            }
        }
        phrase = terms.join(' ');
        for (const auto &term : std::as_const(terms)) {
            slashes.append(term.lastIndexOf('/'));
            masks.append(characterMask(term));
            required |= masks.constLast();
        }
        plain = terms.size() == 1 && slashes.constFirst() < 0;
        allowFuzzy = plain && phrase.size() >= 3 && phrase.size() <= 40 && !phrase.contains('.');
    }

    bool accepts(const Entry &e) const
    {
        return (kind < 0 || e.directory == kind)
            && (extension.isEmpty() || (!e.directory && e.key.endsWith(extension)))
            && (!sizeFilter || (!e.directory && e.bytes >= minBytes && e.bytes <= maxBytes))
            && e.modified >= since && e.modified < until;
    }

    // Matches across a slash use the directory suffix and basename prefix.
    // Avoid allocating a full path for every item while typing.
    int match(const Entry &e, const QString &prefix, const QBitArray &parentHits, bool fuzzy) const
    {
        if (terms.isEmpty())
            return 500;
        const auto &name = e.key;
        if (name == phrase)
            return 900;
        if (!e.directory && name.startsWith(phrase) && name.lastIndexOf('.') == phrase.size())
            return 800;
        // The overwhelmingly common case has just one plain token. Do
        // not search its text for path separators for every single file.
        if (plain) {
            const auto pos = name.indexOf(phrase);
            if (pos >= 0)
                return pos == 0 ? 700 : name.at(pos - 1).isLetterOrNumber() ? 500 : 600;
            if (parentHits.testBit(0))
                return 300;
            // KDE's sequential matcher is deliberately restricted to
            // basenames. Fuzzy paths drown out short exact queries.
            if (fuzzy && allowFuzzy && name.size() < 256 && name.size() >= phrase.size()
                && KFuzzyMatcher::matchSimple(phrase, name)) {
                const auto hit = KFuzzyMatcher::match(phrase, name);
                if (hit.matched)
                    return 100 + std::clamp(hit.score / 5, 0, 24);
            }
            return 0;
        }
        int tier = 900;
        bool anyName = false;
        for (int i = 0; i < terms.size(); ++i) {
            const auto &term = terms.at(i);
            const auto slash = slashes.at(i);
            if (slash >= 0) {
                const QStringView part(term);
                if (prefix.endsWith(part.first(slash + 1)) && name.startsWith(part.sliced(slash + 1))) {
                    anyName = true;
                    tier = std::min(tier, name == part.sliced(slash + 1) ? 900 : 700);
                } else if (parentHits.testBit(i)) {
                    tier = 300;
                } else {
                    return 0;
                }
                continue;
            }
            const auto pos = name.indexOf(term);
            if (pos >= 0) {
                anyName = true;
                tier = std::min(tier, !pos ? 700 : name.at(pos - 1).isLetterOrNumber() ? 500 : 600);
            } else if (parentHits.testBit(i)) {
                tier = 300;
            } else {
                return 0;
            }
        }
        if (tier == 300 && anyName)
            return 400;
        return tier;
    }
};

struct Hit {
    const Entry *entry;
    const Directory *dir;
    int score;
    bool operator<(const Hit &other) const
    {
        // Best first, with stable ties even under QHash randomisation.
        if (score != other.score)
            return score > other.score;
        if (entry->modified != other.entry->modified)
            return entry->modified > other.entry->modified;
        if (entry->name != other.entry->name)
            return entry->name < other.entry->name;
        return dir->prefix < other.dir->prefix;
    }
};

} // namespace

QStringList FileSearch::standardRoots()
{
    QStringList roots;
    for (const auto type : {QStandardPaths::DesktopLocation, QStandardPaths::DocumentsLocation,
                            QStandardPaths::DownloadLocation, QStandardPaths::PicturesLocation,
                            QStandardPaths::MusicLocation, QStandardPaths::MoviesLocation})
        roots.append(QStandardPaths::writableLocation(type));
    roots.removeAll(QString());
    roots.removeAll(QDir::homePath());
    roots.removeDuplicates();
    return roots;
}

class FileSearch::Index final : public QObject {
public:
    explicit Index(const QStringList &roots) : m_requestedRoots(roots) {}
    ~Index() override
    {
        delete m_notifier;
        if (m_fd >= 0)
            close(m_fd);
        for (int fd : std::as_const(m_rootFds))
            close(fd);
    }

    std::function<void()> notify;

    void setRoots(QStringList roots)
    {
        // Stop observing the previous scope immediately, even if the user
        // never opens search again after disabling it in Settings.
        clearIndex();
        for (int fd : std::as_const(m_rootFds))
            close(fd);
        m_rootFds.clear();
        m_roots.clear();
        m_skippedRoots = {};
        m_requestedRoots = std::move(roots);
        m_started = false;
        notify();
    }

    QJsonObject search(const QString &text, int limit)
    {
        refreshRoots();
        if (!m_started || ((m_missedWatch || m_limited) && m_lastScan.hasExpired(30000)))
            rebuild();
        // A root can be created or restored after login.
        for (const auto &root : std::as_const(m_roots)) {
            if (!m_dirs.contains(root))
                scan(root, 0);
        }
        refreshRecent();
        const Query query(text);
        const auto now = QDateTime::currentSecsSinceEpoch();
        std::priority_queue<Hit> hits;
        const auto depthBonus = [](int depth) { return std::max(0, 8 - depth * 2); };
        // The heap holds only the best N; broad queries never sort all files.
        QBitArray parentHits(query.terms.size());
        const auto consider = [&](const Directory &dir) {
            if (!query.parent.isEmpty() && !dir.key.contains(query.parent))
                return;
            quint32 need = query.required & ~dir.mask;
            for (qsizetype i = 0; i < query.terms.size(); ++i) {
                const auto &term = query.terms.at(i);
                // A query that matches the login name shouldn't return
                // every file under HOME. Explicit paths still work.
                const bool pathTerm = query.slashes.at(i) >= 0;
                const bool found = !(query.masks.at(i) & ~dir.mask)
                    && dir.key.indexOf(term, !pathTerm && dir.prefix.startsWith(m_home) ? m_homeKeyLength : 0) >= 0;
                parentHits.setBit(i, found);
                if (!found && !pathTerm)
                    need |= query.masks.at(i);
            }
            auto recent = m_recent.cend();
            bool checked = false;
            for (const auto &e : dir.files) {
                if ((need & ~e.mask) || !query.accepts(e))
                    continue;
                const int base = query.match(e, dir.key, parentHits,
                    int(hits.size()) < limit || hits.top().score < 300);
                if (!base)
                    continue;
                const auto age = std::max<qint64>(0, now - e.modified);
                const int freshness = age < 86400 ? 20 : age < 7 * 86400 ? 14
                    : age < 30 * 86400 ? 8 : age < 90 * 86400 ? 4 : 0;
                if (!checked) {
                    recent = m_recent.constFind(dir.prefix);
                    checked = true;
                }
                const int opened = recent != m_recent.cend() ? recent->value(e.name) : 0;
                const int brevity = std::max(0, 9 - int(e.name.size() / 4));
                const int score = base + opened + freshness + depthBonus(dir.depth) + brevity;
                const Hit hit{&e, &dir, score};
                if (int(hits.size()) == limit) {
                    if (!(hit < hits.top()))
                        continue;
                    hits.pop();
                }
                hits.push(hit);
            }
        };
        for (const Directory &dir : std::as_const(m_dirs)) {
            if (QThread::currentThread()->isInterruptionRequested())
                return {};
            consider(dir);
        }
        // XDG roots do not have an indexed parent. Let users navigate to
        // Documents itself as well as its children without scanning HOME.
        QList<Directory> roots;
        roots.reserve(m_roots.size());
        if (!query.terms.isEmpty() && query.kind != 0) {
            for (const auto &root : std::as_const(m_roots)) {
                const auto split = root.lastIndexOf('/') + 1;
                const auto prefix = root.left(split);
                if (!m_dirs.contains(root) || m_dirs.contains(root.left(split - 1)))
                    continue;
                const QString name = root.mid(split);
                roots.append(Directory{prefix, folded(prefix), {{name, folded(name), 0,
                    m_dirs.constFind(root)->modified, true}}, {}, 0, -1, 0});
                consider(roots.constLast());
            }
        }

        QJsonArray items;
        QMimeDatabase mime;
        while (!hits.empty()) {
            const auto hit = hits.top();
            hits.pop();
            const Entry &e = *hit.entry;
            const QString path = hit.dir->prefix + e.name;
            // Check only finalists. A stale query must not surface links or
            // objects outside our roots while an inotify batch is pending.
            const int fd = openLocal(path, O_PATH);
            if (fd < 0)
                continue;
            struct stat st{};
            const bool valid = fstat(fd, &st) == 0
                && (e.directory ? S_ISDIR(st.st_mode) : S_ISREG(st.st_mode));
            close(fd);
            if (!valid)
                continue;
            const QString icon = e.directory ? QStringLiteral("folder")
                : mime.mimeTypeForFile(e.name, QMimeDatabase::MatchExtension).iconName();
            items.prepend(QJsonObject{
                {"path", path}, {"name", e.name}, {"directory", e.directory},
                {"size", e.bytes}, {"modified", e.modified}, {"icon", icon},
                {"score", hit.score}
            });
        }
        auto result = status();
        result.insert("items", items);
        return result;
    }

    QJsonObject status() const
    {
        return {{"started", m_started}, {"enabled", !m_requestedRoots.isEmpty()},
                {"entries", m_entries}, {"limited", m_limited}, {"watching", !m_missedWatch},
                {"roots", QJsonArray::fromStringList(m_roots)}, {"skippedRoots", m_skippedRoots},
                {"unreadableDirectories", m_unreadable.size()},
                {"incomplete", m_limited || !m_skippedRoots.isEmpty() || !m_unreadable.isEmpty()}};
    }

private:
    void refreshRecent()
    {
        // Reuse the KDE/GTK recent-document list. Never log queries or add
        // paths to it. A separate history database would defeat opt-outs.
        if (m_lastRecent.isValid() && !m_lastRecent.hasExpired(2000))
            return;
        m_lastRecent.start();
        const QFileInfo xbel(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                             + "/recently-used.xbel");
        const auto stamp = xbel.lastModified();
        if (m_xbelStamp == stamp)
            return;
        m_xbelStamp = stamp;
        m_recent.clear();
        const auto urls = KRecentDocument::recentUrls();
        int rank = 0;
        for (auto it = urls.crbegin(); it != urls.crend() && rank < 200; ++it) {
            if (!it->isLocalFile())
                continue;
            const auto path = it->toLocalFile();
            const auto split = path.lastIndexOf('/') + 1;
            m_recent[path.left(split)].insert(path.mid(split), std::max(18, 42 - rank / 3));
            ++rank;
        }
    }

    // Each explicitly selected root may be on its own filesystem. Resolve a
    // root link once, then anchor all descendant lookups to that directory.
    // Links and nested mounts inside a root are still excluded.
    void refreshRoots()
    {
        QStringList roots;
        m_skippedRoots = {};
        const auto skip = [this](const QString &path, const QString &reason) {
            m_skippedRoots.append(QJsonObject{{"path", path}, {"reason", reason}});
        };
        for (const auto &requested : std::as_const(m_requestedRoots)) {
            const QFileInfo info(requested);
            const QString root = info.canonicalFilePath();
            if (!info.isAbsolute() || root == "/" || root == QDir::homePath() || root.contains("/.")) {
                skip(requested, "excluded");
                continue;
            }
            if (root.isEmpty()) {
                skip(requested, "unavailable");
                continue;
            }
            if (roots.contains(root))
                continue;
            struct open_how how{};
            how.flags = O_PATH | O_DIRECTORY | O_CLOEXEC;
            how.resolve = RESOLVE_NO_SYMLINKS;
            const int fd = syscall(SYS_openat2, AT_FDCWD, QFile::encodeName(root).constData(),
                                   &how, sizeof(how));
            if (fd < 0) {
                skip(requested, errno == ENOSYS ? "unsupported-kernel" : "unreadable");
                continue;
            }
            const int old = m_rootFds.value(root, -1);
            struct stat before{}, after{};
            const bool same = old >= 0 && fstat(old, &before) == 0 && fstat(fd, &after) == 0
                && before.st_dev == after.st_dev && before.st_ino == after.st_ino;
            if (same) {
                close(fd);
            } else {
                forget(root);
                if (old >= 0)
                    close(old);
                m_rootFds[root] = fd;
            }
            roots.append(root);
        }
        for (const auto &root : std::as_const(m_roots)) {
            if (!roots.contains(root)) {
                forget(root);
                const int fd = m_rootFds.take(root);
                close(fd);
            }
        }
        m_roots = roots;
    }

    int openLocal(const QString &path, int flags) const
    {
        QString root;
        for (const auto &candidate : m_roots) {
            if (candidate.size() > root.size()
                && (path == candidate || path.startsWith(candidate + '/')))
                root = candidate;
        }
        if (root.isEmpty())
            return -1;
        const auto relative = QFile::encodeName(path == root ? QStringLiteral(".")
                                                            : path.mid(root.size() + 1));
        struct open_how how{};
        how.flags = flags | O_CLOEXEC;
        how.resolve = RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS | RESOLVE_NO_XDEV;
        return syscall(SYS_openat2, m_rootFds.value(root, -1), relative.constData(), &how, sizeof(how));
    }

    bool reachableWithoutMountCrossing(const QString &path) const
    {
        const int fd = openLocal(path, O_PATH);
        if (fd < 0)
            return false;
        close(fd);
        return true;
    }

    void clearIndex()
    {
        delete m_notifier;
        m_notifier = nullptr;
        if (m_fd >= 0)
            close(m_fd);
        m_fd = -1;
        m_dirs.clear();
        m_watches.clear();
        m_dirty.clear();
        m_entries = 0;
        m_unreadable.clear();
        m_limited = false;
        m_missedWatch = false;
        m_overflow = false;
    }

    void rebuild()
    {
        clearIndex();
        m_started = true;
        m_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
        m_missedWatch = m_fd < 0;
        if (m_fd >= 0) {
            m_notifier = new QSocketNotifier(m_fd, QSocketNotifier::Read, this);
            connect(m_notifier, &QSocketNotifier::activated, this, [this] { drain(); });
        }
        for (const auto &path : std::as_const(m_roots)) {
            if (!m_dirs.contains(path))
                scan(path, 0);
        }
        m_lastScan.start();
    }

    void forget(const QString &path)
    {
        auto it = m_dirs.find(path);
        if (it == m_dirs.end())
            return;
        const Directory old = std::move(it.value());
        m_dirs.erase(it);
        m_entries -= old.files.size();
        if (old.watch >= 0 && m_watches.value(old.watch) == path) {
            m_watches.remove(old.watch);
            inotify_rm_watch(m_fd, old.watch);
        }
        for (const auto &child : old.children)
            forget(child);
    }

    void scan(const QString &path, int depth)
    {
        if (QThread::currentThread()->isInterruptionRequested())
            return;
        if (depth > maxDepth || (!m_dirs.contains(path)
            && (m_dirs.size() >= maxDirectories || m_entries >= maxEntries))) {
            m_limited = true;
            return;
        }
        const int fd = openLocal(path, O_DIRECTORY | O_RDONLY);
        struct stat here{};
        if (fd < 0 || fstat(fd, &here)) {
            if (errno != ENOENT && errno != ENOTDIR)
                m_unreadable.insert(path);
            else
                m_unreadable.remove(path);
            if (fd >= 0)
                close(fd);
            forget(path);
            return;
        }
        m_unreadable.remove(path);
        DIR *stream = fdopendir(fd);
        if (!stream) {
            m_unreadable.insert(path);
            close(fd);
            forget(path);
            return;
        }

        const auto previous = m_dirs.constFind(path);
        const bool existing = previous != m_dirs.cend();
        if (existing && previous->inode != here.st_ino)
            forget(path);
        // Watch before enumerating, so writes during the first walk are
        // reconciled too. One watch per directory, none per file.
        const auto openedPath = "/proc/self/fd/" + QByteArray::number(fd);
        const int wd = m_fd < 0 ? -1 : inotify_add_watch(m_fd, openedPath.constData(),
            IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_ATTRIB
            | IN_CLOSE_WRITE | IN_DELETE_SELF | IN_MOVE_SELF | IN_ONLYDIR);
        if (wd >= 0)
            m_watches[wd] = path;
        else
            m_missedWatch = true;

        Directory dir{path + '/', folded(path) + '/', {}, {}, depth, wd, here.st_ino, here.st_mtime};
        auto old = m_dirs.take(path);
        m_entries -= old.files.size();
        while (const auto *item = readdir(stream)) {
            if (item->d_name[0] == '.' || item->d_type == DT_LNK)
                continue;
            if (m_entries >= maxEntries || QThread::currentThread()->isInterruptionRequested()) {
                m_limited = true;
                break;
            }
            const auto name = QFile::decodeName(item->d_name);
            if (excluded(name, item->d_type == DT_DIR) || name.contains(QChar::ReplacementCharacter))
                continue;
            struct stat st{};
            if (fstatat(fd, item->d_name, &st, AT_SYMLINK_NOFOLLOW)
                || (!S_ISREG(st.st_mode) && !S_ISDIR(st.st_mode)))
                continue;
            // OverlayFS can report different st_dev values for a directory
            // and its regular files without crossing a mount. Ask openat2
            // only for these ambiguous cases; actual nested mounts remain out.
            if (st.st_dev != here.st_dev
                && !reachableWithoutMountCrossing(dir.prefix + name))
                continue;
            const bool folder = S_ISDIR(st.st_mode);
            if (item->d_type == DT_UNKNOWN && excluded(name, folder))
                continue;
            if (folder)
                dir.children.insert(dir.prefix + name);
            dir.files.append(Entry{name, folded(name), folder ? 0 : st.st_size, st.st_mtime, folder});
            ++m_entries;
        }
        closedir(stream);
        for (const auto &child : std::as_const(old.children)) {
            if (!dir.children.contains(child))
                forget(child);
        }
        const auto children = dir.children;
        m_dirs.insert(path, std::move(dir));
        if (depth && existing)
            updateParent(path, here.st_mtime);
        for (const auto &child : children) {
            if (!m_dirs.contains(child))
                scan(child, depth + 1);
        }
    }

    void updateParent(const QString &path, qint64 modified)
    {
        const auto slash = path.lastIndexOf('/');
        auto parent = m_dirs.find(path.left(slash));
        if (parent == m_dirs.end())
            return;
        const auto name = QStringView(path).sliced(slash + 1);
        for (auto &entry : parent->files) {
            if (entry.directory && entry.name == name) {
                entry.modified = modified;
                break;
            }
        }
    }

    struct Change {
        bool rescan = false;
        QSet<QString> names;
    };

    void update(const QString &path, const Change &change)
    {
        auto dir = m_dirs.find(path);
        if (dir == m_dirs.end())
            return;
        if (change.rescan) {
            scan(path, dir->depth);
            return;
        }
        // A download or editor save only needs stat on the touched entries,
        // even if the parent contains thousands of other files.
        const int fd = openLocal(path, O_DIRECTORY | O_RDONLY);
        struct stat here{};
        if (fd < 0 || fstat(fd, &here) || here.st_ino != dir->inode) {
            if (fd >= 0)
                close(fd);
            scan(path, dir->depth);
            return;
        }
        m_entries -= dir->files.removeIf([&](const Entry &e) { return change.names.contains(e.name); });
        for (const auto &name : change.names) {
            struct stat st{};
            if (fstatat(fd, QFile::encodeName(name), &st, AT_SYMLINK_NOFOLLOW)
                || !S_ISREG(st.st_mode)
                || (here.st_dev != st.st_dev
                    && !reachableWithoutMountCrossing(dir->prefix + name)))
                continue;
            if (m_entries >= maxEntries) {
                m_limited = true;
                break;
            }
            dir->files.append({name, folded(name), st.st_size, st.st_mtime, false});
            ++m_entries;
        }
        close(fd);
        dir->modified = here.st_mtime;
        updateParent(path, here.st_mtime);
    }

    void drain()
    {
        alignas(inotify_event) char buffer[32 * 1024];
        ssize_t bytes;
        for (int batch = 0; batch < 8 && (bytes = read(m_fd, buffer, sizeof(buffer))) > 0; ++batch) {
            for (ssize_t i = 0; i < bytes;) {
                const auto *event = reinterpret_cast<const inotify_event *>(buffer + i);
                i += sizeof(inotify_event) + event->len;
                if (event->mask & IN_Q_OVERFLOW) {
                    m_overflow = true;
                    continue;
                }
                const auto path = m_watches.value(event->wd);
                if (path.isEmpty())
                    continue;
                const bool directory = event->mask & IN_ISDIR;
                const auto name = event->len ? QFile::decodeName(event->name) : QString();
                if (event->len && (excluded(name, directory) || name.contains(QChar::ReplacementCharacter)))
                    continue;
                if (event->mask & IN_IGNORED)
                    m_watches.remove(event->wd);
                auto &pending = m_dirty[path];
                if (!event->len || directory || pending.names.size() >= 512)
                    pending.rescan = true;
                else if (!pending.rescan)
                    pending.names.insert(name);
            }
        }
        if (m_scheduled || (m_dirty.isEmpty() && !m_overflow))
            return;
        m_scheduled = true;
        QTimer::singleShot(70, this, [this] {
            m_scheduled = false;
            if (std::exchange(m_overflow, false)) {
                rebuild();
            } else {
                const auto dirty = std::exchange(m_dirty, {});
                for (auto it = dirty.cbegin(); it != dirty.cend(); ++it)
                    update(it.key(), it.value());
            }
            notify();
        });
    }

    const QString m_home = QDir::homePath() + '/';
    const qsizetype m_homeKeyLength = folded(m_home).size();
    QStringList m_requestedRoots, m_roots;
    QHash<QString, int> m_rootFds;
    QJsonArray m_skippedRoots;
    QSet<QString> m_unreadable;
    QHash<QString, Directory> m_dirs;
    QHash<QString, QHash<QString, int>> m_recent;
    QDateTime m_xbelStamp;
    QHash<int, QString> m_watches;
    QSocketNotifier *m_notifier = nullptr;
    QHash<QString, Change> m_dirty;
    QElapsedTimer m_lastScan, m_lastRecent;
    int m_fd = -1;
    int m_entries = 0;
    bool m_started = false, m_limited = false, m_scheduled = false;
    bool m_overflow = false, m_missedWatch = false;
};

FileSearch::FileSearch(QStringList roots, QObject *parent)
    : QObject(parent), m_index(new Index(std::move(roots)))
{
    m_index->notify = [this] {
        QMetaObject::invokeMethod(this, [this] { emit changed(); }, Qt::QueuedConnection);
    };
    m_index->moveToThread(&m_thread);
    connect(&m_thread, &QThread::finished, m_index, &QObject::deleteLater);
    m_thread.setObjectName("file-search");
    m_thread.start();
}

FileSearch::~FileSearch()
{
    m_thread.requestInterruption();
    m_thread.quit();
    m_thread.wait();
}

void FileSearch::setRoots(QStringList roots)
{
    QMetaObject::invokeMethod(m_index, [this, roots = std::move(roots)]() mutable {
        m_index->setRoots(std::move(roots));
    }, Qt::QueuedConnection);
}

bool FileSearch::query(const QString &text, int limit, Reply reply)
{
    if (text.size() > 512 || limit < 1 || limit > 64)
        return false;
    return enqueue([this, text, limit] { return m_index->search(text, limit); }, std::move(reply));
}

bool FileSearch::status(Reply reply)
{
    return enqueue([this] { return m_index->status(); }, std::move(reply));
}

bool FileSearch::enqueue(std::function<QJsonObject()> operation, Reply reply)
{
    if (m_pending >= 12)
        return false;
    ++m_pending;
    QMetaObject::invokeMethod(m_index, [this, operation = std::move(operation), reply = std::move(reply)] {
        const auto result = operation();
        QMetaObject::invokeMethod(this, [this, result, reply] {
            --m_pending;
            reply(result);
        }, Qt::QueuedConnection);
    }, Qt::QueuedConnection);
    return true;
}
} // namespace KosPlatform
