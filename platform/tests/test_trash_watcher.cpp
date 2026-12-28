#include "TrashWatcher.h"

#include <QDir>
#include <QFile>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>
#include <unistd.h>

using KosPlatform::emptyTrash;
using KosPlatform::TrashWatcher;
using KosPlatform::trashHasItems;

class TrashWatcherTest final : public QObject {
    Q_OBJECT

    QTemporaryDir m_data;
    QString m_root;

    bool put(const QString &name) const
    {
        QFile file(m_root + QStringLiteral("/files/") + name);
        return file.open(QIODevice::WriteOnly);
    }
    bool take(const QString &name) const
    {
        return QFile::remove(m_root + QStringLiteral("/files/") + name);
    }

private slots:
    void init()
    {
        m_data = QTemporaryDir();
        QVERIFY(m_data.isValid());
        m_root = m_data.filePath(QStringLiteral("Trash"));
    }

    void followsAnExistingTrash()
    {
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);

        QVERIFY(put(QStringLiteral(".hidden")));
        QTRY_COMPARE(spy.size(), 1);
        QCOMPARE(spy.at(0).at(0).toBool(), true);

        // More files are no news; the last one leaving is.
        QVERIFY(put(QStringLiteral("b")));
        QTest::qWait(500);
        QVERIFY(take(QStringLiteral(".hidden")));
        QTest::qWait(500);
        QCOMPARE(spy.size(), 1);
        QVERIFY(take(QStringLiteral("b")));
        QTRY_COMPARE(spy.size(), 2);
        QCOMPARE(spy.at(1).at(0).toBool(), false);
    }

    void startsWithItemsAlreadyThere()
    {
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        QVERIFY(put(QStringLiteral("a")));
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);
        QTest::qWait(500);
        QCOMPARE(spy.size(), 0);
        QVERIFY(take(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 1);
        QCOMPARE(spy.at(0).at(0).toBool(), false);
    }

    void findsATrashThatAppearsLater()
    {
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);
        QVERIFY(QDir().mkpath(m_root));
        QTest::qWait(500);
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        QVERIFY(put(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 1);
        QCOMPARE(spy.at(0).at(0).toBool(), true);
    }

    void survivesTheTrashBeingReplaced()
    {
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        QVERIFY(put(QStringLiteral("a")));
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);
        QVERIFY(QDir(m_root).removeRecursively());
        QTRY_COMPARE(spy.size(), 1);
        QCOMPARE(spy.at(0).at(0).toBool(), false);
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        QVERIFY(put(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 2);
        QCOMPARE(spy.at(1).at(0).toBool(), true);
    }

    void snapshotDuringBurstIsCorrected()
    {
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);
        QVERIFY(put(QStringLiteral("a")));
        QVERIFY(watcher.refresh());
        QVERIFY(watcher.refresh());
        QCOMPARE(spy.size(), 1);
        QCOMPARE(spy.first().first().toBool(), true);
        QVERIFY(take(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 2);
        QCOMPARE(spy.last().first().toBool(), false);
    }

    void followsMissingDataHome()
    {
        m_root = m_data.filePath(QStringLiteral("new/share/Trash"));
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        QVERIFY(put(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 1);
        QCOMPARE(spy.first().first().toBool(), true);
        QVERIFY(take(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 2);
        QCOMPARE(spy.last().first().toBool(), false);
    }

    void followsRenamedDirectory_data()
    {
        QTest::addColumn<QString>("suffix");
        QTest::newRow("files") << QStringLiteral("/files");
        QTest::newRow("trash") << QString();
    }

    void followsRenamedDirectory()
    {
        QFETCH(QString, suffix);
        const QString directory = m_root + suffix;
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        TrashWatcher watcher(m_root);
        QSignalSpy spy(&watcher, &TrashWatcher::hasItemsChanged);
        QTest::qWait(500);
        QVERIFY(QDir().rename(directory, directory + QStringLiteral(".old")));
        QVERIFY(QDir().mkpath(m_root + QStringLiteral("/files")));
        QVERIFY(put(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 1);
        QCOMPARE(spy.first().first().toBool(), true);
        QVERIFY(take(QStringLiteral("a")));
        QTRY_COMPARE(spy.size(), 2);
        QCOMPARE(spy.last().first().toBool(), false);
    }

    void ignoresALinkedDirectory()
    {
        QVERIFY(QDir().mkpath(m_root));
        QVERIFY(QDir().mkpath(m_data.filePath(QStringLiteral("elsewhere/x"))));
        QVERIFY(QFile::link(m_data.filePath(QStringLiteral("elsewhere")),
                            m_root + QStringLiteral("/files")));
        QVERIFY(!trashHasItems(m_root));
        // Nor is what it points at deleted.
        QVERIFY(!emptyTrash(m_root));
        QVERIFY(QFileInfo::exists(m_data.filePath(QStringLiteral("elsewhere/x"))));
    }

    void emptiesReadOnlyFolders()
    {
        // The Go module cache, for one, is made of folders like these.
        const QString folder = m_root + QStringLiteral("/files/mod/pkg/v1");
        const QString outside = m_data.filePath(QStringLiteral("outside"));
        QVERIFY(QDir().mkpath(folder) && QDir().mkpath(m_root + QStringLiteral("/info"))
                && QDir().mkpath(outside + QStringLiteral("/kept")));
        QVERIFY(put(QStringLiteral("mod/pkg/v1/a.go")) && put(QStringLiteral(".hidden"))
                && put(QStringLiteral("../info/mod.trashinfo"))
                && put(QStringLiteral("../info/.hidden.trashinfo"))
                && put(QStringLiteral("../info/gone.trashinfo")));
        QVERIFY(QFile::link(outside, folder + QStringLiteral("/link")));
        QVERIFY(QFile::link(outside, m_root + QStringLiteral("/files/link")));
        const auto readOnly = QFileDevice::ReadOwner | QFileDevice::ExeOwner;
        QVERIFY(QFile::setPermissions(outside, readOnly)
                && QFile::setPermissions(folder, readOnly)
                && QFile::setPermissions(QFileInfo(folder).path(), readOnly));
        const auto before = QFile::permissions(outside);

        QVERIFY(emptyTrash(m_root));
        QVERIFY(!trashHasItems(m_root));
        QVERIFY(QDir(m_root + QStringLiteral("/info")).isEmpty(
            QDir::NoDotAndDotDot | QDir::AllEntries | QDir::Hidden));
        QVERIFY(QFileInfo::exists(outside + QStringLiteral("/kept")));
        QCOMPARE(QFile::permissions(outside), before);
        QVERIFY(QFile::setPermissions(outside, readOnly | QFileDevice::WriteOwner));
        QVERIFY(emptyTrash(m_root));
    }

    void keepsTheRecordOfWhatStays()
    {
        if (geteuid() == 0)
            QSKIP("Nothing can be kept from root");
        const QString files = m_root + QStringLiteral("/files");
        QVERIFY(QDir().mkpath(files) && QDir().mkpath(m_root + QStringLiteral("/info")));
        QVERIFY(put(QStringLiteral("a.tar.gz"))
                && put(QStringLiteral("../info/a.tar.gz.trashinfo"))
                && put(QStringLiteral("../info/gone.trashinfo")));
        const auto readOnly = QFileDevice::ReadOwner | QFileDevice::ExeOwner;
        QVERIFY(QFile::setPermissions(files, readOnly));
        QVERIFY(!emptyTrash(m_root));
        QVERIFY(QFile::setPermissions(files, readOnly | QFileDevice::WriteOwner));
        QCOMPARE(QDir(m_root + QStringLiteral("/info")).entryList(QDir::Files),
                 QStringList{QStringLiteral("a.tar.gz.trashinfo")});
        QVERIFY(emptyTrash(m_root));
        QVERIFY(QDir(m_root + QStringLiteral("/info")).isEmpty());
    }

    void emptiesNothing()
    {
        QVERIFY(emptyTrash(m_root));
        QVERIFY(!emptyTrash(QString()));
    }
};

QTEST_GUILESS_MAIN(TrashWatcherTest)
#include "test_trash_watcher.moc"
