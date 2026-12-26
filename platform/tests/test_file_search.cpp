#include "../src/daemon/FileSearch.h"

#include <KRecentDocument>
#include <QCoreApplication>
#include <QUrl>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

using KosPlatform::FileSearch;

namespace {

// Ordinary fixtures live under HOME; relocated-root cases use a second tree.
struct Fixture {
    QTemporaryDir root{QDir::homePath() + "/kos-file-search-XXXXXX"};
    QJsonObject reply;
    FileSearch search{QStringList{root.path()}};

    bool write(const QString &relative, int bytes = 1, int daysAgo = 0)
    {
        const QString path = root.filePath(relative);
        if (!QDir().mkpath(QFileInfo(path).absolutePath()))
            return false;
        QFile file(path);
        return file.open(QIODevice::WriteOnly | QIODevice::Truncate) && file.resize(bytes)
            && file.setFileTime(QDateTime::currentDateTimeUtc().addDays(-daysAgo),
                                QFileDevice::FileModificationTime);
    }

    QJsonArray query(const QString &text, int limit = 32)
    {
        reply = {};
        const bool accepted = search.query(text, limit, [this](const QJsonObject &result) {
            QCOMPARE(QThread::currentThread(), search.thread());
            reply = result;
        });
        if (!accepted || !QTest::qWaitFor([this] { return reply.contains("items"); }, 3000))
            QTest::qFail("file.search refused a valid query or failed to reply", __FILE__, __LINE__);
        return reply.value("items").toArray();
    }

    QStringList paths(const QString &text, int limit = 32)
    {
        QStringList result;
        for (const auto &value : query(text, limit))
            result.append(QDir(root.path()).relativeFilePath(value.toObject().value("path").toString()));
        return result;
    }
};

} // namespace

class FileSearchTest : public QObject {
    Q_OBJECT
    QTemporaryDir m_home{QDir::homePath() + "/kos-search-home-XXXXXX"};
private slots:
    void initTestCase()
    {
        // The recent-document test writes only to the test's own XDG tree.
        QVERIFY(m_home.isValid());
        QVERIFY(QDir().mkpath(m_home.filePath("data")));
        qputenv("HOME", QFile::encodeName(m_home.path()));
        qputenv("XDG_DATA_HOME", QFile::encodeName(m_home.filePath("data")));
        qputenv("XDG_CONFIG_HOME", QFile::encodeName(m_home.filePath("config")));
    }

    void namesPathsAndAttributes()
    {
        Fixture f;
        QVERIFY(f.root.isValid());
        const QString report = "年度 项目/研究 总结.PDF";
        QVERIFY(f.write(report, 2048, 2));
        QVERIFY(f.write("往年/研究 总结.pdf", 100, 40));
        QVERIFY(f.write("年度 项目/研究 总结.txt", 3000, 20));
        const auto results = f.query("研究 ext:pdf modified:7d size:>=2KiB");
        QCOMPARE(results.size(), 1);
        const auto item = results.first().toObject();
        QCOMPARE(item.value("path").toString(), f.root.filePath(report));
        QCOMPARE(item.value("name").toString(), QString("研究 总结.PDF"));
        QCOMPARE(item.value("directory").toBool(), false);
        QCOMPARE(item.value("size").toInteger(), 2048);
        QCOMPARE(item.value("modified").toInteger(),
                 QFileInfo(f.root.filePath(report)).lastModified().toSecsSinceEpoch());
        QCOMPARE(f.paths("ext:pdf modified:7d"), QStringList{report});
        QCOMPARE(f.paths("ext:pdf size:>2048"), QStringList{});
        QCOMPARE(f.paths("ext:pdf size:<2KB"), QStringList{"往年/研究 总结.pdf"});
        QCOMPARE(f.paths("path:\"年度 项目\" ext:pdf"), QStringList{report});
        QCOMPARE(f.paths("年度 总结 ext:pdf"), QStringList{report});
        QCOMPARE(f.paths("\"项目/研究 总结.pdf\""), QStringList{report});
        QCOMPARE(f.paths('"' + f.root.filePath(report) + '"'), QStringList{report});
        QCOMPARE(f.paths("年度 type:folder"), QStringList{"年度 项目"});
    }

    void matchTiersAndRecency()
    {
        Fixture f;
        QVERIFY(f.root.isValid());
        const QStringList ordered{"plan", "plan.txt", "planner.txt", "my-plan.txt", "biplane.txt",
                                  "planning/archive.txt"};
        for (const auto &name : ordered)
            QVERIFY(f.write(name));
        QCOMPARE(f.paths("PLAN type:file"), ordered);
        QCOMPARE(f.paths("plan type:file", 3), ordered.mid(0, 3));
        QCOMPARE(f.paths("plan type:file", 1), QStringList{"plan"});
        QCOMPARE(f.paths("plnr type:file"), QStringList{"planner.txt"});
    }

    void equalNames()
    {
        Fixture f;
        QVERIFY(f.root.isValid());
        QVERIFY(f.write("a/review.pdf", 10, 60));
        QVERIFY(f.write("z/review.pdf", 10, 1));
        const QStringList expected{"z/review.pdf", "a/review.pdf"};
        QCOMPARE(f.paths("review.pdf"), expected);
        QCOMPARE(f.paths("review.pdf", 1), expected.mid(0, 1));
    }

    void recentDocumentsWinTies()
    {
        Fixture f;
        QVERIFY(f.write("a/paper.pdf"));
        QVERIFY(f.write("z/paper.pdf", 1, 8));
        const auto opened = QUrl::fromLocalFile(f.root.filePath("z/paper.pdf"));
        KRecentDocument::add(opened, QStringLiteral("kos-file-search-test"));
        QVERIFY(KRecentDocument::recentUrls().contains(opened));
        QCOMPARE(f.paths("paper.pdf", 1), QStringList{"z/paper.pdf"});
    }

    void exclusions()
    {
        Fixture f;
        QVERIFY(f.root.isValid());
        for (const auto &path : {"visible.txt", ".hidden.txt", ".git/note.txt", "node_modules/lib.js",
                                 "build/generated.txt", "doc.txt~", "temp.part"})
            QVERIFY(f.write(path));
        QVERIFY(QFile::link(f.root.filePath("visible.txt"), f.root.filePath("link.txt")));
        QCOMPARE(f.paths("type:file"), QStringList{"visible.txt"});
        QVERIFY(!f.reply.value("limited").toBool());
        QCOMPARE(f.reply.value("entries").toInt(), 1);
    }

    void updatesAndDirectoryMoves()
    {
        Fixture f;
        QVERIFY(f.root.isValid());
        QSignalSpy changed(&f.search, &FileSearch::changed);
        QCOMPARE(f.paths("type:file"), QStringList{});
        QVERIFY(f.reply.value("watching").toBool());
        QVERIFY(f.write("draft/sub/note.txt"));
        QTRY_VERIFY(!changed.isEmpty());
        QTRY_COMPARE(f.paths("note.txt"), QStringList{"draft/sub/note.txt"});
        QVERIFY(f.write("draft/sub/note.txt", 4096));
        QTRY_COMPARE(f.paths("size:4096"), QStringList{"draft/sub/note.txt"});
        QVERIFY(QDir(f.root.path()).rename("draft", "final"));
        QTRY_COMPARE(f.paths("note.txt"), QStringList{"final/sub/note.txt"});
        QCOMPARE(f.paths("path:draft"), QStringList{});
        QVERIFY(QFile::remove(f.root.filePath("final/sub/note.txt")));
        // Vanished hits are also filtered at reply time. Check the index
        // count so this assertion really exercises the post-rename watch.
        QTRY_VERIFY(f.paths("type:file").isEmpty() && f.reply.value("entries").toInt() == 2);
        QVERIFY(QDir(f.root.filePath("final")).removeRecursively());
        QTRY_VERIFY(f.paths("type:folder").isEmpty() && f.reply.value("entries").toInt() == 0);
    }

    void rootAndAtomicReplacement()
    {
        Fixture f;
        QVERIFY(f.root.isValid());
        QVERIFY(f.write("old/sub/first.md"));
        QCOMPARE(f.paths(f.root.path() + " type:folder", 1), QStringList{"."});
        QCOMPARE(f.paths("first.md"), QStringList{"old/sub/first.md"});
        QVERIFY(QDir(f.root.path()).rename("old", "moved"));
        QVERIFY(f.write("old/sub/second.md"));
        QTRY_COMPARE(f.paths("second.md"), QStringList{"old/sub/second.md"});
        QTRY_COMPARE(f.paths("first.md"), QStringList{"moved/sub/first.md"});
        QVERIFY(f.write("old/sub/third.md"));
        QTRY_COMPARE(f.paths("third.md"), QStringList{"old/sub/third.md"});
        QVERIFY(f.write("moved/sub/fourth.md"));
        QTRY_COMPARE(f.paths("fourth.md"), QStringList{"moved/sub/fourth.md"});
        QVERIFY(f.paths(QString("sub ").repeated(68) + "missing").isEmpty());
    }

    void relocatedAndLinkedRoots()
    {
        QTemporaryDir external;
        QVERIFY(external.isValid());
        QFile file(external.filePath("relocated-report.txt"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write("report");
        file.close();
        QTemporaryDir links(QDir::homePath() + "/search-links-XXXXXX");
        QVERIFY(QFile::link(external.path(), links.filePath("Documents")));
        // Explicit root links are accepted, descendant links are not followed.
        QVERIFY(QFile::link(file.fileName(), external.filePath("skip-link.txt")));
        FileSearch search(QStringList{links.filePath("Documents"), external.path()});
        QJsonObject response;
        QVERIFY(search.query("type:file", 10, [&](const auto &value) { response = value; }));
        QTRY_VERIFY(response.contains("items"));
        const auto items = response.value("items").toArray();
        QCOMPARE(items.size(), 1);
        QCOMPARE(items.first().toObject().value("path").toString(), file.fileName());
    }

    void replacedSearchRoot()
    {
        QTemporaryDir parent(QDir::homePath() + "/search-root-parent-XXXXXX");
        const QString root = parent.filePath("documents");
        QVERIFY(QDir().mkpath(root));
        FileSearch search(QStringList{root});
        QJsonObject response;
        auto run = [&] {
            response = {};
            QVERIFY(search.query("type:file", 10, [&](const auto &value) { response = value; }));
            QTRY_VERIFY(response.contains("items"));
        };
        run();
        QVERIFY(QDir(parent.path()).rename("documents", "previous"));
        QVERIFY(QDir().mkpath(root));
        QFile file(root + "/new.txt");
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.close();
        run();
        QCOMPARE(response.value("items").toArray().size(), 1);
        QCOMPARE(response.value("items").toArray().first().toObject().value("name").toString(),
                 QStringLiteral("new.txt"));
    }

    void unavailableAndDisabledScopes()
    {
        QTemporaryDir parent;
        FileSearch search(QStringList{parent.filePath("missing")});
        QJsonObject result;
        QVERIFY(search.query("report", 10, [&](const auto &reply) { result = reply; }));
        QTRY_VERIFY(result.contains("items"));
        QVERIFY(result.value("incomplete").toBool());
        QVERIFY(!result.value("limited").toBool());
        QCOMPARE(result.value("skippedRoots").toArray().size(), 1);
        search.setRoots({});
        result = {};
        QVERIFY(search.query("report", 10, [&](const auto &reply) { result = reply; }));
        QTRY_VERIFY(result.contains("items"));
        QVERIFY(!result.value("enabled").toBool());
        QVERIFY(!result.value("incomplete").toBool());
        QCOMPARE(result.value("entries").toInt(), 0);
    }

    void changingScopeDropsIndexWithoutAnotherSearch()
    {
        Fixture f;
        QVERIFY(f.write("old.txt"));
        QCOMPARE(f.paths("old.txt"), QStringList{"old.txt"});
        f.search.setRoots({});
        QJsonObject status;
        QVERIFY(f.search.status([&](const auto &reply) { status = reply; }));
        QTRY_VERIFY(status.contains("started"));
        QVERIFY(!status.value("started").toBool());
        QVERIFY(!status.value("enabled").toBool());
        QCOMPARE(status.value("entries").toInt(), 0);
        QVERIFY(status.value("roots").toArray().isEmpty());
        // Let the settings-change notification drain before observing events.
        QTest::qWait(100);
        QSignalSpy changes(&f.search, &FileSearch::changed);
        QVERIFY(f.write("after-disable.txt"));
        QTest::qWait(200);
        QCOMPARE(changes.count(), 0);
        f.search.setRoots({f.root.path()});
        QCOMPARE(f.paths("after-disable.txt"), QStringList{"after-disable.txt"});
    }

    void boundedRequestsAndShutdown()
    {
        QTemporaryDir root(QDir::homePath() + "/kos-file-search-XXXXXX");
        QVERIFY(root.isValid());
        int delivered = 0;
        const auto reply = [&delivered](const QJsonObject &) { ++delivered; };
        {
            FileSearch search(QStringList{root.path()});
            QVERIFY(!search.query("abc", 0, reply));
            QVERIFY(!search.query("abc", 65, reply));
            QVERIFY(!search.query(QString(513, 'a'), 1, reply));
            for (int i = 0; i < 12; ++i)
                QVERIFY(search.query("abc", 1, reply));
            QVERIFY(!search.query("abc", 1, reply));
            QTRY_COMPARE(delivered, 12);
            QVERIFY(search.query("pending", 1, reply));
        }
        QCoreApplication::sendPostedEvents();
        QCOMPARE(delivered, 12);
    }
};

QTEST_GUILESS_MAIN(FileSearchTest)
#include "test_file_search.moc"
