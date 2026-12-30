#include "NativeInstall.h"
#include <QDir>
#include <QFile>
#include <QLockFile>
#include <QSet>
#include <QVersionNumber>

namespace NativeBundle {
namespace {
void compatible(const QVariantMap &installed, const Selection &pkg, const QVariantMap &entry)
{
    if (installed.isEmpty()) return;
    require(installed.value("sourceId") == pkg.source && installed.value("repository") == pkg.repository
        && installed.value("signer") == pkg.signer && installed.value("key") == entry.value("key")
        && installed.value("arch") == pkg.arch, "NATIVE_ORIGIN",
        "The installed application's source, signing identity or architecture differs.");
    const auto current = QVersionNumber::fromString(installed.value("version").toString());
    const auto candidate = QVersionNumber::fromString(pkg.version);
    require(candidate >= current, "NATIVE_DOWNGRADE", "A lower version cannot replace the installed version.");
    if (candidate == current)
        require(pkg.digest == installed.value("sha256") && sha256(pkg.manifest) == installed.value("manifestSha256"),
                "NATIVE_REPLACEMENT", "The approved bytes have changed without a version increase.");
    else
        require(pkg.digest != installed.value("sha256"), "NATIVE_REPLACEMENT", "A different release reuses the installed archive.");
}

QVariantMap plan(const QVariantMap &entry, const QString &action, const Installation &app,
                 const QVariantMap &prior, Selection *out)
{
    const bool removal = action == "uninstall";
    require((action == "install" && prior.isEmpty()) || ((action == "update" || removal) && !prior.isEmpty()),
            "PLAN_CHANGED", "The installation has changed or this operation does not apply.");
    Selection pkg;
    if (!removal) {
        pkg = selection(entry);
        compatible(prior, pkg, entry);
        require(prior.value("version") != pkg.version, "NATIVE_CURRENT", "This version is already installed.");
        pkg.verifyPublisher();
        app.ensureSpace(pkg.installed);
    }
    if (out) *out = pkg;
    const auto version = removal ? prior.value("version").toString() : pkg.version;
    const QVariantMap item{{"role","application"}, {"action",action}, {"name",app.id},
        {"ref",app.id}, {"version",version}, {"downloadBytes",pkg.bytes}, {"installedBytes",pkg.installed}};
    QVariantMap result{{"format","native-bundle"}, {"appId",app.id}, {"operation",action},
        {"version",version}, {"previousVersion",prior.value("version").toString()},
        {"architecture",architecture()}, {"abi","glibc-2.34-qt-6.8"},
        {"repository",entry.value("repository")}, {"sourceId",entry.value("sourceId")},
        {"publisher",removal ? prior.value("signer").toString() : pkg.signer},
        {"unsandboxed",true}, {"otherDesktop",app.otherDesktop()},
        {"operationSet",QVariantList{item}}, {"downloadBytes",pkg.bytes}, {"installedBytes",pkg.installed},
        {"sha256",removal ? prior.value("sha256").toString() : pkg.digest},
        {"revision",removal ? prior.value("revision").toString() : pkg.revision}};
    result["planId"] = sha256(canonical({{"plan",result}, {"prior",prior},
        {"entry",AppCatalog::entryDigest(entry)}, {"desktop",app.desktop}, {"root",app.root}}));
    return result;
}

QByteArray download(const Selection &pkg, const AppCatalog::Cancelled &cancelled)
{
    checkpoint(cancelled);
#ifdef KOS_NATIVE_TEST_FIXTURES
    // This non-installed test executable substitutes only transport; real
    // catalog, manifest, hash, signature and installer checks still run.
    QFile fixture(QDir::homePath() + "/test-assets/" + pkg.asset);
    require(fixture.open(QIODevice::ReadOnly), "NATIVE_DOWNLOAD", "Missing test archive.");
    return fixture.read(pkg.bytes + 1);
#else
    QString error;
    const auto bytes = AppCatalog::fetch(pkg.url(), pkg.repository, pkg.bytes, &error, cancelled);
    checkpoint(cancelled);
    require(error.isEmpty(), "NATIVE_DOWNLOAD", error);
    return bytes;
#endif
}
}

QVariantList entries()
{
    QVariantList result;
    QSet<QString> present;
    for (const auto &item : AppCatalog::apps(false)) {
        const auto entry = item.toMap();
        if (!handles(entry)) continue;
        present.insert(entry.value("appId").toString());
        result.append(entry);
    }
    // A removed source or a return to another format must not strand the
    // native copy. Local receipts can only enable open and removal.
    const QDir root(QDir::homePath() + "/.local/share/nextkde-apps");
    for (const auto &id : root.entryList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks)) {
        if (!idValid(id) || present.contains(id)) continue;
        try {
            const auto r = Installation(id).inspect();
            if (r.isEmpty()) continue;
            result.append(QVariantMap{{"format","native-bundle"}, {"appId",id}, {"key",r.value("key")},
                {"repository",r.value("repository")}, {"sourceId",r.value("sourceId")},
                {"active",false}, {"status","withdrawn"}, {"orphan",true},
                {"name",QVariantMap{{"en",r.value("label")}}}});
        } catch (const Failure &) { /* Never adopt an external directory. */ }
    }
    return result;
}

QVariantMap find(const QString &id)
{
    if (id.isEmpty() || AppCatalog::testMode()) return {};
    QVariantMap byKey;
    bool ambiguous = false;
    for (const auto &item : entries()) {
        const auto entry = item.toMap();
        if (entry.value("appId") == id) return entry;
        if (entry.value("key") == id) {
            ambiguous |= !byKey.isEmpty();
            byKey = entry;
        }
    }
    return ambiguous ? QVariantMap{} : byKey;
}

QVariantMap inventory(const QVariantMap &entry)
{
    const auto id = entry.value("appId").toString();
    QVariantMap state{{"appId",id},{"format","native-bundle"},{"known",false},{"statusKnown",false},
        {"installed",false},{"managed",false},{"canOpen",false},{"updateAvailable",false},
        {"canCheckUpdates",false},{"available",false},{"version",""},{"latestVersion",""},
        {"busy",false},{"code",""},{"message",""}};
    try {
        const Installation app(id);
        const auto prior = app.inspect();
        const bool installed = !prior.isEmpty();
        state["known"] = state["statusKnown"] = true;
        state["installed"] = state["managed"] = installed;
        state["version"] = prior.value("version").toString();
        state["receipt"] = prior;
        state["qtVersion"] = hostQtVersion();
        if (installed) checkHostAbi();
        state["otherDesktop"] = app.otherDesktop();
        state["canOpen"] = installed && prior.value("arch") == architecture()
            && entry.value("status") != "revoked" && !entry.value("conflict").toBool();
        if (!entry.value("active").toBool()) return state;
        const auto pkg = selection(entry);
        compatible(prior, pkg, entry);
        pkg.verifyPublisher();
        state["latestVersion"] = pkg.version;
        state["available"] = true;
        state["canCheckUpdates"] = installed;
        state["updateAvailable"] = installed && pkg.version != prior.value("version");
        state["sha256"] = pkg.digest;
        state["downloadBytes"] = pkg.bytes;
        state["architecture"] = pkg.arch;
    } catch (const Failure &e) {
        state["code"] = e.code;
        state["message"] = e.message;
    }
    return state;
}

QVariantMap prepare(const QString &id, const QString &action)
{
    try {
        const auto entry = find(id);
        require(handles(entry), "NATIVE_UNAVAILABLE", "Unknown native application.");
        const Installation app(entry.value("appId").toString());
        return {{"plan",plan(entry, action, app, app.inspect(true), nullptr)}};
    } catch (const Failure &e) { return e.result(); }
}

QVariantMap execute(const QString &id, const QString &action, const QString &planId,
                    const AppCatalog::Cancelled &cancelled)
{
    try {
        checkpoint(cancelled);
        const auto entry = find(id);
        require(handles(entry), "NATIVE_UNAVAILABLE", "Unknown native application.");
        const Installation app(entry.value("appId").toString());
        require(QDir().mkpath(AppCatalog::stateDirectory()), "NATIVE_IO", "Cannot access the application state directory.");
        QLockFile lock(app.lockPath());
        lock.setStaleLockTime(0);
        require(lock.tryLock(0), "BUSY", "Another operation is in progress for this application.");
        if (action == "open") {
            require(!entry.value("conflict").toBool() && entry.value("status") != "revoked",
                    "NATIVE_UNAVAILABLE", "This application is revoked or has a conflicting source.");
            app.launch(cancelled);
            return {};
        }
        require(digestValid(planId), "PLAN_REQUIRED", "Review the native application plan first.");
        const auto prior = app.inspect(true);
        Selection pkg;
        const auto approved = plan(entry, action, app, prior, &pkg);
        require(approved.value("planId") == planId, "PLAN_CHANGED", "Review the new installation plan.");
        checkpoint(cancelled);
        if (action == "uninstall") {
            app.remove(prior, cancelled);
        } else {
            const auto archive = download(pkg, cancelled);
            pkg.verifyArchive(archive);
            const auto files = unpack(archive, pkg, cancelled);
            app.activate(entry, pkg, files, prior, cancelled, [&] {
                const auto selected = find(app.id);
                require(selected.value("active").toBool() && !selected.value("conflict").toBool()
                        && AppCatalog::entryDigest(selected) == AppCatalog::entryDigest(entry)
                        && approved.value("otherDesktop").toBool() == app.otherDesktop(),
                        "PLAN_CHANGED", "The catalog or local installation changed before activation.");
            });
        }
        AppCatalog::requestRefresh("inventory-request");
        return {};
    } catch (const Failure &e) { return e.result(); }
}
}
