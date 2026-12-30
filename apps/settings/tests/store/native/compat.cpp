// Exercise each unmodified released/baseline parser with its own registry,
// Flatpak discovery implementation and empty user profile.
#include "IndependentAppRegistry.h"
#include "FlatpakRelease.h"
#include "../https_fixture.h"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSysInfo>

namespace {
QByteArray load(const QString &name)
{
    QFile f(QDir::homePath() + '/' + name);
    return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray{};
}

bool refresh(ReleaseHttpsFixture &server, const QString &tag)
{
    QVariantList assets;
    for (const auto *name : {"catalog.json", "catalog.json.sig"}) {
        const QString url = "https://github.com/Example/Catalog/releases/download/" + tag + '/' + name;
        assets.append(QVariantMap{{"name", name}, {"browser_download_url", url}});
    }
    const QVariantMap metadata{{"draft", false}, {"prerelease", false}, {"tag_name", tag}, {"assets", assets}};
    const int initial = server.requests;
    server.responses.append({200, QJsonDocument::fromVariant(metadata).toJson()});
    server.responses.append({200, load(tag + ".json")});
    server.responses.append({200, load(tag + ".sig")});
    const auto error = AppCatalog::refresh([] { return false; }, false);
    if (!error.isEmpty()) qWarning() << error;
    return error.isEmpty() && server.requests == initial + 3
        && server.requestLines.at(initial).startsWith("GET /repos/Example/Catalog/releases/latest ")
        && server.requestLines.at(initial + 1).startsWith("GET /Example/Catalog/releases/download/" + tag + "/catalog.json ")
        && server.requestLines.at(initial + 2).startsWith("GET /Example/Catalog/releases/download/" + tag + "/catalog.json.sig ");
}
}

int main(int argc, char **argv)
{
    QCoreApplication application(argc, argv);
    const QSslCertificate cert(load("cert.pem"));
    const QSslKey key(load("key.pem"), QSsl::Rsa);
    if (cert.isNull() || key.isNull() || !QSslSocket::supportsSsl()) return 10;
    auto trust = QSslConfiguration::defaultConfiguration();
    trust.setCaCertificates({cert});
    QSslConfiguration::setDefaultConfiguration(trust);
    ReleaseHttpsFixture server(cert, key);
    if (!server.isListening()) { qWarning() << server.errorString(); return 11; }
    if (!refresh(server, "previous")) return 12;
    const auto prior = IndependentAppRegistry::find("nkmonitor");
    if (!prior || prior->entry.value("release").toMap().value("version") != "0.1.0") return 13;
    const auto oldMail = IndependentAppRegistry::find("nkmail");
    if (!oldMail || oldMail->entry.value("release").toMap().value("version") != "0.1.0") return 14;
    if (!refresh(server, "mixed")) return 15;
    const auto native = AppCatalog::find("org.nextkde.NkMonitor");
    if (!native.value("active").toBool() || native.value("format") != "native-bundle") return 16;
    if (IndependentAppRegistry::find("nkmonitor") || IndependentAppRegistry::find("org.nextkde.NkMonitor")) return 17;
    const auto flatpak = IndependentAppRegistry::find("nkmail");
    if (!flatpak || flatpak->appId != "org.nextkde.NkMail" || !flatpak->entry.value("active").toBool()) return 18;
    int active = 0;
    for (const auto &app : IndependentAppRegistry::apps()) {
        if (app.entry.value("format") != "flatpak") return 19;
        active += app.entry.value("active").toBool();
    }
    if (active != 7) return 20;
    const QString arch = QSysInfo::currentCpuArchitecture() == "arm64" ? "aarch64" : QSysInfo::currentCpuArchitecture();
    const auto selected = FlatpakRelease::discover(flatpak->appId, arch, [] { return false; }, {});
    if (!selected.value("code").toString().isEmpty()) { qWarning() << selected.value("code"); return 21; }
    bool valid = false;
    const bool newer = FlatpakRelease::compareVersions(selected.value("version").toString(),
        oldMail->entry.value("release").toMap().value("version").toString(), &valid) > 0;
    if (!valid || !newer || selected.value("version") != "0.1.3" || selected.value("commit").toString().size() != 64
        || selected.value("asset") != "org.nextkde.NkMail-0.1.3-" + arch + ".flatpak") return 22;
    if (FlatpakRelease::configured("org.nextkde.NkMonitor") || server.requests != 6) return 23;
    qInfo() << "Two signed refreshes, 7 active Flatpaks, NkMail 0.1.0 -> 0.1.3" << arch
            << "and no native app dispatched via Flatpak";
    return 0;
}
