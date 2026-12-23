#include "fake_network_manager.h"

#include <QDebug>
#include <QElapsedTimer>
#include <QProcess>
#include <QStandardPaths>
#include <QThread>
#include <csignal>
#include <sys/prctl.h>
#undef NDEBUG
#include <cassert>

using namespace KosPlatform;
using namespace KosPlatform::Detail;

namespace {

// Profiles stored in the fake service, in creation order.
QJsonArray profiles()
{
    const QDBusMessage reply = QDBusConnection::systemBus().call(QDBusMessage::createMethodCall(
        QString::fromLatin1(kNmService), QString::fromLatin1(kNmRootPath),
        QStringLiteral("org.kos.Test"), QStringLiteral("Dump")));
    return reply.type() == QDBusMessage::ReplyMessage
        ? QJsonDocument::fromJson(reply.arguments().constFirst().toString().toUtf8()).array()
        : QJsonArray();
}

bool join(const char *ssid, const char *password, const char *savedUuid = "")
{
    return networkConnectWorker(QStringLiteral("wlan0"), QString::fromLatin1(savedUuid),
        nmWifiSettings(QString::fromLatin1(ssid), QString::fromLatin1(password)), {}, 900).ok;
}

bool joinEnterprise(const char *password)
{
    const QString ssid = QStringLiteral("Office");
    const QString profile = QStringLiteral("quickshell-8021x-") + ssid;
    NmSettings settings = nmEnterpriseSettings(profile, ssid, QStringLiteral("user"),
        QString::fromLatin1(password), QStringLiteral("peap"), QStringLiteral("mschapv2"), {});
    // The fake service reads the outcome from here.
    settings[QStringLiteral("802-11-wireless-security")].insert(
        QStringLiteral("psk"), QString::fromLatin1(password));
    return networkConnectWorker(QStringLiteral("wlan0"), {}, settings, profile, 900).ok;
}

} // namespace

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    if (argc > 1)
        return FakeNetworkManager::serve();

    // A failed assertion aborts this process. Take the children down with it,
    // or they hold the output pipe open until the test times out.
    const auto dieWithTest = [] { prctl(PR_SET_PDEATHSIG, SIGKILL); };
    QProcess busDaemon;
    busDaemon.setChildProcessModifier(dieWithTest);
    busDaemon.start(QStandardPaths::findExecutable(QStringLiteral("dbus-daemon")),
                    {QStringLiteral("--session"), QStringLiteral("--nofork"),
                     QStringLiteral("--nopidfile"), QStringLiteral("--print-address=1")});
    assert(busDaemon.waitForReadyRead(3000));
    const QByteArray address = busDaemon.readAllStandardOutput().trimmed();
    assert(address.startsWith("unix:"));
    // Set before the first systemBus() call, so the host's NetworkManager is
    // never reached.
    qputenv("DBUS_SYSTEM_BUS_ADDRESS", address);
    qDBusRegisterMetaType<NmSettings>();

    QProcess service;
    service.setChildProcessModifier(dieWithTest);
    service.setProcessChannelMode(QProcess::ForwardedChannels);
    service.start(QCoreApplication::applicationFilePath(), {QStringLiteral("--serve")});
    QElapsedTimer timer;
    timer.start();
    while (profiles().isEmpty() && timer.elapsed() < 5000)
        QThread::msleep(20);
    assert(profiles().size() == 1);

    // Every way NetworkManager reports a refused password leaves no profile
    // behind, so the network still asks for a password next time.
    for (const char *password : {"wrong-password", "deactivated", "asks-again", "not-accepted"}) {
        assert(!join("Cafe", password));
        if (profiles().size() != 1)
            qCritical() << password << "left" << profiles();
        assert(profiles().size() == 1);
    }
    assert(!joinEnterprise("wrong-password"));
    assert(profiles().size() == 1);

    // An attempt that is still running, or whose state cannot be read, keeps
    // its profile: deleting it would disconnect a slow network.
    for (const char *password : {"slow-dhcp", "unreadable"}) {
        const qsizetype before = profiles().size();
        assert(!join("Slow", password));
        assert(profiles().size() == before + 1);
    }

    assert(join("Cafe", "right-password"));
    assert(profiles().last().toObject().value(QStringLiteral("id")) == QLatin1String("Cafe"));
    assert(joinEnterprise("right-password"));
    const qsizetype saved = profiles().size();

    // Reconnecting without a password does not touch the saved profile.
    const QJsonObject original = profiles().first().toObject();
    assert(original.value(QStringLiteral("password")) == QLatin1String("old-password"));
    assert(!join("Home", "", FakeNetworkManager::SavedUuid));
    assert(profiles().first().toObject() == original);

    // A new password replaces the stored one, and nothing else.
    for (const char *password : {"wrong-password", "right-password"}) {
        assert(join("Home", password, FakeNetworkManager::SavedUuid)
               == (qstrcmp(password, "right-password") == 0));
        QJsonObject expected = original;
        expected.insert(QStringLiteral("password"), QString::fromLatin1(password));
        if (profiles().first().toObject() != expected)
            qCritical() << "saved profile is" << profiles().first() << "expected" << expected;
        assert(profiles().first().toObject() == expected);
        assert(profiles().size() == saved);
    }

    service.kill();
    service.waitForFinished(1000);
    busDaemon.kill();
    busDaemon.waitForFinished(1000);
    qInfo("network connect: failed profiles are removed and saved passwords can be replaced");
    return 0;
}
