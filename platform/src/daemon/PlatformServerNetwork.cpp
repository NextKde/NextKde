#include "PlatformServer.h"
#include "StatusPanelData.h"
#include "PlatformNetworkBackend.h"
#include "PlatformProcess.h"

#include <QByteArray>
#include <QCryptographicHash>
#include <QFile>
#include <QFutureWatcher>
#include <QJsonArray>
#include <QJsonDocument>
#include <QList>
#include <QProcess>
#include <QRegularExpression>
#include <QStringList>
#include <QtConcurrent>
#include <algorithm>

namespace KosPlatform {
using namespace Detail;

namespace {

constexpr int kNetworkCacheTtlMs = 15000;

constexpr int kNetworkConnectTtlMs = 1000;

QStringList splitNmcli(const QString &line)
{
    QStringList fields;
    QString value;
    bool escaped = false;
    for (const QChar c : line) {
        if (escaped) {
            value += c;
            escaped = false;
        } else if (c == QChar('\\')) {
            escaped = true;
        } else if (c == QChar(':')) {
            fields.append(value);
            value.clear();
        } else {
            value += c;
        }
    }
    fields.append(value);
    return fields;
}

bool validNetworkDevice(const QString &device)
{
    // Linux interface names are at most IFNAMSIZ-1 bytes and cannot contain
    // path separators. Restricting the alphabet also keeps the sysfs path
    // below within /sys/class/net instead of relying on shell escaping.
    static const QRegularExpression pattern(QStringLiteral("^[A-Za-z0-9_.-]{1,15}$"));
    return pattern.match(device).hasMatch();
}

QJsonObject parseNetworkScan(const QByteArray &output, int exitCode)
{
    QJsonArray networks;
    if (exitCode == 0) {
        QHash<QString, QJsonObject> bySsid;
        for (const QString &line : QString::fromUtf8(output).split(QChar('\n'), Qt::SkipEmptyParts)) {
            const QStringList fields = splitNmcli(line);
            if (fields.size() < 4)
                continue;
            const QString ssid = fields.value(1);
            if (ssid.isEmpty())
                continue;
            const int signal = qBound(0, fields.value(2).toInt(), 100);
            const QString security = fields.mid(3).join(QStringLiteral(":")).trimmed();
            const QStringList modes = security.toUpper().split(QLatin1Char(' '), Qt::SkipEmptyParts);
            const bool enterprise = modes.contains(QStringLiteral("802.1X"));
            const bool psk = modes.contains(QStringLiteral("WPA1")) || modes.contains(QStringLiteral("WPA2"));
            const bool sae = modes.contains(QStringLiteral("WPA3"));
            const bool owe = modes.contains(QStringLiteral("OWE")) || modes.contains(QStringLiteral("OWE-TM"));
            const QString key = enterprise ? QStringLiteral("wpa-eap")
                : sae && psk ? QStringLiteral("personal")
                : sae ? QStringLiteral("sae") : psk ? QStringLiteral("wpa-psk")
                : owe ? QStringLiteral("owe") : modes.isEmpty() ? QStringLiteral("open")
                : QStringLiteral("unsupported");
            QJsonObject item{{QStringLiteral("ssid"), ssid},
                             {QStringLiteral("signalStrength"), signal},
                             {QStringLiteral("security"), security},
                             {QStringLiteral("keyManagement"), key},
                             {QStringLiteral("secured"), !security.isEmpty()},
                             {QStringLiteral("enterprise"), enterprise},
                             {QStringLiteral("active"), fields.value(0).trimmed() == QStringLiteral("*")}};
            const QJsonObject existing = bySsid.value(ssid);
            const int existingSignal = existing.value(QStringLiteral("signalStrength")).toInt();
            const bool existingActive = existing.value(QStringLiteral("active")).toBool();
            const bool itemActive = item.value(QStringLiteral("active")).toBool();
            const bool replace = !bySsid.contains(ssid)
                || (itemActive && !existingActive)
                // Multiple APs may advertise one SSID at different strengths.
                // Always preserve the associated BSSID so the Shell keeps its
                // connected checkmark after de-duplication.
                || (itemActive == existingActive
                    && item.value(QStringLiteral("signalStrength")).toInt() > existingSignal);
            if (replace)
                bySsid.insert(ssid, item);
        }
        QList<QJsonObject> sorted;
        sorted.reserve(bySsid.size());
        for (const auto &item : bySsid)
            sorted.append(item);
        std::sort(sorted.begin(), sorted.end(), [](const QJsonObject &left,
                                                   const QJsonObject &right) {
            const bool leftActive = left.value(QStringLiteral("active")).toBool();
            const bool rightActive = right.value(QStringLiteral("active")).toBool();
            if (leftActive != rightActive)
                return leftActive;
            const int leftSignal = left.value(QStringLiteral("signalStrength")).toInt();
            const int rightSignal = right.value(QStringLiteral("signalStrength")).toInt();
            if (leftSignal != rightSignal)
                return leftSignal > rightSignal;
            return left.value(QStringLiteral("ssid")).toString()
                < right.value(QStringLiteral("ssid")).toString();
        });
        for (const auto &item : sorted)
            networks.append(item);
    }
    return QJsonObject{{QStringLiteral("available"), exitCode == 0},
                       {QStringLiteral("networks"), networks}};
}

} // namespace

void PlatformServer::runNetworkRefresh(QLocalSocket *socket,
                                       const QJsonObject &request)
{
    const QString key = QStringLiteral("network.refresh");
    if (serveCachedReply(socket, request, key)
        || queueIfInFlight(key, socket, request))
        return;

    // The whole NM walk (registration check, GetAll, GetDevices, per-device
    // reads) is synchronous D-Bus; on m_dbusPool it cannot stall the socket
    // event loop for seconds the way it used to on a slow NetworkManager.
    auto *watcher = new QFutureWatcher<NetworkWorkerResult>(this);
    connect(watcher, &QFutureWatcher<NetworkWorkerResult>::finished, this,
            [this, watcher, key]() {
        watcher->deleteLater();
        const NetworkWorkerResult out = watcher->result();
        for (const QString &path : out.watchPaths)
            watchNmPath(path);
        // This refresh re-confirmed every live path (root + devices + the
        // selected connection's sub-objects); anything older than
        // kDbusStaleWatchMs is a leftover from a dead object.
        pruneStaleDbusWatches();
        if (!out.detailsKey.isEmpty() && !out.detailsKey.endsWith(QLatin1Char(':')))
            storeReply(out.detailsKey, kNetworkCacheTtlMs, true, out.detailsPrefill);
        completeInFlight(key, out.ok, out.result, out.code, out.message,
                         out.retryable, kNetworkCacheTtlMs);
    });
    watcher->setFuture(QtConcurrent::run(&m_dbusPool, networkRefreshWorker));
}

void PlatformServer::runNetworkDetails(QLocalSocket *socket,
                                       const QJsonObject &request,
                                       const QString &device)
{
    const QString key = QStringLiteral("network.details:") + device;
    if (serveCachedReply(socket, request, key)
        || queueIfInFlight(key, socket, request))
        return;

    auto *watcher = new QFutureWatcher<NetworkWorkerResult>(this);
    connect(watcher, &QFutureWatcher<NetworkWorkerResult>::finished, this,
            [this, watcher, key]() {
        watcher->deleteLater();
        const NetworkWorkerResult out = watcher->result();
        for (const QString &path : out.watchPaths)
            watchNmPath(path);
        pruneStaleDbusWatches();
        completeInFlight(key, out.ok, out.result, out.code, out.message,
                         out.retryable, kNetworkCacheTtlMs);
    });
    watcher->setFuture(QtConcurrent::run(&m_dbusPool, networkDetailsWorker,
                                         device));
}

// network.connect / network.connect-enterprise share one runner: the payload
// is already validated by the caller, so this only marshals the settings dict
// and parks the reply behind the worker. The short TTL dedupes the retry the
// panel fires while the user is staring at a spinner without letting a stale
// success mask a real failure.
void PlatformServer::runNetworkConnect(QLocalSocket *socket,
                                       const QJsonObject &request,
                                       const NmConnectRequest &connectRequest)
{
    // A retry with a corrected password/identity is a different request. Hash
    // the original payload so secrets never become plaintext cache keys and
    // the newly generated settings UUID does not defeat identical retries.
    const QByteArray payload = QJsonDocument(request.value(QStringLiteral("payload"))
        .toObject()).toJson(QJsonDocument::Compact);
    const QString key = QStringLiteral("network.connect:") + operation(request)
        + QLatin1Char(':') + QString::fromLatin1(
            QCryptographicHash::hash(payload, QCryptographicHash::Sha256).toHex());
    if (serveCachedReply(socket, request, key)
        || queueIfInFlight(key, socket, request))
        return;

    auto *watcher = new QFutureWatcher<NetworkWorkerResult>(this);
    connect(watcher, &QFutureWatcher<NetworkWorkerResult>::finished, this,
            [this, watcher, key]() {
        watcher->deleteLater();
        const NetworkWorkerResult out = watcher->result();
        for (const QString &path : out.watchPaths)
            watchNmPath(path);
        pruneStaleDbusWatches();
        completeInFlight(key, out.ok, out.result, out.code, out.message,
                         out.retryable, kNetworkConnectTtlMs);
    });
    watcher->setFuture(QtConcurrent::run(&m_dbusPool, networkConnectWorker, connectRequest));
}

bool PlatformServer::handleNetworkOperation(QLocalSocket *socket, const QJsonObject &request)
{
    const QString op = operation(request);
    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    if (op == QStringLiteral("network.refresh")) {
        runNetworkRefresh(socket, request);
        return true;
    }
    if (op == QStringLiteral("network.details")) {
        const QString device = payload.value(QStringLiteral("device")).toString().trimmed();
        if (!validNetworkDevice(device)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-device"),
                    QStringLiteral("网络设备无效"), false);
            return true;
        }
        runNetworkDetails(socket, request, device);
        return true;
    }
    if (op == QStringLiteral("network.scan")) {
        const QString device = payload.value(QStringLiteral("device")).toString().trimmed();
        if (!validNetworkDevice(device)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-device"),
                    QStringLiteral("网络设备无效"), false);
            return true;
        }
        // A rescan can legitimately take several seconds on a busy radio; the
        // panel also fires one at open plus retries. Dedupe concurrent scans
        // for the same interface behind one nmcli invocation instead of
        // double-rescanning the radio.
        const QString scanKey = QStringLiteral("network.scan:") + device;
        if (queueIfInFlight(scanKey, socket, request))
            return true;
        auto *scan = new QProcess(this);
        scan->setProgram(QStringLiteral("nmcli"));
        scan->setArguments({QStringLiteral("-t"), QStringLiteral("-f"),
                            QStringLiteral("IN-USE,SSID,SIGNAL,SECURITY"),
                            QStringLiteral("device"), QStringLiteral("wifi"),
                            QStringLiteral("list"), QStringLiteral("ifname"), device,
                            QStringLiteral("--rescan"), QStringLiteral("yes")});
        // A rescan can legitimately take several seconds on a busy radio.
        armProcessWatchdog(scan, 25000);
        connect(scan, &QProcess::errorOccurred, this,
                [this, scanKey, scan](QProcess::ProcessError) {
            QObject::disconnect(scan, &QProcess::finished, this, nullptr);
            completeInFlight(scanKey, false, {}, QStringLiteral("network-scan-failed"),
                             QStringLiteral("Wi‑Fi 扫描失败"), true, 0);
            scan->deleteLater();
        });
        connect(scan, &QProcess::finished, this,
                [this, scanKey, device, scan](int scanExit, QProcess::ExitStatus) {
            const QJsonObject result = parseNetworkScan(
                scan->readAllStandardOutput(), scanExit);
            scan->deleteLater();
            if (scanExit != 0) {
                completeInFlight(scanKey, false, {}, QStringLiteral("network-scan-failed"),
                                 QStringLiteral("Wi‑Fi 扫描失败"), true, 0);
                return;
            }
            // A profile name can differ from the SSID. Match actual settings off the socket thread.
            auto *profiles = new QFutureWatcher<QJsonArray>(this);
            connect(profiles, &QFutureWatcher<QJsonArray>::finished, this, [this, scanKey, profiles] {
                profiles->deleteLater();
                completeInFlight(scanKey, true, {{QStringLiteral("available"), true},
                    {QStringLiteral("networks"), profiles->result()}}, {}, {}, true, 0);
            });
            profiles->setFuture(QtConcurrent::run(&m_dbusPool, matchWifiProfiles, device,
                result.value(QStringLiteral("networks")).toArray()));
        });
        scan->start();
        return true;
    }
    if (op == QStringLiteral("network.wifi-power")) {
        invalidateReplies(QStringLiteral("network."));
        runCommand(socket, request, QStringLiteral("nmcli"),
                   {QStringLiteral("radio"), QStringLiteral("wifi"), payload.value(QStringLiteral("enabled")).toBool() ? QStringLiteral("on") : QStringLiteral("off")},
                   {}, 15000);
        return true;
    }
    if (op == QStringLiteral("network.connect")) {
        invalidateReplies(QStringLiteral("network."));
        const QString ssid = payload.value(QStringLiteral("ssid")).toString();
        const QString device = payload.value(QStringLiteral("device")).toString();
        const QString password = payload.value(QStringLiteral("password")).toString();
        const QString uuid = payload.value(QStringLiteral("savedProfileUuid")).toString();
        const QString key = payload.value(QStringLiteral("keyManagement")).toString();
        const bool personal = key == QStringLiteral("wpa-psk") || key == QStringLiteral("sae")
            || key == QStringLiteral("personal");
        const bool passwordless = key == QStringLiteral("open") || key == QStringLiteral("owe");
        const bool reuseEnterprise = key == QStringLiteral("wpa-eap") && !uuid.isEmpty() && password.isEmpty();
        if (ssid.isEmpty() || !validNetworkDevice(device)
            || (!key.isEmpty() && !personal && !passwordless && !reuseEnterprise)
            || (personal && uuid.isEmpty() && password.isEmpty()) || (passwordless && !password.isEmpty())) {
            respond(socket, request, false, {}, QStringLiteral("invalid-network"),
                    QStringLiteral("网络参数无效"), false);
            return true;
        }
        NmConnectRequest connect;
        connect.device = device;
        connect.savedProfileUuid = uuid;
        connect.keyManagement = key;
        connect.settings = nmWifiSettings(ssid, password, key);
        runNetworkConnect(socket, request, connect);
        return true;
    }
    if (op == QStringLiteral("network.connect-enterprise")) {
        invalidateReplies(QStringLiteral("network."));
        const QString ssid = payload.value(QStringLiteral("ssid")).toString();
        const QString device = payload.value(QStringLiteral("device")).toString();
        const QString identity = payload.value(QStringLiteral("identity")).toString();
        const QString password = payload.value(QStringLiteral("password")).toString();
        const QString method = payload.value(QStringLiteral("eapMethod")).toString().toLower();
        const QString phase2 = method == QStringLiteral("peap") ? QStringLiteral("mschapv2")
            : method == QStringLiteral("ttls") ? QStringLiteral("pap") : QString();
        const QString anonymous = payload.value(QStringLiteral("anonymousIdentity")).toString();
        if (ssid.isEmpty() || device.isEmpty() || identity.isEmpty() || password.isEmpty()
            || phase2.isEmpty() || !validNetworkDevice(device)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-network"),
                    QStringLiteral("802.1X 参数无效"), false);
            return true;
        }
        const QString profile = QStringLiteral("quickshell-8021x-") + ssid;
        NmConnectRequest connect;
        connect.device = device;
        connect.keyManagement = QStringLiteral("wpa-eap");
        connect.savedProfileUuid = payload.value(QStringLiteral("savedProfileUuid")).toString();
        connect.settings = nmEnterpriseSettings(profile, ssid, identity,
                                                password, method, phase2,
                                                anonymous);
        runNetworkConnect(socket, request, connect);
        return true;
    }
    if (op == QStringLiteral("network.disconnect")) {
        invalidateReplies(QStringLiteral("network."));
        const QString device = payload.value(QStringLiteral("device")).toString().trimmed();
        if (!validNetworkDevice(device)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-device"), QStringLiteral("网络设备无效"), false);
            return true;
        }
        if (payload.contains(QStringLiteral("wifiActiveConnection"))) {
            const QString active = payload.value(QStringLiteral("wifiActiveConnection")).toString();
            if (active.size() <= 1) {
                respond(socket, request, false, {}, QStringLiteral("invalid-network"), QStringLiteral("无线连接无效"), false);
                return true;
            }
            auto *watcher = new QFutureWatcher<bool>(this);
            connect(watcher, &QFutureWatcher<bool>::finished, this,
                    [this, watcher, client = QPointer<QLocalSocket>(socket), request] {
                watcher->deleteLater();
                invalidateReplies(QStringLiteral("network."));
                if (client)
                    respond(client.data(), request, watcher->result(), {},
                            QStringLiteral("network-disconnect-failed"), QStringLiteral("无法断开无线连接"), true);
            });
            watcher->setFuture(QtConcurrent::run(&m_dbusPool, disconnectActiveWifi, device, active));
            return true;
        }
        runCommand(socket, request, QStringLiteral("nmcli"), {QStringLiteral("device"), QStringLiteral("disconnect"), device}, {}, 15000);
        return true;
    }
    if (op == QStringLiteral("network.applications")) {
        runCommand(socket, request, QStringLiteral("ss"), {QStringLiteral("-tinpeOH")},
            [](const QByteArray &output, int) { return parseApplicationTraffic(output); },
            3000, QStringLiteral("network.applications"), 500);
        return true;
    }
    if (op == QStringLiteral("network.traffic")) {
        const QString device = payload.value(QStringLiteral("device")).toString().trimmed();
        if (!validNetworkDevice(device)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-device"),
                    QStringLiteral("网络设备无效"), false);
            return true;
        }
        const QString base = QStringLiteral("/sys/class/net/") + device
            + QStringLiteral("/statistics/");
        QFile rxFile(base + QStringLiteral("rx_bytes"));
        QFile txFile(base + QStringLiteral("tx_bytes"));
        bool rxOk = false;
        bool txOk = false;
        const qint64 rx = rxFile.open(QIODevice::ReadOnly)
            ? QString::fromUtf8(rxFile.readAll()).trimmed().toLongLong(&rxOk) : 0;
        const qint64 tx = txFile.open(QIODevice::ReadOnly)
            ? QString::fromUtf8(txFile.readAll()).trimmed().toLongLong(&txOk) : 0;
        if (!rxOk || !txOk || rx < 0 || tx < 0) {
            respond(socket, request, false, {}, QStringLiteral("network-traffic-unavailable"),
                    QStringLiteral("无法读取网络流量"), true);
            return true;
        }
        respond(socket, request, true,
                QJsonObject{{QStringLiteral("device"), device},
                            {QStringLiteral("rxBytes"), static_cast<double>(rx)},
                            {QStringLiteral("txBytes"), static_cast<double>(tx)}});
        return true;
    }
    if (op == QStringLiteral("network.forget")) {
        invalidateReplies(QStringLiteral("network."));
        const QString uuid = payload.value(QStringLiteral("uuid")).toString();
        static const QRegularExpression uuidPattern(QStringLiteral("^[0-9A-Fa-f-]{8,}$"));
        if (!uuidPattern.match(uuid).hasMatch()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-profile"), QStringLiteral("网络配置无效"), false);
            return true;
        }
        runCommand(socket, request, QStringLiteral("nmcli"), {QStringLiteral("connection"), QStringLiteral("delete"), QStringLiteral("uuid"), uuid}, {}, 15000);
        return true;
    }
    return false;
}

} // namespace KosPlatform
