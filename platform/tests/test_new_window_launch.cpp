#include "NewWindowLaunch.h"

#include <KConfigGroup>
#include <KIO/ApplicationLauncherJob>
#include <KIO/CommandLauncherJob>
#include <KJob>
#include <KSharedConfig>
#include <QCoreApplication>
#include <QFile>
#include <QPointer>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QUrl>
#include <QtTest>

using namespace KosPlatform::NewWindowLaunch;

namespace {

bool writeDesktopFile(const QString &path, const QByteArray &body,
                      bool writableByOthers = false)
{
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    if (file.write(body) != body.size())
        return false;
    file.close();
    QFileDevice::Permissions permissions = QFileDevice::ReadOwner | QFileDevice::WriteOwner
        | QFileDevice::ReadGroup | QFileDevice::ReadOther;
    if (writableByOthers)
        permissions |= QFileDevice::WriteGroup | QFileDevice::WriteOther;
    return QFile::setPermissions(path, permissions);
}

KService::Ptr serviceFor(const QString &path)
{
    return KService::Ptr(new KService(path));
}

QByteArray desktopBody(const QByteArray &extra, const QByteArray &actions = {})
{
    QByteArray body = "[Desktop Entry]\n"
                      "Type=Application\n"
                      "Name=Fixture\n"
                      "Exec=/bin/true\n";
    body += extra;
    if (!actions.isEmpty()) {
        body += "Actions=" + actions + ";\n\n";
        for (const QByteArray &action : actions.split(';')) {
            if (action.isEmpty())
                continue;
            body += "[Desktop Action " + action + "]\n"
                    "Name=" + action + "\n"
                    "Exec=/bin/true --" + action + "\n\n";
        }
    }
    return body;
}

} // namespace

class NewWindowLaunchTest : public QObject {
    Q_OBJECT

private slots:
    void selectsOnlyExactDeclaredAction_data()
    {
        QTest::addColumn<QString>("action");
        QTest::newRow("desktop-entry") << QStringLiteral("new-window");
        QTest::newRow("konsole") << QStringLiteral("NewWindow");
        QTest::newRow("plasma") << QStringLiteral("WindowNew");
    }

    void selectsOnlyExactDeclaredAction()
    {
        QFETCH(QString, action);
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(path,
                                 desktopBody("DBusActivatable=true\n", action.toUtf8()),
                                 false));
        const KService::Ptr service = serviceFor(path);

        const auto candidate = declaredNewWindowAction(service);
        QVERIFY(candidate.has_value());
        QCOMPARE(candidate->name(), action);

        const Plan planned = plan(service, {}, true);
        QCOMPARE(static_cast<int>(planned.kind), static_cast<int>(Kind::Action));
        QVERIFY(planned.action.has_value());
        QCOMPARE(planned.action->name(), action);

        QScopedPointer<KJob> job(createJob(planned, service, nullptr));
        QVERIFY(dynamic_cast<KIO::ApplicationLauncherJob *>(job.data()));
    }

    void privateAndBlankActionsAreNotNewWindows()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(
            path,
            desktopBody("DBusActivatable=false\n",
                        "new-private-window;new-blank-window;"),
            false));
        const KService::Ptr service = serviceFor(path);

        QVERIFY(!declaredNewWindowAction(service).has_value());
        const Plan planned = plan(service, {}, true);
        QCOMPARE(static_cast<int>(planned.kind), static_cast<int>(Kind::Standard));
        QVERIFY(!planned.action.has_value());
        QVERIFY(!createJob(planned, service, nullptr));
    }

    void findsAnActionByItsExactId()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(path, desktopBody({}, "new-window;new-private-window")));
        const KService::Ptr service = serviceFor(path);

        const auto action = declaredAction(service, QStringLiteral("new-private-window"));
        QVERIFY(action.has_value());
        QCOMPARE(action->exec(), QStringLiteral("/bin/true --new-private-window"));
        QVERIFY(!declaredAction(service, QStringLiteral("private")).has_value());
        QVERIFY(!declaredAction(service, QStringLiteral("New-Private-Window")).has_value());
        QVERIFY(!declaredAction(service, {}).has_value());
        QVERIFY(!declaredAction(KService::Ptr(), QStringLiteral("new-window")).has_value());
    }

    void singleMainWindowFallsBackBeforeAction_data()
    {
        QTest::addColumn<QString>("property");
        QTest::newRow("kde") << QStringLiteral("SingleMainWindow");
        QTest::newRow("gnome") << QStringLiteral("X-GNOME-SingleWindow");
    }

    void singleMainWindowFallsBackBeforeAction()
    {
        QFETCH(QString, property);
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(
            path,
            desktopBody(property.toUtf8() + "=true\nDBusActivatable=true\n",
                        "new-window"),
            false));
        const KService::Ptr service = serviceFor(path);

        QVERIFY(declaredNewWindowAction(service).has_value());
        QVERIFY(isSingleMainWindow(service));
        const Plan planned = plan(service, {}, true);
        QCOMPARE(static_cast<int>(planned.kind), static_cast<int>(Kind::Standard));
        QVERIFY(!planned.action.has_value());
        QVERIFY(!createJob(planned, service, nullptr));
    }

    void urlRequestsDoNotUseActions()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(path,
                                 desktopBody("DBusActivatable=false\n", "new-window"),
                                 false));
        const KService::Ptr service = serviceFor(path);

        QVERIFY(declaredNewWindowAction(service).has_value());
        const Plan planned = plan(service, {QUrl::fromLocalFile(QStringLiteral("/tmp/fixture"))}, true);
        QCOMPARE(static_cast<int>(planned.kind), static_cast<int>(Kind::Standard));
        QVERIFY(!planned.action.has_value());
    }

    void dbusActivationUsesParsedExec()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(
            path,
            desktopBody("DBusActivatable=true\n"),
            false));
        const KService::Ptr service = serviceFor(path);

        const Plan planned = plan(service, {}, true);
        QCOMPARE(static_cast<int>(planned.kind), static_cast<int>(Kind::Exec));
        QCOMPARE(planned.argv, QStringList{QStringLiteral("/bin/true")});

        QScopedPointer<KJob> job(createJob(planned, service, nullptr));
        QVERIFY(dynamic_cast<KIO::CommandLauncherJob *>(job.data()));
    }

    void terminalEntriesAreWrappedByParser()
    {
        KConfigGroup general(KSharedConfig::openConfig(), QStringLiteral("General"));
        general.writeEntry("TerminalApplication", QStringLiteral("/bin/false --terminal-marker"));
        general.sync();

        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(
            path,
            desktopBody("DBusActivatable=true\nTerminal=true\n"),
            false));
        const KService::Ptr service = serviceFor(path);

        const Plan planned = plan(service, {}, true);
        QCOMPARE(static_cast<int>(planned.kind), static_cast<int>(Kind::Exec));
        QCOMPARE(planned.argv,
                 (QStringList{QStringLiteral("/bin/false"),
                              QStringLiteral("--terminal-marker"),
                              QStringLiteral("-e"),
                              QStringLiteral("/bin/true")}));

        QScopedPointer<KJob> job(createJob(planned, service, nullptr));
        QVERIFY(dynamic_cast<KIO::CommandLauncherJob *>(job.data()));
    }

    void plainExecAndDisallowedEntriesKeepStandardLaunch()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());

        const QString plain = temp.filePath(QStringLiteral("plain.desktop"));
        QVERIFY(writeDesktopFile(plain, desktopBody("DBusActivatable=false\n")));
        QCOMPARE(static_cast<int>(plan(serviceFor(plain), {}, true).kind),
                 static_cast<int>(Kind::Standard));

        const QString dbus = temp.filePath(QStringLiteral("dbus.desktop"));
        QVERIFY(writeDesktopFile(dbus, desktopBody("DBusActivatable=true\n")));
        const KService::Ptr service = serviceFor(dbus);
        const Plan refused = plan(service, {}, false);
        QCOMPARE(static_cast<int>(refused.kind), static_cast<int>(Kind::Standard));
        QVERIFY(!createJob(refused, service, nullptr));
    }

    void writableDesktopFileIsRefused()
    {
        QTemporaryDir temp;
        QVERIFY(temp.isValid());
        const QString path = temp.filePath(QStringLiteral("fixture.desktop"));
        QVERIFY(writeDesktopFile(path, desktopBody("DBusActivatable=true\n"), true));
        QVERIFY(!desktopFileLaunchAllowed(serviceFor(path)));
    }

    void reportsLaunchedPid()
    {
        QScopedPointer<KIO::CommandLauncherJob> job(
            new KIO::CommandLauncherJob(QStringLiteral("/bin/true")));
        job->setAutoDelete(false);
        QSignalSpy result(job.data(), &KJob::result);
        job->start();
        QVERIFY(result.wait(5000));
        QCOMPARE(job->error(), 0);

        const QJsonArray pids = launchedPids(job.data());
        QCOMPARE(pids.size(), 1);
        QCOMPARE(pids.at(0).toInteger(), job->pid());
    }
};

int main(int argc, char **argv)
{
    // Keep KIO's terminal configuration out of the user's real config file.
    QTemporaryDir config;
    if (!config.isValid())
        return 1;
    qputenv("XDG_CONFIG_HOME", config.path().toUtf8());

    QCoreApplication application(argc, argv);
    NewWindowLaunchTest test;
    return QTest::qExec(&test, argc, argv);
}

#include "test_new_window_launch.moc"
