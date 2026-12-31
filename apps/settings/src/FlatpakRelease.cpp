#include "FlatpakRelease.h"
#include "FlatpakTrustPolicy.h"
#include "IndependentAppRegistry.h"

#include <QCryptographicHash>
#include <QDir>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QUrl>
#include <QXmlStreamReader>
#include <limits>

#pragma push_macro("signals")
#undef signals
#include <flatpak.h>
#pragma pop_macro("signals")

namespace {
constexpr qint64 metadataLimit = 256 * 1024;
constexpr qint64 bundleLimit = 2LL * 1024 * 1024 * 1024;
struct Failure { QString code, message; };
[[noreturn]] void fail(const QString& code, const QString& message) { throw Failure{code, message}; }
void checkCancelled(const FlatpakRelease::Cancelled& cancelled)
{
    if (cancelled()) fail("CANCELLED", "The operation was cancelled.");
}
bool matches(const QString& pattern, const QString& value)
{
    return QRegularExpression(pattern).match(value).hasMatch();
}
bool versionParts(const QString& version, QList<qulonglong>& parts)
{
    if (version.size() > 100 || !matches("^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\\.[0-9A-Za-z-]+)*)?(\\+[0-9A-Za-z-]+(\\.[0-9A-Za-z-]+)*)?$", version)) return false;
    const auto withoutBuild = version.section('+', 0, 0);
    for (const auto& part : withoutBuild.section('-', 0, 0).split('.')) {
        bool ok = false; const auto number = part.toULongLong(&ok);
        if (!ok) return false;
        parts.append(number);
    }
    const auto separator = withoutBuild.indexOf('-');
    if (separator >= 0) for (const auto& part : withoutBuild.mid(separator + 1).split('.'))
        if (matches("^[0-9]+$", part) && part.size() > 1 && part.startsWith('0')) return false;
    return true;
}
QStringList prereleaseParts(const QString& version)
{
    const auto withoutBuild = version.section('+', 0, 0);
    const auto separator = withoutBuild.indexOf('-');
    return separator < 0 ? QStringList{} : withoutBuild.mid(separator + 1).split('.');
}

bool validUrl(const QUrl& url, const QString& repo, bool redirected)
{
    return AppCatalog::githubUrl(url, repo, redirected);
}

// Runs only inside the QtConcurrent worker. The local event loop lets Qt's
// network timers and cancellation run without blocking the Settings/CLI thread.
class Download {
public:
    QString repo;
    FlatpakRelease::Cancelled cancelled;
    FlatpakRelease::Progress progress;
    QElapsedTimer budget;
    int budgetMs;
    Download(QString repository, FlatpakRelease::Cancelled stop, FlatpakRelease::Progress notify, int total)
        : repo(std::move(repository)), cancelled(std::move(stop)), progress(std::move(notify)), budgetMs(total) { budget.start(); }

    QByteArray fetch(const QUrl& initial, qint64 limit, const QString& path = {}, qint64 expected = -1)
    {
        for (int attempt = 1; attempt <= 3; ++attempt) {
            checkCancelled(cancelled);
            if (budget.elapsed() >= budgetMs) fail("NETWORK_TIMEOUT", "The download time budget was exhausted.");
            progress(path.isEmpty() ? "Checking signed GitHub release" : QString("Downloading Flatpak bundle (attempt %1/3)").arg(attempt), -1);
            QElapsedTimer absolute;
            absolute.start();
            QNetworkAccessManager network;
            QUrl url = initial;
            bool retry = false;
            for (int redirects = 0; redirects <= 5; ++redirects) {
                if (!validUrl(url, repo, redirects != 0)) fail("UNTRUSTED_URL", "Release download URL is outside the fixed GitHub repository and attachment hosts.");
                QSaveFile file(path);
                if (!path.isEmpty() && !file.open(QIODevice::WriteOnly)) fail("PERMISSION_DENIED", "Cannot create the private bundle download.");
                if (!path.isEmpty()) file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
                QByteArray data;
                qint64 received = 0;
                QString localError;
                bool timeout = false;
                QNetworkRequest request(url);
                request.setRawHeader("User-Agent", "NextKde-Flatpak/1");
                request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
                request.setTransferTimeout(30000);
                auto* reply = network.get(request);
                reply->setReadBufferSize(128 * 1024);
                QEventLoop loop;
                QTimer poll;
                poll.setInterval(100);
                const auto consume = [&] {
                    if (!reply->isOpen()) return;
                    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
                    if (status != 200) { reply->readAll(); return; }
                    const auto length = reply->header(QNetworkRequest::ContentLengthHeader).toLongLong();
                    if (length > limit || (expected >= 0 && length > 0 && length != expected)) {
                        localError = "RESPONSE_TOO_LARGE"; reply->abort(); return;
                    }
                    while (reply->bytesAvailable() > 0) {
                        const auto bytes = reply->read(128 * 1024);
                        received += bytes.size();
                        if (received > limit || (expected >= 0 && received > expected)) {
                            localError = "RESPONSE_TOO_LARGE"; reply->abort(); return;
                        }
                        if (path.isEmpty()) data.append(bytes);
                        else if (file.write(bytes) != bytes.size()) {
                            localError = file.error() == QFileDevice::ResourceError ? "DISK_FULL" : "PERMISSION_DENIED";
                            reply->abort(); return;
                        }
                    }
                };
                QObject::connect(reply, &QNetworkReply::readyRead, &loop, consume);
                QObject::connect(reply, &QNetworkReply::downloadProgress, &loop, [&](qint64 done, qint64 total) {
                    const auto size = expected > 0 ? expected : total;
                    if (!path.isEmpty() && size > 0) progress("Downloading Flatpak bundle", int(qMin<qint64>(99, done * 100 / size)));
                });
                QObject::connect(reply, &QNetworkReply::finished, &loop, &QEventLoop::quit);
                QObject::connect(&poll, &QTimer::timeout, &loop, [&] {
                    if (cancelled()) reply->abort();
                    else if (absolute.elapsed() >= (path.isEmpty() ? 30000 : 600000) || budget.elapsed() >= budgetMs) {
                        timeout = true; reply->abort();
                    }
                });
                poll.start();
                loop.exec();
                poll.stop();
                consume();
                checkCancelled(cancelled);
                if (!localError.isEmpty()) fail(localError, "The download exceeded its size bound or could not be written.");
                const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
                if (status >= 300 && status < 400) {
                    if (redirects == 5) fail("UNTRUSTED_URL", "Too many attachment redirects.");
                    url = url.resolved(reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl());
                    reply->deleteLater();
                    continue;
                }
                const auto error = reply->error();
                if (!timeout && error == QNetworkReply::NoError && status == 200) {
                    if (received == 0 || (expected >= 0 && received != expected)) fail("INTEGRITY_FAILED", "The downloaded attachment length does not match its signed manifest.");
                    if (!path.isEmpty() && !file.commit()) fail("DISK_FULL", "Cannot finish writing the Flatpak bundle.");
                    return data;
                }
                if (status == 404) fail("RELEASE_UNAVAILABLE", "The stable release or required Flatpak attachment has not been published.");
                if (status == 429 || (status == 403 && reply->rawHeader("X-RateLimit-Remaining") == "0")) {
                    const auto after = reply->rawHeader("Retry-After").left(100);
                    fail("RATE_LIMITED", after.isEmpty() ? "GitHub rate limit reached. Retry later."
                        : "GitHub rate limit reached. Retry-After: " + QString::fromLatin1(after));
                }
                retry = timeout || error == QNetworkReply::TimeoutError || error == QNetworkReply::ConnectionRefusedError
                    || error == QNetworkReply::RemoteHostClosedError || error == QNetworkReply::HostNotFoundError
                    || error == QNetworkReply::TemporaryNetworkFailureError || (status >= 500 && status < 600);
                if (!retry || attempt == 3 || budget.elapsed() >= budgetMs)
                    fail(timeout || error == QNetworkReply::TimeoutError ? "NETWORK_TIMEOUT" : "DOWNLOAD_FAILED",
                        QString("GitHub download failed (HTTP %1, network code %2). No package deployment was started.").arg(status).arg(int(error)));
                break;
            }
            if (retry) {
                progress(QString("Retrying GitHub download (%1/3)").arg(attempt + 1), -1);
                QElapsedTimer delay;
                delay.start();
                while (delay.elapsed() < attempt * 2000) {
                    checkCancelled(cancelled);
                    if (budget.elapsed() >= budgetMs) fail("NETWORK_TIMEOUT", "The download time budget was exhausted.");
                    QEventLoop wait;
                    QTimer::singleShot(100, &wait, &QEventLoop::quit);
                    wait.exec();
                }
            }
        }
        fail("DOWNLOAD_FAILED", "Could not download the release attachment.");
    }
};

bool verify(const QString& appId, const QByteArray& manifest, const QByteArray& signature,
    const FlatpakRelease::Cancelled& cancelled)
{
    if (manifest.isEmpty() || manifest.size() > metadataLimit || signature.isEmpty() || signature.size() > 65536) return false;
    const auto keys = FlatpakRelease::publicKeys(appId);
    if (keys.isEmpty()) return false;
    const auto verifier = QStandardPaths::findExecutable("gpgv");
    if (verifier.isEmpty()) fail("DEPENDENCY_UNSATISFIED", "gpgv is required to verify Flatpak release signatures.");
    const auto cache = qEnvironmentVariable("XDG_CACHE_HOME", QDir::homePath() + "/.cache") + "/kos-settings/flatpak";
    if (!QDir::isAbsolutePath(cache) || !QDir().mkpath(cache)) fail("PERMISSION_DENIED", "Cannot create the private signature verification directory.");
    QTemporaryDir temporary(cache + "/verify-XXXXXX");
    if (!temporary.isValid()) fail("PERMISSION_DENIED", "Cannot create the private signature verification directory.");
    const auto write = [&](const QString& name, const QByteArray& bytes) {
        QFile file(temporary.filePath(name));
        if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly, QFileDevice::ReadOwner | QFileDevice::WriteOwner)
            || file.write(bytes) != bytes.size()) fail("PERMISSION_DENIED", "Cannot write signature verification input.");
    };
    write("publisher.gpg", keys); write("manifest.json", manifest); write("manifest.sig", signature);
    QProcess process;
    process.setProgram(verifier);
    process.setArguments({"--homedir", temporary.path(), "--keyring", temporary.filePath("publisher.gpg"), "--status-fd", "1",
        "--", temporary.filePath("manifest.sig"), temporary.filePath("manifest.json")});
    process.start();
    QElapsedTimer deadline;
    deadline.start();
    QByteArray output;
    while (!process.waitForFinished(100)) {
        output += process.readAllStandardOutput(); process.readAllStandardError();
        if (cancelled() || deadline.elapsed() > 10000 || output.size() > 65536) {
            process.kill(); process.waitForFinished(1000);
            checkCancelled(cancelled);
            return false;
        }
        if (process.state() == QProcess::NotRunning) return false;
    }
    checkCancelled(cancelled);
    output += process.readAllStandardOutput();
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0 || output.size() > 65536) return false;
    bool valid = false;
    for (const auto& line : output.split('\n')) {
        if (line.startsWith("[GNUPG:] VALIDSIG ")) {
            const auto fields = line.simplified().split(' ');
            // VALIDSIG: fingerprint date timestamp expires version reserved pka hash class [primary].
            if (fields.size() < 11) return false;
            const auto primary = QString::fromLatin1(fields.size() >= 12 ? fields[11] : fields[2]);
            valid |= FlatpakRelease::fingerprints(appId).contains(primary)
                && (fields[9] == "8" || fields[9] == "9" || fields[9] == "10");
        } else if (line.startsWith("[GNUPG:] BADSIG ") || line.startsWith("[GNUPG:] ERRSIG ")
            || line.startsWith("[GNUPG:] EXPKEYSIG ") || line.startsWith("[GNUPG:] REVKEYSIG ")
            || line.startsWith("[GNUPG:] EXPSIG ")) return false;
    }
    return valid;
}

QVariantMap parseManifest(const QString& appId, const QString& arch, const QByteArray& bytes)
{
    QJsonParseError error;
    const auto object = QJsonDocument::fromJson(bytes, &error).object();
    QList<qulonglong> parts;
    const auto version = object.value("version").toString();
    if (error.error != QJsonParseError::NoError || object.value("schemaVersion").toInt() != 2
        || object.value("appId").toString() != appId || !versionParts(version, parts)
        || !matches("^[0-9a-f]{40}$", object.value("revision").toString()))
        fail("INVALID_RELEASE", "Invalid Flatpak release identity or version; this release lacks an installation plan.");
    const auto bundle = object.value("bundles").toObject().value(arch).toObject();
    if (bundle.isEmpty()) fail("ARCH_UNAVAILABLE", "No Flatpak bundle has been published for this architecture.");
    const auto name = bundle.value("asset").toString();
    const auto size = bundle.value("size").toDouble(-1);
    if (!matches("^[A-Za-z0-9][A-Za-z0-9._-]*\\.flatpak$", name)
        || bundle.value("ref").toString() != QString("app/%1/%2/stable").arg(appId, arch)
        || !matches("^[0-9a-f]{64}$", bundle.value("commit").toString())
        || !matches("^[0-9a-f]{64}$", bundle.value("sha256").toString())
        || size <= 0 || size > bundleLimit || double(qint64(size)) != size)
        fail("INVALID_RELEASE", "The signed Flatpak attachment has invalid ref, commit, size or digest.");
    const auto metadata = QByteArray::fromBase64(bundle.value("metadata").toString().toLatin1());
    const auto metadataDigest = bundle.value("metadataSha256").toString();
    const auto installedSize = bundle.value("installedSize").toDouble(-1);
    const auto runtime = bundle.value("runtime").toObject();
    if (metadata.isEmpty() || metadata.size() > metadataLimit
        || !matches("^[0-9a-f]{64}$", metadataDigest)
        || QString::fromLatin1(QCryptographicHash::hash(metadata, QCryptographicHash::Sha256).toHex()) != metadataDigest
        || installedSize < 0 || installedSize > bundleLimit || double(qint64(installedSize)) != installedSize
        || !matches("^runtime/[A-Za-z0-9.\\-]+/[A-Za-z0-9_\\-]+/[A-Za-z0-9_.\\-]+$", runtime.value("ref").toString()))
        fail("INVALID_RELEASE", "The Flatpak release has no valid application metadata or runtime plan.");
    const auto extensions = bundle.value("requiredExtensions");
    if (!extensions.isArray() || extensions.toArray().size() > 128)
        fail("INVALID_RELEASE", "The Flatpak release has an invalid extension plan.");
    for (const auto& item : extensions.toArray()) {
        const auto extension = item.toObject();
        if (!matches("^runtime/[A-Za-z0-9.\\-]+/[A-Za-z0-9_\\-]+/[A-Za-z0-9_.\\-]+$", extension.value("ref").toString()))
            fail("INVALID_RELEASE", "The Flatpak release has an invalid extension reference.");
    }
    auto result = bundle.toVariantMap();
    result["schemaVersion"] = 2;
    result["version"] = version; result["revision"] = object.value("revision").toString();
    result["arch"] = arch; result["branch"] = "stable";
    return result;
}
QString fileDigest(QFile& file, const FlatpakRelease::Cancelled& cancelled)
{
    QCryptographicHash hash(QCryptographicHash::Sha256);
    while (!file.atEnd()) {
        checkCancelled(cancelled);
        hash.addData(file.read(128 * 1024));
        if (file.error() != QFileDevice::NoError) fail("INTEGRITY_FAILED", "Cannot read complete Flatpak bundle.");
    }
    return QString::fromLatin1(hash.result().toHex());
}

QString bundledVersion(FlatpakBundleRef* bundle)
{
    g_autoptr(GBytes) compressed = flatpak_bundle_ref_get_appstream(bundle);
    if (!compressed) return {};
    g_autoptr(GInputStream) input = g_memory_input_stream_new_from_bytes(compressed);
    g_autoptr(GZlibDecompressor) gzip = g_zlib_decompressor_new(G_ZLIB_COMPRESSOR_FORMAT_GZIP);
    g_autoptr(GInputStream) stream = g_converter_input_stream_new(input, G_CONVERTER(gzip));
    QByteArray bytes;
    char buffer[8192];
    while (bytes.size() <= metadataLimit) {
        const auto count = g_input_stream_read(stream, buffer, sizeof(buffer), nullptr, nullptr);
        if (count < 0) return {};
        if (count == 0) break;
        bytes.append(buffer, qsizetype(count));
    }
    if (bytes.size() > metadataLimit) return {};
    QXmlStreamReader xml(bytes);
    xml.setEntityExpansionLimit(1024);
    while (!xml.atEnd()) {
        xml.readNext();
        if (xml.tokenType() == QXmlStreamReader::DTD) return {};
        if (xml.isStartElement() && xml.name() == QLatin1String("releases")) {
            if (!xml.readNextStartElement() || xml.name() != QLatin1String("release")) return {};
            return xml.attributes().value(QLatin1String("version")).toString();
        }
    }
    return {};
}

QVariantMap inspectTestBundle(const QString& appId, const QString& arch, const QString& version,
    const QString& path, qint64 size)
{
    g_autoptr(GFile) file = g_file_new_for_path(path.toUtf8().constData());
    g_autoptr(FlatpakBundleRef) bundle = flatpak_bundle_ref_new(file, nullptr);
    if (!bundle) fail("INTEGRITY_FAILED", "Cannot inspect the test Flatpak bundle.");
    auto* ref = FLATPAK_REF(bundle);
    g_autofree char* origin = flatpak_bundle_ref_get_origin(bundle);
    g_autofree char* runtimeRepo = flatpak_bundle_ref_get_runtime_repo_url(bundle);
    const auto commit = QString::fromUtf8(flatpak_ref_get_commit(ref));
    if (flatpak_ref_get_kind(ref) != FLATPAK_REF_KIND_APP || QString::fromUtf8(flatpak_ref_get_name(ref)) != appId
        || QString::fromUtf8(flatpak_ref_get_arch(ref)) != arch || QString::fromUtf8(flatpak_ref_get_branch(ref)) != "stable"
        || (origin && *origin) || (runtimeRepo && *runtimeRepo) || !matches("^[0-9a-f]{64}$", commit))
        fail("FLATPAK_UNTRUSTED", "The test bundle must match the app ID, native architecture and stable branch, with no embedded repository.");
    const auto appStreamVersion = bundledVersion(bundle);
    if (!appStreamVersion.isEmpty() && appStreamVersion != version)
        fail("TEST_PACKAGE_VERSION_MISMATCH", "The test package version does not match the bundle's AppStream version.");

    g_autoptr(GBytes) metadata = flatpak_bundle_ref_get_metadata(bundle);
    gsize metadataSize = 0;
    const auto* data = metadata ? static_cast<const char*>(g_bytes_get_data(metadata, &metadataSize)) : nullptr;
    g_autoptr(GKeyFile) keys = g_key_file_new();
    if (!data || metadataSize > metadataLimit || !g_key_file_load_from_data(keys, data, metadataSize, G_KEY_FILE_NONE, nullptr))
        fail("INVALID_RELEASE", "The test bundle has no valid Flatpak application metadata.");
    g_autofree char* runtimeValue = g_key_file_get_string(keys, "Application", "runtime", nullptr);
    auto runtime = QString::fromUtf8(runtimeValue);
    if (!runtime.startsWith("runtime/")) runtime.prepend("runtime/");
    static const QRegularExpression runtimePattern("^runtime/[A-Za-z0-9.\\-]+/[A-Za-z0-9_\\-]+/[A-Za-z0-9_.\\-]+$");
    if (!runtimePattern.match(runtime).hasMatch())
        fail("INVALID_RELEASE", "The test bundle has no valid runtime ref.");

    g_auto(GStrv) groups = g_key_file_get_groups(keys, nullptr);
    QStringList extensionRefs;
    for (auto group = groups; group && *group; ++group) {
        const auto section = QString::fromUtf8(*group);
        if (!section.startsWith("Extension ") || g_key_file_get_boolean(keys, *group, "autodelete", nullptr)) continue;
        auto extension = section.mid(10);
        if (!extension.startsWith("runtime/")) extension = "runtime/" + extension + '/' + arch + "/stable";
        if (!runtimePattern.match(extension).hasMatch() || extensionRefs.size() >= 128)
            fail("INVALID_RELEASE", "The test bundle contains invalid extension metadata.");
        extensionRefs.append(extension);
    }
    extensionRefs.sort();
    QVariantList extensions;
    for (const auto& extension : extensionRefs) extensions.append(QVariantMap{{"ref", extension}});
    const auto metadataDigest = QCryptographicHash::hash(QByteArrayView(data, qsizetype(metadataSize)), QCryptographicHash::Sha256).toHex();
    return {{"schemaVersion", 2}, {"version", version}, {"arch", arch}, {"branch", "stable"},
        {"ref", "app/" + appId + '/' + arch + "/stable"}, {"commit", commit}, {"size", size},
        {"installedSize", qulonglong(flatpak_bundle_ref_get_installed_size(bundle))},
        {"metadataSha256", QString::fromLatin1(metadataDigest)}, {"runtime", QVariantMap{{"ref", runtime}}},
        {"requiredExtensions", extensions}};
}

QString cachedTestBundle(const QString& repository, const QVariantMap& release, const FlatpakRelease::Cancelled& cancelled,
    const FlatpakRelease::Progress& progress)
{
    const auto root = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation) + "/kos-settings/flatpak";
    if (!QDir::isAbsolutePath(root) || !QDir().mkpath(root))
        fail("PERMISSION_DENIED", "Cannot create the private test bundle directory.");
    const auto path = root + "/test-package.flatpak";
    QFile file(path);
    const auto digest = release.value("sha256").toString();
    progress("Verifying Flatpak bundle digest", -1);
    if (file.open(QIODevice::ReadOnly) && file.size() > 0 && file.size() <= bundleLimit && fileDigest(file, cancelled) == digest)
        return path;
    file.close();
    Download client(repository, cancelled, progress, 30 * 60 * 1000);
    client.fetch(QUrl(release.value("url").toString()), bundleLimit, path);
    progress("Verifying Flatpak bundle digest", -1);
    if (!file.open(QIODevice::ReadOnly) || fileDigest(file, cancelled) != digest) {
        file.close();
        QFile::remove(path);
        fail("INTEGRITY_FAILED", "The test bundle SHA-256 does not match the imported configuration.");
    }
    return path;
}

}

namespace FlatpakRelease {
QStringList fingerprints(const QString& appId)
{
    const auto publisher = AppCatalog::find(appId).value("publisher").toMap();
    const auto fingerprint = publisher.value("fingerprint").toString();
    return fingerprint.isEmpty() ? QStringList{} : QStringList{fingerprint};
}
QByteArray publicKeys(const QString& appId)
{
    return QByteArray::fromBase64(AppCatalog::find(appId).value("publisher").toMap().value("publicKey").toByteArray());
}
bool configured(const QString& appId)
{
    const auto app = AppCatalog::find(appId);
    return app.value("active").toBool() && app.value("format").toString() == "flatpak"
        && !app.value("conflict").toBool();
}
QVariantMap checkedDiscovery(const QString& appId, const QVariantMap& discovery, const Cancelled& cancelled)
{
    checkCancelled(cancelled);
    const auto entry = AppCatalog::find(appId);
    if (!configured(appId) || AppCatalog::entryDigest(entry) != discovery.value("catalogEntryDigest").toString())
        fail("CATALOG_CHANGED", "The application source or catalog authorization changed. Prepare a new plan.");
    const auto manifest = QByteArray::fromBase64(discovery.value("manifest").toByteArray());
    const auto signature = QByteArray::fromBase64(discovery.value("signature").toByteArray());
    const auto pinned = entry.value("release").toMap();
    if (entry.value("testMode").toBool()) {
        for (const auto& key : {"version", "url", "sha256"})
            if (discovery.value(key) != pinned.value(key)) fail("CATALOG_CHANGED", "The imported test package changed. Prepare a new plan.");
        return discovery;
    }
    if (pinned.isEmpty() || manifest != QByteArray::fromBase64(pinned.value("manifest").toByteArray())
        || signature != QByteArray::fromBase64(pinned.value("signature").toByteArray()))
        fail("CATALOG_CHANGED", "Release data does not match the approved catalog version.");
    if (!publicKeys(appId).isEmpty() && !verify(appId, manifest, signature, cancelled))
        fail("FLATPAK_UNTRUSTED", "The configured developer signature is invalid.");
    if (QString::fromLatin1(QCryptographicHash::hash(manifest, QCryptographicHash::Sha256).toHex())
        != discovery.value("manifestSha256").toString()) fail("INVALID_RELEASE", "Release manifest changed.");
    const auto data = parseManifest(appId, discovery.value("arch").toString(), manifest);
    for (auto it = data.begin(); it != data.end(); ++it)
        if (discovery.value(it.key()) != it.value()) fail("INVALID_RELEASE", "Release metadata changed after discovery.");
    const auto expected = "https://github.com/" + entry.value("repository").toString()
        + "/releases/download/v" + data.value("version").toString() + '/' + data.value("asset").toString();
    if (discovery.value("url").toString() != expected) fail("UNTRUSTED_URL", "Unexpected GitHub Release attachment.");
    return data;
}
int compareVersions(const QString& left, const QString& right, bool* valid)
{
    QList<qulonglong> a, b;
    const bool ok = versionParts(left, a) && versionParts(right, b);
    if (valid) *valid = ok;
    if (!ok) return 0;
    for (int i = 0; i < 3; ++i) { if (a[i] < b[i]) return -1; if (a[i] > b[i]) return 1; }
    const auto ap = prereleaseParts(left), bp = prereleaseParts(right);
    if (ap.isEmpty() != bp.isEmpty()) return ap.isEmpty() ? 1 : -1;
    for (int i = 0; i < qMin(ap.size(), bp.size()); ++i) {
        if (ap[i] == bp[i]) continue;
        const bool an = matches("^[0-9]+$", ap[i]), bn = matches("^[0-9]+$", bp[i]);
        if (an != bn) return an ? -1 : 1;
        if (an && ap[i].size() != bp[i].size()) return ap[i].size() < bp[i].size() ? -1 : 1;
        return ap[i] < bp[i] ? -1 : 1;
    }
    return ap.size() == bp.size() ? 0 : ap.size() < bp.size() ? -1 : 1;
}
QVariantMap discover(const QString& appId, const QString& arch, const Cancelled& cancelled, const Progress& progress)
{
    try {
        const auto app = IndependentAppRegistry::find(appId);
        if (!app || !configured(appId)) fail("BUNDLE_KEY_MISSING", "The application is unavailable in the current trusted catalog.");
        const auto pinned = app->entry.value("release").toMap();
        checkCancelled(cancelled);
        if (app->entry.value("testMode").toBool()) {
            const auto version = pinned.value("version").toString();
            QList<qulonglong> parts;
            if (!versionParts(version, parts)) fail("INVALID_RELEASE", "The test package version is invalid.");
            const auto path = cachedTestBundle(app->repository, pinned, cancelled, progress);
            auto result = inspectTestBundle(appId, arch, version, path, QFileInfo(path).size());
            result["url"] = pinned.value("url");
            result["sha256"] = pinned.value("sha256");
            result["catalogEntryDigest"] = AppCatalog::entryDigest(app->entry);
            result["sourceId"] = app->entry.value("sourceId");
            result["testPackage"] = true;
            return result;
        }
        if (pinned.isEmpty()) fail("RELEASE_UNAVAILABLE", "No version has been approved in this catalog.");
        const auto manifest = QByteArray::fromBase64(pinned.value("manifest").toByteArray());
        const auto signature = QByteArray::fromBase64(pinned.value("signature").toByteArray());
        auto result = parseManifest(appId, arch, manifest);
        const auto version = result.value("version").toString();
        if (pinned.value("version").toString() != version || pinned.value("tag").toString() != "v" + version || version.contains('-'))
            fail("INVALID_RELEASE", "Catalog version does not match its release manifest.");
        if (!publicKeys(appId).isEmpty() && !verify(appId, manifest, signature, cancelled))
            fail("FLATPAK_UNTRUSTED", "The configured developer signature is invalid.");
        result["url"] = "https://github.com/" + app->repository + "/releases/download/" + pinned.value("tag").toString() + '/' + result.value("asset").toString();
        result["manifest"] = manifest.toBase64(); result["signature"] = signature.toBase64();
        result["manifestSha256"] = QString::fromLatin1(QCryptographicHash::hash(manifest, QCryptographicHash::Sha256).toHex());
        result["catalogEntryDigest"] = AppCatalog::entryDigest(app->entry);
        result["sourceId"] = app->entry.value("sourceId"); result["developerVerified"] = !publicKeys(appId).isEmpty();
        return result;
    } catch (const Failure& failure) { return {{"code", failure.code}, {"message", failure.message}}; }
}
QVariantMap validateDownloaded(const QString& appId, const QVariantMap& discovery, const QString& path,
    const Cancelled& cancelled)
{
    try {
        const auto releaseData = checkedDiscovery(appId, discovery, cancelled);
        QFile file(path);
        if (!QDir::isAbsolutePath(path) || !file.open(QIODevice::ReadOnly)
            || file.size() != releaseData.value("size").toLongLong()) fail("INTEGRITY_FAILED", "Cannot read the complete downloaded bundle.");
        if (fileDigest(file, cancelled) != releaseData.value("sha256").toString())
            fail("INTEGRITY_FAILED", "Flatpak bundle digest does not match the selected package.");
        if (AppCatalog::find(appId).value("testMode").toBool()) {
            const auto inspected = inspectTestBundle(appId, releaseData.value("arch").toString(),
                releaseData.value("version").toString(), path, file.size());
            for (auto it = inspected.cbegin(); it != inspected.cend(); ++it)
                if (releaseData.value(it.key()) != it.value()) fail("PLAN_CHANGED", "The test bundle no longer matches its installation plan.");
            return {};
        }
        auto* bundleFile = g_file_new_for_path(path.toUtf8().constData());
        GError* bundleError = nullptr;
        auto* bundle = flatpak_bundle_ref_new(bundleFile, &bundleError);
        if (!bundle) {
            const auto message = bundleError ? QString::fromUtf8(bundleError->message)
                : QStringLiteral("Cannot inspect Flatpak bundle metadata.");
            g_clear_error(&bundleError);
            g_object_unref(bundleFile);
            fail("INTEGRITY_FAILED", message);
        }
        auto* metadataBytes = flatpak_bundle_ref_get_metadata(bundle);
        gsize metadataSize = 0;
        const auto* metadataData = metadataBytes
            ? static_cast<const char*>(g_bytes_get_data(metadataBytes, &metadataSize)) : nullptr;
        const QByteArray actualMetadata(metadataData ? metadataData : "", qsizetype(metadataSize));
        const auto actualDigest = QString::fromLatin1(
            QCryptographicHash::hash(actualMetadata, QCryptographicHash::Sha256).toHex());
        const auto actualSize = flatpak_bundle_ref_get_installed_size(bundle);
        const auto expectedMetadata = QByteArray::fromBase64(releaseData.value("metadata").toString().toLatin1());
        const auto expectedDigest = releaseData.value("metadataSha256").toString();
        const auto expectedSize = releaseData.value("installedSize").toULongLong();
        const bool metadataMatches = actualMetadata == expectedMetadata && actualDigest == expectedDigest;
        if (metadataBytes) g_bytes_unref(metadataBytes);
        g_object_unref(bundle);
        g_object_unref(bundleFile);
        if (!metadataMatches)
            fail("BUNDLE_METADATA_MISMATCH", QString("Bundle metadata differs from release plan: expected %1 bytes, SHA-256 %2; actual %3 bytes, SHA-256 %4.")
                .arg(expectedMetadata.size()).arg(expectedDigest).arg(actualMetadata.size()).arg(actualDigest));
        if (actualSize != expectedSize)
            fail("BUNDLE_INSTALLED_SIZE_MISMATCH", QString("Bundle installed size differs from release plan: expected %1 bytes; actual %2 bytes.")
                .arg(expectedSize).arg(actualSize));
        return {};
    } catch (const Failure& failure) { return {{"code", failure.code}, {"message", failure.message}}; }
}
QVariantMap download(const QString& appId, const QVariantMap& discovery, const QString& directory,
    const Cancelled& cancelled, const Progress& progress)
{
    try {
        const auto app = IndependentAppRegistry::find(appId);
        if (!app || !QDir::isAbsolutePath(directory)) fail("INVALID_RELEASE", "Invalid application or private download directory.");
        const auto releaseData = checkedDiscovery(appId, discovery, cancelled);
        if (app->entry.value("testMode").toBool())
            return {{"path", cachedTestBundle(app->repository, releaseData, cancelled, progress)}};
        const auto expectedUrl = "https://github.com/" + app->repository
            + "/releases/download/v" + releaseData.value("version").toString() + '/' + releaseData.value("asset").toString();
        if (discovery.value("url").toString() != expectedUrl) fail("UNTRUSTED_URL", "Unexpected Flatpak attachment URL.");
        Download client(app->repository, cancelled, progress, 30 * 60 * 1000);
        const auto path = directory + "/application.flatpak";
        client.fetch(QUrl(expectedUrl), bundleLimit, path, releaseData.value("size").toLongLong());
        progress("Verifying Flatpak bundle digest", -1);
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) fail("PERMISSION_DENIED", "Cannot read downloaded bundle.");
        if (fileDigest(file, cancelled) != releaseData.value("sha256").toString())
            fail("INTEGRITY_FAILED", "Flatpak bundle digest does not match its GitHub release.");
        return {{"path", path}};
    } catch (const Failure& failure) { return {{"code", failure.code}, {"message", failure.message}}; }
}
}
