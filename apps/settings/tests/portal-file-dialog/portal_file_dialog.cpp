#include "../../src/PortalFileDialog.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusContext>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusVirtualObject>
#include <QSignalSpy>
#include <QTimer>
#include <QtTest>

namespace {
class FakePortalDesktop final : public QDBusVirtualObject, protected QDBusContext {
public:
    bool nextAccept = true;
    bool nextMultiple = false;
    bool nextDirectory = false;
    QStringList nextUris;
    QString lastTitle;
    QVariantMap lastOptions;
    QList<PortalFilter> lastFilters;
    bool hasFiltersOption = false;
    bool hasCurrentFilterOption = false;

    QString introspect(const QString&) const override
    {
        return QStringLiteral(
            "<interface name=\"org.freedesktop.portal.FileChooser\">"
            "<method name=\"OpenFile\">"
            "<arg type=\"s\" direction=\"in\"/>"
            "<arg type=\"s\" direction=\"in\"/>"
            "<arg type=\"a{sv}\" direction=\"in\"/>"
            "<arg type=\"o\" direction=\"out\"/>"
            "</method>"
            "</interface>");
    }

    bool handleMessage(const QDBusMessage& message, const QDBusConnection& connection) override
    {
        if (message.interface() != QLatin1String("org.freedesktop.portal.FileChooser")
                || message.member() != QLatin1String("OpenFile"))
            return false;

        const QList<QVariant> args = message.arguments();
        lastTitle = args.value(1).toString();
        lastOptions = qdbus_cast<QVariantMap>(args.value(2));
        hasFiltersOption = lastOptions.contains(QStringLiteral("filters"));
        hasCurrentFilterOption = lastOptions.contains(QStringLiteral("current_filter"));
        lastFilters.clear();
        if (hasFiltersOption) {
            const QVariant raw = lastOptions.value(QStringLiteral("filters"));
            if (raw.canConvert<QDBusArgument>())
                lastFilters = qdbus_cast<QList<PortalFilter>>(raw.value<QDBusArgument>());
            else
                lastFilters = raw.value<QList<PortalFilter>>();
        }

        const QString token = lastOptions.value(QStringLiteral("handle_token")).toString();
        QString sender = message.service();
        if (sender.startsWith(QLatin1Char(':')))
            sender.remove(0, 1);
        sender.replace(QLatin1Char('.'), QLatin1Char('_'));
        const QString reqPath = QStringLiteral("/org/freedesktop/portal/desktop/request/%1/%2")
            .arg(sender, token);

        connection.send(message.createReply(QVariant::fromValue(QDBusObjectPath(reqPath))));

        const bool accept = nextAccept;
        const QStringList uris = nextUris;
        QTimer::singleShot(15, this, [connection, reqPath, accept, uris]() {
            QVariantMap results;
            if (accept)
                results.insert(QStringLiteral("uris"), uris);
            QDBusMessage sig = QDBusMessage::createSignal(
                reqPath,
                QStringLiteral("org.freedesktop.portal.Request"),
                QStringLiteral("Response"));
            sig << static_cast<uint>(accept ? 0 : 1) << results;
            connection.send(sig);
        });
        return true;
    }
};
} // namespace

class PortalFileDialogTest : public QObject {
    Q_OBJECT
private slots:
    void testParseNameFilters()
    {
        const QList<PortalFilter> parsed = PortalFileDialog::parseNameFilters({
            QStringLiteral("Audio files (*.wav *.ogg *.mp3)"),
            QStringLiteral("插件压缩包 (*.tgz *.tar.gz)"),
            QStringLiteral("*.png"),
            QStringLiteral("NoPattern"),
            QStringLiteral("")
        });
        QCOMPARE(parsed.size(), 3);
        QCOMPARE(parsed[0].name, QStringLiteral("Audio files (*.wav *.ogg *.mp3)"));
        QCOMPARE(parsed[0].rules.size(), 3);
        QCOMPARE(parsed[0].rules[0].type, quint32(0));
        QCOMPARE(parsed[0].rules[0].pattern, QStringLiteral("*.wav"));
        QCOMPARE(parsed[0].rules[2].pattern, QStringLiteral("*.mp3"));
        QCOMPARE(parsed[1].rules.size(), 2);
        QCOMPARE(parsed[1].rules[1].pattern, QStringLiteral("*.tar.gz"));
        QCOMPARE(parsed[2].rules.size(), 1);
        QCOMPARE(parsed[2].rules[0].pattern, QStringLiteral("*.png"));
    }

    void testPortalFlowsAndFallback()
    {
        auto bus = QDBusConnection::sessionBus();
        QVERIFY(bus.isConnected());

        const QString testService = QStringLiteral("org.nextkde.test.PortalDesktop");
        FakePortalDesktop fake;
        QVERIFY(bus.registerService(testService));
        QVERIFY(bus.registerVirtualObject(QStringLiteral("/org/freedesktop/portal/desktop"), &fake));

        PortalFileDialog dialog(nullptr, bus, testService);
        QSignalSpy acceptedSpy(&dialog, &PortalFileDialog::accepted);
        QSignalSpy rejectedSpy(&dialog, &PortalFileDialog::rejected);
        QSignalSpy unavailableSpy(&dialog, &PortalFileDialog::unavailable);

        // 1. Single file selection with filter marshaling
        fake.nextAccept = true;
        fake.nextUris = { QStringLiteral("file:///tmp/my%20tone.wav") };
        const QString id1 = dialog.open(
            QStringLiteral("Choose sound"),
            { QStringLiteral("Audio (*.wav *.mp3)"), QStringLiteral("All (*)") },
            false, false);
        QVERIFY(!id1.isEmpty());
        QTRY_COMPARE(acceptedSpy.count(), 1);
        QCOMPARE(acceptedSpy.takeFirst().at(1).toList().first().toUrl(),
            QUrl(QStringLiteral("file:///tmp/my%20tone.wav")));
        QCOMPARE(fake.lastTitle, QStringLiteral("Choose sound"));
        QCOMPARE(fake.lastOptions.value(QStringLiteral("multiple")).toBool(), false);
        QCOMPARE(fake.lastOptions.value(QStringLiteral("directory")).toBool(), false);
        QVERIFY(fake.hasFiltersOption);
        QVERIFY(fake.hasCurrentFilterOption);
        QCOMPARE(fake.lastFilters.size(), 2);
        QCOMPARE(fake.lastFilters[0].rules.size(), 2);

        // 2. Multiple file selection
        fake.nextUris = { QStringLiteral("file:///tmp/a.png"), QStringLiteral("file:///tmp/b.jpg") };
        const QString id2 = dialog.open(QStringLiteral("Choose images"), { QStringLiteral("Images (*.png *.jpg)") }, true, false);
        QVERIFY(!id2.isEmpty());
        QTRY_COMPARE(acceptedSpy.count(), 1);
        QCOMPARE(acceptedSpy.takeFirst().at(1).toList().size(), 2);
        QCOMPARE(fake.lastOptions.value(QStringLiteral("multiple")).toBool(), true);

        // 3. Directory selection omits filters
        fake.nextUris = { QStringLiteral("file:///tmp/wallpapers") };
        const QString id3 = dialog.open(QStringLiteral("Choose folder"), { QStringLiteral("Ignored (*)") }, false, true);
        QVERIFY(!id3.isEmpty());
        QTRY_COMPARE(acceptedSpy.count(), 1);
        QCOMPARE(acceptedSpy.takeFirst().at(1).toList().first().toUrl(), QUrl(QStringLiteral("file:///tmp/wallpapers")));
        QCOMPARE(fake.lastOptions.value(QStringLiteral("directory")).toBool(), true);
        QVERIFY(!fake.hasFiltersOption);

        // 4. User cancel
        fake.nextAccept = false;
        fake.nextUris.clear();
        const QString id4 = dialog.open(QStringLiteral("Cancel test"), {}, false, false);
        QVERIFY(!id4.isEmpty());
        QTRY_COMPARE(rejectedSpy.count(), 1);
        QCOMPARE(rejectedSpy.takeFirst().at(0).toString(), id4);

        // 5. Missing portal emits unavailable so QML falls back cleanly
        PortalFileDialog missing(nullptr, bus, QStringLiteral("org.nextkde.test.MissingPortal"));
        QSignalSpy missingSpy(&missing, &PortalFileDialog::unavailable);
        const QString id5 = missing.open(QStringLiteral("Fallback test"));
        QVERIFY(!id5.isEmpty());
        QTRY_COMPARE(missingSpy.count(), 1);
        QCOMPARE(missingSpy.takeFirst().at(0).toString(), id5);
    }
};

QTEST_MAIN(PortalFileDialogTest)
#include "portal_file_dialog.moc"
