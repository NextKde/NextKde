#include "TrashWatcher.h"

#include <QDir>
#include <QFile>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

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
    }
};

QTEST_GUILESS_MAIN(TrashWatcherTest)
#include "test_trash_watcher.moc"
