#include "AppCatalog.h"
#include "WidgetPackages.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QtTest>

class WidgetStoreTest : public QObject {
    Q_OBJECT
    QTemporaryDir root;

    bool writeFile(const QString& path, const QByteArray& bytes)
    {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile file(path);
        return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size();
    }

    QByteArray readFile(const QString& path)
    {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray{};
    }

    bool createValidWidgetSource(const QString& dirPath, const QString& id, const QString& version, int sdkVersion = 1)
    {
        const QByteArray metadata = QJsonDocument(QJsonObject{
            {"id", id},
            {"name", "Demo Widget"},
            {"version", version},
            {"sdkVersion", sdkVersion},
            {"style", "material"},
            {"sizes", QJsonArray{QJsonArray{2, 2}}},
            {"defaultSize", QJsonArray{2, 2}}
        }).toJson();
        const QByteArray qml = "import QtQuick\nItem { property var snapshot: null; required property var widgetSize; required property var appearance }\n";
        const QByteArray snap = "import QtQuick\nItem { function getSnapshot(size) { return ({ ok: true }) } }\n";
        return writeFile(dirPath + "/metadata.json", metadata)
            && writeFile(dirPath + "/Widget.qml", qml)
            && writeFile(dirPath + "/Snapshot.qml", snap);
    }

    QByteArray packTarGz(const QString& parentDir, const QString& folderName, const QString& outFile)
    {
        QProcess proc;
        proc.setProgram(QStandardPaths::findExecutable("tar"));
        proc.setArguments({"-czf", outFile, "-C", parentDir, folderName});
        proc.start();
        if (!proc.waitForFinished(10000) || proc.exitCode() != 0)
            return {};
        return readFile(outFile);
    }

    QByteArray packZip(const QString& parentDir, const QString& folderName, const QString& outFile)
    {
        const QString bsdTar = QStandardPaths::findExecutable("bsdtar");
        QProcess proc;
        if (!bsdTar.isEmpty()) {
            proc.setProgram(bsdTar);
            proc.setArguments({"--format", "zip", "-cf", outFile, "-C", parentDir, folderName});
        } else {
            proc.setWorkingDirectory(parentDir);
            proc.setProgram(QStandardPaths::findExecutable("zip"));
            proc.setArguments({"-rq", outFile, folderName});
        }
        proc.start();
        if (!proc.waitForFinished(10000) || proc.exitCode() != 0)
            return {};
        return readFile(outFile);
    }

private slots:
    void initTestCase()
    {
        QVERIFY(root.isValid());
        qputenv("HOME", root.filePath("home").toUtf8());
        qputenv("XDG_DATA_HOME", root.filePath("data").toUtf8());
        qputenv("XDG_STATE_HOME", root.filePath("state").toUtf8());
        qputenv("XDG_CONFIG_HOME", root.filePath("config").toUtf8());
    }

    void semverComparison()
    {
        QCOMPARE(WidgetPackages::compareSemver("1.0.0", "1.0.0"), 0);
        QCOMPARE(WidgetPackages::compareSemver("1.0.0-rc.1", "1.0.0"), -1);
        QCOMPARE(WidgetPackages::compareSemver("1.0.0-alpha.2", "1.0.0-alpha.10"), -1);
        QCOMPARE(WidgetPackages::compareSemver("1.1.0", "1.0.9"), 1);
        QCOMPARE(WidgetPackages::compareSemver("2.0.0", "1.99.99"), 1);
    }

    void importTgzChecksIdentityAndCanReplaceAndUninstall()
    {
        const QString id = "org.example.ImportedWidget";
        QTemporaryDir src;
        QVERIFY(src.isValid());
        WidgetPackages packages;
        QSignalSpy prepared(&packages, &WidgetPackages::importPrepared);
        QSignalSpy installed(&packages, &WidgetPackages::importFinished);
        QVERIFY(createValidWidgetSource(src.filePath("plugin"), id, "1.0.0"));
        const auto path = src.filePath("plugin.tgz");
        QVERIFY(!packTarGz(src.path(), "plugin", path).isEmpty());
        QVERIFY(packages.prepareImport(QUrl::fromLocalFile(path)));
        QTRY_COMPARE(prepared.size(), 1);
        auto info = prepared.takeFirst().first().toMap();
        QCOMPARE(info.value("appId").toString(), id);
        QVERIFY(!info.value("exists").toBool());
        QVERIFY(packages.confirmImport(false));
        QTRY_COMPARE(installed.size(), 1);
        QVERIFY(installed.takeFirst().first().toString().isEmpty());
        QCOMPARE(packages.widgets().size(), 1);
        QVERIFY(packages.widgets().first().toMap().value("localImport").toBool());
        QCOMPARE(AppCatalog::widgetReceipt(id).value("version").toString(), "1.0.0");

        QVERIFY(createValidWidgetSource(src.filePath("plugin"), id, "1.1.0"));
        QVERIFY(!packTarGz(src.path(), "plugin", path).isEmpty());
        QVERIFY(packages.prepareImport(QUrl::fromLocalFile(path)));
        QTRY_COMPARE(prepared.size(), 1);
        info = prepared.takeFirst().first().toMap();
        QVERIFY(info.value("exists").toBool());
        QVERIFY(!packages.confirmImport(false));
        QCOMPARE(AppCatalog::widgetReceipt(id).value("version").toString(), "1.0.0");
        QVERIFY(packages.confirmImport(true));
        QTRY_COMPARE(installed.size(), 1);
        QCOMPARE(installed.takeFirst().first().toString(), QString());
        QCOMPARE(packages.widgets().size(), 1);
        QCOMPARE(AppCatalog::widgetReceipt(id).value("version").toString(), "1.1.0");
        QCOMPARE(packages.importedWidgetIds(id), QStringList{id});

        QSignalSpy removed(&packages, &WidgetPackages::taskFinished);
        packages.perform(id, "uninstall");
        QTRY_COMPARE(removed.size(), 1);
        QVERIFY(removed.first().at(1).toString().isEmpty());
        QVERIFY(AppCatalog::widgetReceipt(id).isEmpty());
        QVERIFY(packages.widgets().isEmpty());
    }

    void rejectedImportSaysWhy_data()
    {
        QTest::addColumn<QByteArray>("metadata");
        QTest::addColumn<QString>("detail");
        const QByteArray valid = R"({"id":"org.example.Clock","name":"Clock","version":"1.0.0","sdkVersion":1,)"
            R"("style":"material","sizes":[[2,2]],"defaultSize":[2,2]})";
        QTest::newRow("missing") << QByteArray() << "Missing metadata.json";
        QTest::newRow("oversize") << (valid + QByteArray(256 * 1024, ' ')) << "exceeds";
        QTest::newRow("json") << QByteArray("{") << "Invalid JSON in metadata.json at byte";
        QTest::newRow("array") << QByteArray("[]") << "metadata.json is not a JSON object";
        QTest::newRow("empty-object") << QByteArray("{}") << "'id' must be";
        QTest::newRow("id") << QByteArray(valid).replace("org.example.Clock", "clock") << "'id' must be a reverse-domain name";
        QTest::newRow("version") << QByteArray(valid).replace("1.0.0", "1") << "'version' must be a semantic version";
        QTest::newRow("style") << QByteArray(valid).replace("material", "flat") << "'style' must be";
        QTest::newRow("size") << QByteArray(valid).replace("[[2,2]]", "[[2,1]]") << "'defaultSize'";
    }

    void rejectedImportSaysWhy()
    {
        QFETCH(QByteArray, metadata);
        QFETCH(QString, detail);
        QTemporaryDir src;
        QVERIFY(createValidWidgetSource(src.filePath("plugin"), "org.example.Clock", "1.0.0"));
        const auto metadataPath = src.filePath("plugin/metadata.json");
        if (metadata.isNull()) {
            QVERIFY(QFile::remove(metadataPath));
        } else {
            QVERIFY(writeFile(metadataPath, metadata));
        }
        const auto path = src.filePath("plugin.tgz");
        QVERIFY(!packTarGz(src.path(), "plugin", path).isEmpty());
        WidgetPackages packages;
        QSignalSpy prepared(&packages, &WidgetPackages::importPrepared);
        QVERIFY(packages.prepareImport(QUrl::fromLocalFile(path)));
        QTRY_COMPARE(prepared.size(), 1);
        const auto info = prepared.first().first().toMap();
        QCOMPARE(info.value("code").toString(), "WIDGET_IMPORT_INVALID");
        QVERIFY2(info.value("detail").toString().contains(detail), qPrintable(info.value("detail").toString()));
        QVERIFY(!packages.confirmImport(false));
    }

    void failedReceiptRollsBackImport()
    {
        QTemporaryDir src;
        const QString id = "org.example.Rollback";
        const auto target = WidgetPackages::widgetInstallRoot() + '/' + id;
        const auto receipt = AppCatalog::stateDirectory() + "/widget-installed-" + id + ".json";
        QVERIFY(QDir().mkpath(receipt)); // A directory prevents writing the receipt even as root.
        QVERIFY(createValidWidgetSource(src.filePath("plugin"), id, "2.0.0"));
        const auto path = src.filePath("plugin.tgz");
        QVERIFY(!packTarGz(src.path(), "plugin", path).isEmpty());
        WidgetPackages packages;
        QSignalSpy prepared(&packages, &WidgetPackages::importPrepared);
        QSignalSpy finished(&packages, &WidgetPackages::importFinished);
        for (bool replace : {false, true}) {
            if (replace) QVERIFY(createValidWidgetSource(target, id, "1.0.0"));
            const auto original = readFile(target + "/metadata.json");
            QVERIFY(packages.prepareImport(QUrl::fromLocalFile(path)));
            QTRY_COMPARE(prepared.size(), 1);
            QCOMPARE(prepared.takeFirst().first().toMap().value("exists").toBool(), replace);
            QVERIFY(packages.confirmImport(replace));
            QTRY_COMPARE(finished.size(), 1);
            const auto outcome = finished.takeFirst();
            QCOMPARE(outcome.at(0).toString(), "WIDGET_IMPORT_ROLLED_BACK");
            QVERIFY(outcome.at(1).toString().contains("installation record"));
            QCOMPARE(QFileInfo::exists(target), replace);
            QCOMPARE(readFile(target + "/metadata.json"), original);
        }
    }

    void childErrorsBelongToInstalledPackage()
    {
        const QString id = "org.example.Collection";
        const auto target = WidgetPackages::widgetInstallRoot() + '/' + id;
        QVERIFY(createValidWidgetSource(target, id, "1.0.0"));
        const auto path = target + "/metadata.json";
        const auto original = readFile(path);
        auto metadata = QJsonDocument::fromJson(original).object();
        metadata["widgets"] = QJsonArray{
            QJsonObject{{"id", id + ".small"}, {"widgetEntry", "Missing.qml"}},
            QJsonObject{{"id", id + ".large"}, {"style", "flat"}}};
        QVERIFY(writeFile(path, QJsonDocument(metadata).toJson()));
        const QVariantMap entry{{"appId", id}, {"sourceId", "local-import"}};
        QVERIFY(AppCatalog::recordWidgetInstallation(id, {{"entry", entry}}));
        WidgetPackages packages;
        const auto reason = [&]() {
            for (const auto& value : packages.widgets()) {
                const auto item = value.toMap();
                if (item.value("appId").toString() == id) return item.value("invalidReason").toString();
            }
            return QStringLiteral("missing package");
        };
        packages.refresh();
        QTRY_VERIFY(reason().contains(id + ".small"));
        QVERIFY(reason().contains("Missing.qml"));
        QVERIFY(reason().contains(id + ".large"));
        QVERIFY(reason().contains("'style'"));
        QVERIFY(writeFile(path, original));
        packages.refresh();
        QTRY_VERIFY(reason().isEmpty());
        QVERIFY(AppCatalog::forgetWidgetInstallation(id));
    }

    void deployUpdateAndRemoveTarGzAndZip()
    {
        QTemporaryDir src;
        QVERIFY(src.isValid());
        QVERIFY(createValidWidgetSource(src.filePath("v1/demo"), "org.example.DemoWidget", "1.0.0"));
        const QByteArray tarBytes = packTarGz(src.filePath("v1"), "demo", src.filePath("demo-1.0.0.tar.gz"));
        QVERIFY(!tarBytes.isEmpty());
        const QString tarSha = QString::fromLatin1(QCryptographicHash::hash(tarBytes, QCryptographicHash::Sha256).toHex());

        const QString installRoot = WidgetPackages::widgetInstallRoot();
        const auto r1 = WidgetPackages::deployVerifiedArchive(
            "org.example.DemoWidget", "1.0.0", "demo-1.0.0.tar.gz",
            tarSha, tarBytes.size(), tarBytes, installRoot, false, "", false);
        QCOMPARE(r1.code, QString());
        QCOMPARE(r1.installedVersion, QString("1.0.0"));
        QVERIFY(QFileInfo::exists(installRoot + "/org.example.DemoWidget/metadata.json"));

        // Upgrade via .zip/.koswidget archive.
        QVERIFY(createValidWidgetSource(src.filePath("v2/demo"), "org.example.DemoWidget", "1.1.0"));
        const QByteArray zipBytes = packZip(src.filePath("v2"), "demo", src.filePath("demo-1.1.0.koswidget"));
        QVERIFY(!zipBytes.isEmpty());
        const QString zipSha = QString::fromLatin1(QCryptographicHash::hash(zipBytes, QCryptographicHash::Sha256).toHex());

        const auto r2 = WidgetPackages::deployVerifiedArchive(
            "org.example.DemoWidget", "1.1.0", "demo-1.1.0.koswidget",
            zipSha, zipBytes.size(), zipBytes, installRoot, true, "1.0.0", false);
        QCOMPARE(r2.code, QString());
        QCOMPARE(r2.installedVersion, QString("1.1.0"));

        // Reject downgrade outside test mode.
        const auto downgrade = WidgetPackages::deployVerifiedArchive(
            "org.example.DemoWidget", "1.0.0", "demo-1.0.0.tar.gz",
            tarSha, tarBytes.size(), tarBytes, installRoot, true, "1.1.0", false);
        QCOMPARE(downgrade.code, QString("VERSION_CONFLICT"));

        // Allow downgrade when explicitly permitted (test mode).
        const auto testDowngrade = WidgetPackages::deployVerifiedArchive(
            "org.example.DemoWidget", "1.0.0", "demo-1.0.0.tar.gz",
            tarSha, tarBytes.size(), tarBytes, installRoot, true, "1.1.0", true);
        QCOMPARE(testDowngrade.code, QString());

        // Uninstall cleanly removes managed directory.
        const auto removed = WidgetPackages::removeManagedPackage("org.example.DemoWidget", installRoot);
        QCOMPARE(removed.code, QString());
        QVERIFY(!QFileInfo::exists(installRoot + "/org.example.DemoWidget"));
    }

    void rejectsCorruptIncompatibleSymlinkAndExternalPackages()
    {
        QTemporaryDir src;
        QVERIFY(src.isValid());
        const QString installRoot = WidgetPackages::widgetInstallRoot();

        // 1. Wrong SHA-256 -> INTEGRITY_FAILED
        QVERIFY(createValidWidgetSource(src.filePath("ok/pkg"), "org.example.SafeWidget", "1.0.0"));
        const QByteArray okBytes = packTarGz(src.filePath("ok"), "pkg", src.filePath("ok.tar.gz"));
        QVERIFY(!okBytes.isEmpty());
        const auto badHash = WidgetPackages::deployVerifiedArchive(
            "org.example.SafeWidget", "1.0.0", "ok.tar.gz",
            QString(64, '0'), okBytes.size(), okBytes, installRoot, false, "", false);
        QCOMPARE(badHash.code, QString("INTEGRITY_FAILED"));
        QVERIFY(!QFileInfo::exists(installRoot + "/org.example.SafeWidget"));

        // 2. Incompatible sdkVersion -> INVALID_PACKAGE caught by WidgetPackageIndex
        QVERIFY(createValidWidgetSource(src.filePath("bad-sdk/pkg"), "org.example.SafeWidget", "1.0.0", 99));
        const QByteArray badSdkBytes = packTarGz(src.filePath("bad-sdk"), "pkg", src.filePath("bad-sdk.tar.gz"));
        QVERIFY(!badSdkBytes.isEmpty());
        const QString badSdkSha = QString::fromLatin1(QCryptographicHash::hash(badSdkBytes, QCryptographicHash::Sha256).toHex());
        const auto badSdk = WidgetPackages::deployVerifiedArchive(
            "org.example.SafeWidget", "1.0.0", "bad-sdk.tar.gz",
            badSdkSha, badSdkBytes.size(), badSdkBytes, installRoot, false, "", false);
        QCOMPARE(badSdk.code, QString("INVALID_PACKAGE"));
        QVERIFY(badSdk.message.contains("sdkVersion"));

        // 3. Symlink inside archive -> INVALID_PACKAGE
        QVERIFY(createValidWidgetSource(src.filePath("sym/pkg"), "org.example.SafeWidget", "1.0.0"));
        QVERIFY(QFile::link("/etc/passwd", src.filePath("sym/pkg/leak.txt")));
        const QByteArray symBytes = packTarGz(src.filePath("sym"), "pkg", src.filePath("sym.tar.gz"));
        QVERIFY(!symBytes.isEmpty());
        const QString symSha = QString::fromLatin1(QCryptographicHash::hash(symBytes, QCryptographicHash::Sha256).toHex());
        const auto symRes = WidgetPackages::deployVerifiedArchive(
            "org.example.SafeWidget", "1.0.0", "sym.tar.gz",
            symSha, symBytes.size(), symBytes, installRoot, false, "", false);
        QCOMPARE(symRes.code, QString("INVALID_PACKAGE"));

        // 4. Symlinked external install cannot be removed by removeManagedPackage
        QDir().mkpath(installRoot);
        QVERIFY(QFile::link(src.filePath("ok/pkg"), installRoot + "/org.example.ExternalLink"));
        const auto extRemove = WidgetPackages::removeManagedPackage("org.example.ExternalLink", installRoot);
        QCOMPARE(extRemove.code, QString("NOT_MANAGED"));
        QVERIFY(QFileInfo(installRoot + "/org.example.ExternalLink").isSymLink());
    }
};

QTEST_GUILESS_MAIN(WidgetStoreTest)
#include "widget_store.moc"
