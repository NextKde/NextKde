#include "AppCatalog.h"
#include "test_package_fixture.h"
#include <QtTest>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QDateTime>
#include <QFileInfo>
#include <QProcess>
#include <QTemporaryDir>
#include <QLockFile>
#include <QCryptographicHash>
#include <QNetworkProxy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QScopeGuard>

class CatalogTest : public QObject {
    Q_OBJECT
    QTemporaryDir root;
    QString fingerprint;
    QByteArray publicKey;
    QByteArray gpg(const QStringList& args, const QByteArray& input = {})
    {
        QProcess process;
        process.setProgram("gpg");
        process.setArguments(QStringList{"--homedir", root.filePath("gnupg"), "--batch", "--yes", "--pinentry-mode", "loopback", "--passphrase", ""} + args);
        process.start();
        if (!process.waitForStarted(5000)) return {};
        process.write(input); process.closeWriteChannel();
        if (!process.waitForFinished(20000)) { process.kill(); process.waitForFinished(); return {}; }
        return process.exitCode() == 0 ? process.readAllStandardOutput() : QByteArray{};
    }
    bool write(const QString& path, const QByteArray& bytes)
    {
        QDir().mkpath(QFileInfo(path).absolutePath()); QFile file(path);
        return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size();
    }
    QVariantMap catalog(int sequence = 1) const
    {
        const auto now = QDateTime::currentDateTimeUtc();
        return {{"schemaVersion", 1}, {"sourceId", "fixture"}, {"sequence", sequence},
            {"issuedAt", now.addSecs(-60).toString(Qt::ISODate)}, {"expiresAt", now.addDays(1).toString(Qt::ISODate)},
            {"apps", QVariantList{QVariantMap{{"appId", "org.example.Notes"}, {"key", "notes"}, {"format", "flatpak"},
                {"name", QVariantMap{{"en", "Notes"}}}, {"description", QVariantMap{{"en", "A notes app"}}}, {"repository", "Example/Notes"},
                {"manifest", "flatpak-release.json"}, {"status", "active"}}}}};
    }
    QVariantMap widgetCatalog(int sequence = 1, const QByteArray& pkgSha256 = QByteArray(64, 'a'), qint64 pkgSize = 1024) const
    {
        const auto now = QDateTime::currentDateTimeUtc();
        const QByteArray manifestBytes = QJsonDocument(QJsonObject{
            {"schemaVersion", 2},
            {"appId", "org.example.ClockWidget"},
            {"version", "1.0.0"},
            {"package", QJsonObject{
                {"asset", "clock-widget-1.0.0.tar.gz"},
                {"sha256", QString::fromLatin1(pkgSha256)},
                {"size", pkgSize}
            }}
        }).toJson(QJsonDocument::Compact);
        return {{"schemaVersion", 2}, {"sourceId", "fixture"}, {"sequence", sequence},
            {"issuedAt", now.addSecs(-60).toString(Qt::ISODate)}, {"expiresAt", now.addDays(1).toString(Qt::ISODate)},
            {"widgets", QVariantList{QVariantMap{
                {"appId", "org.example.ClockWidget"}, {"key", "clock-widget"}, {"format", "qml-widget"},
                {"name", QVariantMap{{"en", "Clock Widget"}}},
                {"description", QVariantMap{{"en", "A widget plugin"}}},
                {"repository", "Example/ClockWidget"},
                {"manifest", "widget-release.json"},
                {"status", "active"},
                {"release", QVariantMap{
                    {"version", "1.0.0"},
                    {"tag", "v1.0.0"},
                    {"manifest", manifestBytes.toBase64()}
                }}
            }}}};
    }
    QByteArray signature(const QByteArray& bytes) { return gpg({"--armor", "--detach-sign", "--output", "-"}, bytes); }
    bool snapshot(const QVariantMap& value)
    {
        const auto bytes = QJsonDocument::fromVariant(value).toJson();
        const auto sig = signature(bytes);
        return !sig.isEmpty() && write(AppCatalog::stateDirectory() + "/catalogs/fixture.json",
            QJsonDocument::fromVariant(QVariantMap{{"catalog", bytes.toBase64()}, {"signature", sig.toBase64()}}).toJson());
    }
    bool widgetSnapshot(const QVariantMap& value)
    {
        const auto bytes = QJsonDocument::fromVariant(value).toJson();
        const auto sig = signature(bytes);
        return !sig.isEmpty() && write(AppCatalog::stateDirectory() + "/widget-catalogs/fixture.json",
            QJsonDocument::fromVariant(QVariantMap{{"catalog", bytes.toBase64()}, {"signature", sig.toBase64()}}).toJson());
    }
private slots:
    void pageRefreshPolicy()
    {
        const auto now = QDateTime::currentDateTimeUtc();
        auto data = catalog(); data["schemaVersion"] = 2;
        QVariantMap state{{"lastSuccess", now.toString(Qt::ISODate)}, {"error", ""}};
        QVERIFY(!AppCatalog::needsRefresh(data, state, now));
        QVERIFY(AppCatalog::needsRefresh({}, state, now));
        QVERIFY(AppCatalog::needsRefresh(data, {}, now));
        QVERIFY(!AppCatalog::needsRefresh(data, state, now.addSecs(7199)));
        QVERIFY(AppCatalog::needsRefresh(data, state, now.addSecs(7200)));
        QVERIFY(AppCatalog::needsRefresh(data, state, now.addSecs(-60)));
        auto expired = data; expired["expiresAt"] = now.toString(Qt::ISODate);
        QVERIFY(AppCatalog::needsRefresh(expired, state, now));
        // Old clients wrote only lastChecked; new clients preserve successful
        // freshness across failures instead of treating a failed request as fresh.
        QVariantMap legacy{{"lastChecked", now.toString(Qt::ISODate)}, {"error", ""}};
        QVERIFY(!AppCatalog::needsRefresh(data, legacy, now));
        legacy["error"] = "offline";
        QVERIFY(AppCatalog::needsRefresh(data, legacy, now));
        QVERIFY(AppCatalog::needsRefresh(catalog(), state, now));
        state["clientCatalogSchema"] = 2;
        QVERIFY(!AppCatalog::needsRefresh(catalog(), state, now));
        state["lastSuccess"] = now.addSecs(-7200).toString(Qt::ISODate);
        state["lastChecked"] = now.toString(Qt::ISODate);
        state["error"] = "offline";
        QVERIFY(AppCatalog::needsRefresh(data, state, now));
    }
    void initTestCase()
    {
        QVERIFY(root.isValid());
        qputenv("XDG_CONFIG_HOME", root.filePath("config").toUtf8());
        qputenv("XDG_STATE_HOME", root.filePath("state").toUtf8());
        QVERIFY(QDir().mkpath(root.filePath("gnupg")));
        QVERIFY(QFile::setPermissions(root.filePath("gnupg"), QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));
        gpg({"--quick-generate-key", "Catalog Test <test@example.invalid>", "ed25519", "sign", "1d"});
        const auto listing = gpg({"--with-colons", "--list-keys"});
        for (const auto& line : listing.split('\n')) if (line.startsWith("fpr:")) { fingerprint = QString::fromLatin1(line.split(':').value(9)); break; }
        QVERIFY2(!fingerprint.isEmpty(), "The VM test environment requires gpg and gpgv");
        publicKey = gpg({"--export", fingerprint});
        QVERIFY(!publicKey.isEmpty());
        QVERIFY(write(root.filePath("public.gpg"), publicKey));
        const QVariantMap source{{"id", "fixture"}, {"repository", "Example/catalog"},
            {"fingerprint", fingerprint}, {"publicKey", publicKey.toBase64()}};
        QVERIFY(write(root.filePath("config/kos-settings/app-sources-fixture.json"),
            QJsonDocument::fromVariant(source).toJson()));
    }
    void pinnedIconValidationAndCache()
    {
        const auto png = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a9sAAAAASUVORK5CYII=");
        const auto digest = QString::fromLatin1(QCryptographicHash::hash(png, QCryptographicHash::Sha256).toHex());
        QVariantMap icon{{"url", "https://raw.githubusercontent.com/Example/catalog/" + QString(40, 'a') + "/icons/org.example.Notes.png"},
            {"sha256", digest}, {"size", png.size()}};
        auto data = catalog(); auto entry = data.value("apps").toList().first().toMap(); entry["icon"] = icon;
        data["apps"] = QVariantList{entry};
        QCOMPARE(AppCatalog::validateUpdate(data, {}, "fixture"), QString());
        QVERIFY(AppCatalog::iconFile(entry).isEmpty());
        const auto path = AppCatalog::stateDirectory() + "/icons/" + digest + ".png";
        QVERIFY(write(path, png)); QVERIFY(!AppCatalog::iconFile(entry).isEmpty());
        QVERIFY(write(path, png + "changed")); QVERIFY(AppCatalog::iconFile(entry).isEmpty());
        icon["url"] = "https://raw.githubusercontent.com/Example/catalog/main/icons/org.example.Notes.png";
        entry["icon"] = icon; data["apps"] = QVariantList{entry};
        QVERIFY(!AppCatalog::validateUpdate(data, {}, "fixture").isEmpty());
        entry.remove("icon"); data["apps"] = QVariantList{entry}; data["schemaVersion"] = 2;
        QVERIFY(!AppCatalog::validateUpdate(data, {}, "fixture").isEmpty());
        entry["release"] = QVariant(); data["apps"] = QVariantList{entry};
        QCOMPARE(AppCatalog::validateUpdate(data, {}, "fixture"), QString());
    }
    void catalogArtworkChangesKeepReadyImagesUntilEachReplacementIsValid()
    {
        QFile config(root.filePath("config/kos-settings/app-sources-fixture.json"));
        QVERIFY(config.open(QIODevice::ReadOnly));
        const auto original = config.readAll(); config.close();
        const auto oldProxy = QNetworkProxy::applicationProxy();
        const auto restore = qScopeGuard([&] {
            write(config.fileName(), original);
            QNetworkProxy::setApplicationProxy(oldProxy);
        });
        const QVariantMap source{{"id", "fixture"}, {"repository", "Example/catalog"},
            {"fingerprint", fingerprint}, {"publicKey", publicKey.toBase64()}};
        const auto configure = [&](const QVariantMap& value) {
            return write(config.fileName(), QJsonDocument::fromVariant(value).toJson());
        };
        QVERIFY(configure(source));
        const auto oldPng = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGO4syXqPwAHRALqley9cAAAAABJRU5ErkJggg==");
        const auto notesPng = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4etb8PwAHrQL5SFUfbwAAAABJRU5ErkJggg==");
        const auto weatherPng = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPwXnrnPwAF1wLMuXhX7QAAAABJRU5ErkJggg==");
        const auto icon = [](const QString& id, const QByteArray& png) {
            return QVariantMap{{"url", "https://raw.githubusercontent.com/Example/catalog/" + QString(40, 'a') + "/icons/" + id + ".png"},
                {"sha256", QString::fromLatin1(QCryptographicHash::hash(png, QCryptographicHash::Sha256).toHex())}, {"size", png.size()}};
        };
        const auto path = [](const QVariantMap& metadata) {
            return AppCatalog::stateDirectory() + "/icons/" + metadata.value("sha256").toString() + ".png";
        };
        auto data = catalog(100); data["schemaVersion"] = 2;
        auto notes = data.value("apps").toList().first().toMap();
        notes["release"] = QVariant(); notes["icon"] = icon("org.example.Notes", oldPng);
        auto weather = notes;
        weather["appId"] = "org.example.Weather"; weather["key"] = "weather";
        weather["icon"] = icon("org.example.Weather", oldPng);
        data["apps"] = QVariantList{notes, weather};
        QVERIFY(snapshot(data));
        const auto oldPath = path(notes.value("icon").toMap());
        const auto oldUrl = QUrl::fromLocalFile(oldPath).toString();
        QVERIFY(write(oldPath, oldPng));
        const auto fresh = [] {
            return QVariantMap{{"lastSuccess", QDateTime::currentDateTimeUtc().toString(Qt::ISODate)}, {"error", ""}};
        };
        QVERIFY(AppCatalog::writeState("source-fixture", fresh()));
        QCOMPARE(AppCatalog::refresh([] { return false; }, true), QString());

        data["sequence"] = 101;
        notes["icon"] = icon("org.example.Notes", notesPng);
        weather["icon"] = icon("org.example.Weather", weatherPng);
        data["apps"] = QVariantList{notes, weather};
        QVERIFY(snapshot(data));
        const auto displayed = [](const QString& id) { return AppCatalog::iconFile(AppCatalog::find(id)); };
        QCOMPARE(displayed("org.example.Notes"), oldUrl);
        QCOMPARE(displayed("org.example.Weather"), oldUrl);
        QCOMPARE(AppCatalog::readState("last-icons-fixture").value("icons").toMap().size(), 2);

        // A retained image must not make a missing replacement look downloaded.
        QTcpServer proxy; QVERIFY(proxy.listen(QHostAddress::LocalHost));
        QNetworkProxy::setApplicationProxy(QNetworkProxy(QNetworkProxy::HttpProxy, "127.0.0.1", proxy.serverPort()));
        QByteArray requests;
        connect(&proxy, &QTcpServer::newConnection, this, [&] {
            auto socket = proxy.nextPendingConnection();
            connect(socket, &QTcpSocket::readyRead, socket, [&, socket] {
                requests += socket->readAll();
                socket->write("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                socket->disconnectFromHost();
            });
        });
        QVERIFY(AppCatalog::writeState("source-fixture", fresh()));
        QCOMPARE(AppCatalog::refresh([] { return false; }, true), QString());
        QVERIFY(requests.contains("raw.githubusercontent.com"));
        QVERIFY(!requests.contains("api.github.com"));
        QCOMPARE(displayed("org.example.Weather"), oldUrl);
        const auto notesPath = path(notes.value("icon").toMap());
        const auto weatherPath = path(weather.value("icon").toMap());
        QVERIFY(write(notesPath, notesPng));
        QCOMPARE(displayed("org.example.Notes"), QUrl::fromLocalFile(notesPath).toString());
        QCOMPARE(displayed("org.example.Weather"), oldUrl);
        QVERIFY(write(weatherPath, weatherPng + "incomplete"));
        QCOMPARE(displayed("org.example.Weather"), oldUrl);

        const auto weatherEntry = AppCatalog::find("org.example.Weather");
        auto unrelated = weatherEntry;
        unrelated["appId"] = "org.example.Other";
        QVERIFY(AppCatalog::iconFile(unrelated).isEmpty());
        unrelated = weatherEntry; unrelated["sourceId"] = "unrelated";
        QVERIFY(AppCatalog::iconFile(unrelated).isEmpty());
        unrelated = weatherEntry; unrelated.remove("icon");
        QVERIFY(AppCatalog::iconFile(unrelated).isEmpty());
        auto changedTrust = source; changedTrust["fingerprint"] = QString(40, 'f');
        QVERIFY(configure(changedTrust));
        QVERIFY(AppCatalog::iconFile(weatherEntry).isEmpty());
        QVERIFY(configure(source));
        QCOMPARE(displayed("org.example.Weather"), oldUrl);
        QVERIFY(write(oldPath, oldPng + "corrupt"));
        QVERIFY(displayed("org.example.Weather").isEmpty());
        QCOMPARE(displayed("org.example.Notes"), QUrl::fromLocalFile(notesPath).toString());
        QVERIFY(write(oldPath, oldPng));
        QVERIFY(write(weatherPath, weatherPng));
        QCOMPARE(displayed("org.example.Weather"), QUrl::fromLocalFile(weatherPath).toString());
    }
    void freshCatalogOnlyRetriesMissingIcons()
    {
        QFile config(root.filePath("config/kos-settings/app-sources-fixture.json"));
        QVERIFY(config.open(QIODevice::ReadOnly));
        const auto original = config.readAll(); config.close();
        const auto oldProxy = QNetworkProxy::applicationProxy();
        const auto restore = qScopeGuard([&] {
            write(config.fileName(), original);
            QNetworkProxy::setApplicationProxy(oldProxy);
        });
        QVERIFY(write(config.fileName(), QJsonDocument::fromVariant(QVariantMap{
            {"id", "fixture"}, {"repository", "Example/catalog"}, {"fingerprint", fingerprint},
            {"publicKey", publicKey.toBase64()}}).toJson()));
        const auto png = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a9sAAAAASUVORK5CYII=");
        const auto digest = QString::fromLatin1(QCryptographicHash::hash(png, QCryptographicHash::Sha256).toHex());
        auto data = catalog(); data["schemaVersion"] = 2;
        auto entry = data.value("apps").toList().first().toMap();
        entry["release"] = QVariant();
        entry["icon"] = QVariantMap{{"url", "https://raw.githubusercontent.com/Example/catalog/" + QString(40, 'a') + "/icons/org.example.Notes.png"},
            {"size", png.size()}, {"sha256", digest}};
        data["apps"] = QVariantList{entry};
        QVERIFY(snapshot(data));
        const auto path = AppCatalog::stateDirectory() + "/icons/" + digest + ".png";
        QFile::remove(path);
        const QVariantMap fresh{{"lastSuccess", QDateTime::currentDateTimeUtc().toString(Qt::ISODate)}, {"error", ""}};
        QVERIFY(AppCatalog::writeState("source-fixture", fresh));
        QTcpServer proxy; QVERIFY(proxy.listen(QHostAddress::LocalHost));
        QNetworkProxy::setApplicationProxy(QNetworkProxy(QNetworkProxy::HttpProxy, "127.0.0.1", proxy.serverPort()));
        QByteArray requests;
        connect(&proxy, &QTcpServer::newConnection, this, [&] {
            auto socket = proxy.nextPendingConnection();
            connect(socket, &QTcpSocket::readyRead, socket, [&, socket] {
                requests += socket->readAll();
                socket->write("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                socket->disconnectFromHost();
            });
        });
        int catalogFetches = 0;
        const auto onCatalogFetch = [&] { ++catalogFetches; };
        QCOMPARE(AppCatalog::refresh([] { return false; }, true, onCatalogFetch), QString());
        QCOMPARE(catalogFetches, 0);
        QVERIFY(requests.contains("raw.githubusercontent.com"));
        QVERIFY(!requests.contains("api.github.com"));
        QVERIFY(AppCatalog::iconFile(entry).isEmpty());
        QVERIFY(AppCatalog::find("org.example.Notes").value("active").toBool());
        const auto firstRequests = requests;
        QCOMPARE(AppCatalog::refresh([] { return false; }, true), QString());
        QCOMPARE(requests, firstRequests); // Failed artwork is throttled too.
        QVERIFY(write(path, png));
        QVERIFY(AppCatalog::writeState("source-fixture", fresh));
        QCOMPARE(AppCatalog::refresh([] { return false; }, true), QString());
        QCOMPARE(requests, firstRequests); // Valid cached bytes require no download.
        QVERIFY(!AppCatalog::iconFile(entry).isEmpty());
        auto stale = fresh;
        stale["lastSuccess"] = QDateTime::currentDateTimeUtc().addSecs(-7200).toString(Qt::ISODate);
        QVERIFY(AppCatalog::writeState("source-fixture", stale));
        bool inventoryCanLockContext = false;
        QVERIFY(!AppCatalog::refresh([] { return false; }, true, [&] {
            onCatalogFetch();
            QLockFile inventory(AppCatalog::contextLockPath(false));
            inventoryCanLockContext = inventory.tryLock(0);
        }).isEmpty());
        QCOMPARE(catalogFetches, 1);
        QVERIFY(inventoryCanLockContext);
        QVERIFY(requests.contains("api.github.com"));
    }
    void githubBoundaries()
    {
        QVERIFY(AppCatalog::githubRepository("third-party/notes"));
        QVERIFY(!AppCatalog::githubRepository("https://github.com/third-party/notes"));
        QVERIFY(!AppCatalog::githubRepository("../notes"));
        QVERIFY(AppCatalog::githubUrl(QUrl("https://github.com/third-party/notes/releases/download/v1.0.0/app.flatpak"), "third-party/notes", false));
        QVERIFY(!AppCatalog::githubUrl(QUrl("https://github.com/attacker/notes/releases/download/v1.0.0/app.flatpak"), "third-party/notes", false));
        QVERIFY(!AppCatalog::githubUrl(QUrl("https://raw.githubusercontent.com/third-party/notes/main/app.flatpak"), "third-party/notes", false));
        QVERIFY(!AppCatalog::githubUrl(QUrl("https://release-assets.githubusercontent.com/file"), "third-party/notes", false));
        QVERIFY(AppCatalog::githubUrl(QUrl("https://release-assets.githubusercontent.com/file"), "third-party/notes", true));
    }
    void signatureIsMandatoryForDirectory()
    {
        const QByteArray bytes = "a directory";
        const auto sig = signature(bytes);
        QVERIFY(AppCatalog::verify(bytes, sig, publicKey, fingerprint));
        QVERIFY(!AppCatalog::verify(bytes + "tampered", sig, publicKey, fingerprint));
        QVERIFY(!AppCatalog::verify(bytes, {}, publicKey, fingerprint));
        QVERIFY(!AppCatalog::verify(bytes, sig, publicKey, QString(40, '0')));
    }
    void rollbackAndExpiry()
    {
        const auto first = catalog(2);
        QVERIFY(AppCatalog::validateUpdate(first, {}, "fixture").isEmpty());
        QVERIFY(AppCatalog::validateUpdate(first, first, "fixture").isEmpty());
        QVERIFY(!AppCatalog::validateUpdate(catalog(1), first, "fixture").isEmpty());
        auto changed = first; changed["apps"] = QVariantList{};
        QVERIFY(!AppCatalog::validateUpdate(changed, first, "fixture").isEmpty());
        auto expired = catalog(3); expired["issuedAt"] = QDateTime::currentDateTimeUtc().addDays(-2).toString(Qt::ISODate);
        expired["expiresAt"] = QDateTime::currentDateTimeUtc().addDays(-1).toString(Qt::ISODate);
        QVERIFY(!AppCatalog::validateUpdate(expired, first, "fixture").isEmpty());
    }
    void signedDirectoryAddsUnsignedDeveloperEntry()
    {
        QVERIFY(snapshot(catalog()));
        const auto app = AppCatalog::find("org.example.Notes");
        QVERIFY(app.value("active").toBool());
        QVERIFY(app.value("publisher").toMap().isEmpty());
        QCOMPARE(app.value("repository").toString(), QString("Example/Notes"));
    }
    void malformedLocalizationAndCommands()
    {
        for (const auto& change : QVariantList{
                 QVariantMap{{"name", QVariantMap{{"zh-CN", "笔记"}}}},
                 QVariantMap{{"description", QVariantMap{{"en", 42}}}},
                 QVariantMap{{"name", QVariantMap{{"en", "bad\nname"}}}},
                 QVariantMap{{"command", "sh installer"}},
                 QVariantMap{{"publisher", "invalid"}}}) {
            auto value = catalog();
            auto entry = value.value("apps").toList().first().toMap();
            entry.insert(change.toMap());
            value["apps"] = QVariantList{entry};
            QVERIFY(!AppCatalog::validateUpdate(value, {}, "fixture").isEmpty());
        }
    }
    void withdrawalKeepsReceiptWithoutAuthorizingUpdate()
    {
        QVERIFY(snapshot(catalog()));
        const auto entry = AppCatalog::find("org.example.Notes");
        QVERIFY(AppCatalog::recordInstallation("org.example.Notes", {{"entry", entry}, {"sourceId", "fixture"}, {"commit", QString(64, 'a')}}));
        auto next = catalog(2); next["apps"] = QVariantList{};
        QVERIFY(snapshot(next));
        const auto withdrawn = AppCatalog::find("org.example.Notes");
        QVERIFY(!withdrawn.isEmpty());
        QVERIFY(!withdrawn.value("active").toBool());
        QCOMPARE(withdrawn.value("status").toString(), QString("withdrawn"));
    }
    void uninstallForgetsOwnershipButKeepsCatalogHistory()
    {
        auto withdrawn = catalog(2);
        withdrawn["apps"] = QVariantList{};
        QVERIFY(snapshot(withdrawn));
        const auto path = AppCatalog::stateDirectory() + "/catalogs/fixture.json";
        QFile file(path); QVERIFY(file.open(QIODevice::ReadOnly));
        const auto history = file.readAll(); file.close();
        QVERIFY(!AppCatalog::receipt("org.example.Notes").isEmpty());
        QVERIFY(!AppCatalog::find("org.example.Notes").value("active").toBool());
        QVERIFY(!AppCatalog::forgetInstallation("../invalid"));
        QVERIFY(AppCatalog::forgetInstallation("org.example.Notes"));
        QVERIFY(AppCatalog::receipt("org.example.Notes").isEmpty());
        QVERIFY(AppCatalog::find("org.example.Notes").isEmpty());
        QVERIFY(file.open(QIODevice::ReadOnly));
        QCOMPARE(file.readAll(), history); file.close();
        QVERIFY(AppCatalog::forgetInstallation("org.example.Notes"));
    }
    void tamperedCacheCannotAuthorizeInstall()
    {
        QVERIFY(snapshot(catalog(3)));
        const auto path = AppCatalog::stateDirectory() + "/catalogs/fixture.json";
        QFile file(path); QVERIFY(file.open(QIODevice::ReadOnly));
        auto envelope = QJsonDocument::fromJson(file.readAll()).object().toVariantMap(); file.close();
        auto changed = catalog(4); changed["sourceId"] = "attacker";
        envelope["catalog"] = QJsonDocument::fromVariant(changed).toJson().toBase64();
        QVERIFY(write(path, QJsonDocument::fromVariant(envelope).toJson()));
        QVERIFY(!AppCatalog::find("org.example.Notes").value("active").toBool());
    }
    void developerAppsKeepTheOfficialCatalogAndMultipleEntries()
    {
        const auto restore = qScopeGuard([] { AppCatalog::setDevelopmentEnabled(false); });
        QVERIFY(snapshot(catalog(5)));
        const auto normal = AppCatalog::find("org.example.Notes", false);
        QVERIFY(normal.value("active").toBool());
        const auto normalDigest = AppCatalog::entryDigest(normal);
        QVERIFY(!AppCatalog::saveTestPackage(testPackageFields(root.path())).isEmpty());
        QCOMPARE(AppCatalog::setDevelopmentEnabled(true), QString());
        const auto invalid = testPackageFields(root.path(), {{"releaseUrl", "https://example.com/notes.flatpak"}});
        QVERIFY(!AppCatalog::saveTestPackage(invalid).isEmpty());
        QCOMPARE(AppCatalog::saveTestPackage(testPackageFields(root.path())), QString());
        QCOMPARE(AppCatalog::saveTestPackage(testPackageFields(root.path(), {{"appId", "org.example.Other"}})), QString());
        QCOMPARE(AppCatalog::apps(true).size(), 2);
        const auto test = AppCatalog::find("org.example.Notes", true);
        QVERIFY(test.value("active").toBool());
        QCOMPARE(test.value("sourceId").toString(), QString("local-test"));
        QCOMPARE(test.value("appId"), normal.value("appId"));
        QCOMPARE(test.value("release").toMap().value("version").toString(), QString("1.0.0-rc.1"));
        QVERIFY(test.value("publisher").toMap().isEmpty());
        QVERIFY(!AppCatalog::iconFile(test).isEmpty());
        const auto testDigest = AppCatalog::entryDigest(test);
        const auto replacement = testPackageFields(root.path(), {{"version", "1.0.0-rc.2"}});
        {
            QLockFile operation(AppCatalog::contextLockPath(true)); QVERIFY(operation.tryLock(0));
            QCOMPARE(AppCatalog::setDevelopmentEnabled(false), QString("BUSY"));
            QCOMPARE(AppCatalog::saveTestPackage(replacement), QString("BUSY"));
        }
        QCOMPARE(AppCatalog::saveTestPackage(replacement), QString());
        QVERIFY(AppCatalog::entryDigest(AppCatalog::find("org.example.Notes", true)) != testDigest);
        QCOMPARE(AppCatalog::find("org.example.Notes", false), normal);
        QCOMPARE(AppCatalog::entryDigest(normal), normalDigest);
        QCOMPARE(AppCatalog::setDevelopmentEnabled(false), QString());
        QVERIFY(AppCatalog::apps(true).isEmpty());
        QCOMPARE(AppCatalog::find("org.example.Notes", false), normal);
        QCOMPARE(AppCatalog::setDevelopmentEnabled(true), QString());
        QCOMPARE(AppCatalog::apps(true).size(), 2);
    }
    void widgetCatalogValidationIsolationAndTestMode()
    {
        QVERIFY(snapshot(catalog(10)));
        const auto validWidgets = widgetCatalog(1);
        QCOMPARE(AppCatalog::validateWidgetUpdate(validWidgets, {}, "fixture"), QString());
        QVERIFY(widgetSnapshot(validWidgets));

        // Apps and widgets remain isolated from each other.
        QCOMPARE(AppCatalog::find("org.example.ClockWidget"), QVariantMap{});
        const auto found = AppCatalog::findWidget("org.example.ClockWidget");
        QCOMPARE(found.value("appId").toString(), QString("org.example.ClockWidget"));
        QVERIFY(found.value("active").toBool());
        QCOMPARE(AppCatalog::findWidget("org.example.Notes"), QVariantMap{});

        // Reject rollback, expired catalog, wrong format, or unsafe asset names.
        QVERIFY(!AppCatalog::validateWidgetUpdate(widgetCatalog(0), validWidgets, "fixture").isEmpty());
        auto wrongFormat = validWidgets;
        auto entry = wrongFormat.value("widgets").toList().first().toMap();
        entry["format"] = "flatpak";
        wrongFormat["widgets"] = QVariantList{entry};
        QVERIFY(!AppCatalog::validateWidgetUpdate(wrongFormat, {}, "fixture").isEmpty());

        auto badAsset = validWidgets;
        entry = badAsset.value("widgets").toList().first().toMap();
        auto release = entry.value("release").toMap();
        release["manifest"] = QJsonDocument(QJsonObject{
            {"schemaVersion", 2},
            {"appId", "org.example.ClockWidget"},
            {"version", "1.0.0"},
            {"package", QJsonObject{
                {"asset", "clock-widget.sh"},
                {"sha256", QString(64, 'a')},
                {"size", 1024}
            }}
        }).toJson(QJsonDocument::Compact).toBase64();
        entry["release"] = release;
        badAsset["widgets"] = QVariantList{entry};
        QVERIFY(!AppCatalog::validateWidgetUpdate(badAsset, {}, "fixture").isEmpty());

        // Widget receipts stay separate from app receipts and apps().
        QVERIFY(AppCatalog::recordWidgetInstallation("org.example.ClockWidget", {{"entry", found}, {"sourceId", "fixture"}, {"version", "1.0.0"}}));
        QVERIFY(AppCatalog::receipt("org.example.ClockWidget").isEmpty());
        QCOMPARE(AppCatalog::widgetReceipt("org.example.ClockWidget").value("version").toString(), QString("1.0.0"));
        for (const auto& app : AppCatalog::apps())
            QVERIFY(app.toMap().value("appId").toString() != QLatin1String("org.example.ClockWidget"));
        QVERIFY(AppCatalog::forgetWidgetInstallation("org.example.ClockWidget"));
        QVERIFY(AppCatalog::widgetReceipt("org.example.ClockWidget").isEmpty());

        const auto restore = qScopeGuard([] { AppCatalog::setDevelopmentEnabled(false); });
        QCOMPARE(AppCatalog::setDevelopmentEnabled(true), QString());
        QCOMPARE(AppCatalog::findWidget("org.example.ClockWidget"), found);
    }
};
QTEST_GUILESS_MAIN(CatalogTest)
#include "catalog.moc"
