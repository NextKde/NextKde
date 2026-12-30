#include "NativeBundlePrivate.h"

#include <QCryptographicHash>
#include <QJsonObject>
#include <QSysInfo>
#include <QMutex>
#include <QSet>
#include <QVersionNumber>
#ifdef __GLIBC__
#include <gnu/libc-version.h>
#endif

namespace NativeBundle {
QString sha256(const QByteArray &data)
{
    return QString::fromLatin1(QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
}
QString architecture()
{
    return QSysInfo::currentCpuArchitecture() == "arm64" ? QStringLiteral("aarch64") : QSysInfo::currentCpuArchitecture();
}
QString hostQtVersion()
{
    const auto version = QString::fromLatin1(qVersion());
#ifdef KOS_NATIVE_TEST_FIXTURES
    // Only the separate, non-installed test program can model an older host.
    // It can make the check stricter, never approve a newer version.
    const auto older = qEnvironmentVariable("KOS_NATIVE_TEST_OLDER_QT");
    if (versionValid(older) && QVersionNumber::fromString(older) < QVersionNumber::fromString(version))
        return older;
#endif
    return version;
}

void checkHostAbi()
{
#if defined(Q_OS_LINUX) && defined(__GLIBC__)
    require(QVersionNumber::fromString(QLatin1String(gnu_get_libc_version())) >= QVersionNumber(2, 34),
            "NATIVE_ABI", "This app requires glibc 2.34 or later.");
    const auto qt = hostQtVersion();
    const auto version = QVersionNumber::fromString(qt);
    require(version.majorVersion() == 6 && version >= QVersionNumber(6, 8),
            "NATIVE_QT_VERSION", QStringLiteral("Detected Qt %1. This app requires Qt 6.8 or later in the Qt 6 series. No dependencies were installed.").arg(qt));
#else
    throw Failure{"NATIVE_ABI", "This native release requires Linux and glibc."};
#endif
}

static void expect(bool ok)
{
    require(ok, "NATIVE_MANIFEST", "Invalid native bundle manifest or unsupported layout.");
}
static QByteArray decode(const QString &value, int maximum)
{
    const auto s = value.toLatin1();
    const auto bytes = QByteArray::fromBase64(s, QByteArray::AbortOnBase64DecodingErrors);
    expect(!bytes.isEmpty() && bytes.size() <= maximum && bytes.toBase64() == s);
    return bytes;
}

Selection selection(const QVariantMap &entry)
{
    require(handles(entry) && entry.value("active").toBool() && !entry.value("testMode").toBool()
                && !entry.value("conflict").toBool() && entry.value("status", "active") == "active"
                && !entry.value("release").toMap().isEmpty(), "NATIVE_UNAVAILABLE",
            "No active signed native release is approved.");
    Selection p;
    p.id = entry.value("appId").toString();
    p.source = entry.value("sourceId").toString();
    p.repository = entry.value("repository").toString();
    expect(idValid(p.id) && matches("[a-z][a-z0-9-]{0,63}", p.source)
        && AppCatalog::githubRepository(p.repository) && entry.value("manifest") == "native-release.json");
    const auto rel = entry.value("release").toMap();
    expect(rel.size() == 4 && rel.contains("signature") && rel.value("signature").typeId() == QMetaType::QString);
    p.version = rel.value("version").toString();
    expect(versionValid(p.version) && rel.value("tag") == "v" + p.version);
    p.manifest = decode(rel.value("manifest").toString(), 256 * 1024);
    const auto json = QJsonDocument::fromJson(p.manifest);
    expect(json.isObject() && json.toJson(QJsonDocument::Compact) + '\n' == p.manifest);
    const auto doc = json.object();
    p.revision = doc.value("revision").toString();
    expect(doc.size() == 7 && doc.value("schemaVersion") == 2 && doc.value("layoutVersion") == 1
        && doc.value("format") == QLatin1String("native-bundle") && doc.value("appId") == p.id
        && doc.value("version") == p.version && matches("[0-9a-f]{40}", p.revision));
    if (entry.contains("publisher")) {
        const auto publisher = entry.value("publisher").toMap();
        expect(publisher.size() == 2);
        p.signer = publisher.value("fingerprint").toString();
        expect(matches("[0-9A-F]{40}([0-9A-F]{24})?", p.signer));
        p.key = decode(publisher.value("publicKey").toString(), 65536);
        p.manifestSignature = decode(rel.value("signature").toString(), 65536);
    } else {
        expect(rel.value("signature").toString().isEmpty());
    }
    const auto bundles = doc.value("bundles").toObject();
    expect(!bundles.isEmpty() && bundles.size() <= 2);
    p.arch = architecture();
    for (auto it = bundles.constBegin(); it != bundles.constEnd(); ++it) {
        const auto arch = it.key();
        const auto b = it.value().toObject();
        const QString name = p.id + '-' + p.version + "-linux-" + arch + ".tar";
        const auto size = b.value("size").toInteger(-1);
        const auto installed = b.value("installedSize").toInteger(-1);
        expect((arch == "x86_64" || arch == "aarch64") && name.size() <= 240
              && b.size() == (p.signer.isEmpty() ? 7 : 8)
              && b.value("entry") == QLatin1String("bin/app") && b.value("os") == QLatin1String("linux")
              && b.value("abi") == QLatin1String("glibc-2.34-qt-6.8") && b.value("asset") == name
              && size > 0 && size <= MaxBytes && size % 512 == 0 && installed > 0
              && installed <= size - 2048 && digestValid(b.value("sha256").toString()));
        QByteArray signature;
        if (!p.signer.isEmpty()) {
            expect(b.value("signature").toString().size() <= 65536);
            signature = decode(b.value("signature").toString(), 65536);
        }
        if (arch == p.arch) {
            p.archiveSignature = signature;
            p.bytes = size;
            p.installed = installed;
            p.asset = name;
            p.digest = b.value("sha256").toString();
        }
    }
    require(!p.asset.isEmpty(), "NATIVE_ARCH", "No native release for this processor.");
    checkHostAbi();
    return p;
}

QUrl Selection::url() const
{
    return QUrl("https://github.com/" + repository + "/releases/download/v" + version + "/" + asset);
}
void Selection::verifyPublisher() const
{
    if (signer.isEmpty()) return;
    // Cache only successful verification of an identical pinned identity and
    // exact signed bytes. Catalog freshness is checked separately every time.
    static QMutex mutex;
    static QSet<QString> verified;
    const auto token = signer + sha256(key) + sha256(manifest) + sha256(manifestSignature);
    QMutexLocker lock(&mutex);
    if (verified.contains(token)) return;
    require(AppCatalog::verifyNativeArchive(manifest, manifestSignature, key, signer),
            "NATIVE_SIGNATURE", "Native release signature failed.");
    if (verified.size() >= 64) verified.clear();
    verified.insert(token);
}
void Selection::verifyArchive(const QByteArray &data) const
{
    require(data.size() == bytes && sha256(data) == digest, "NATIVE_HASH", "Native archive size or SHA-256 does not match.");
    require(signer.isEmpty() || AppCatalog::verifyNativeArchive(data, archiveSignature, key, signer),
            "NATIVE_SIGNATURE", "Native archive signature failed.");
}
}
