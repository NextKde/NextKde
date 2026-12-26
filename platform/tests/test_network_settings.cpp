#include "../src/daemon/PlatformNetworkBackend.h"

#include <cstdlib>
#include <iostream>

using namespace KosPlatform;

static void check(bool ok, const char *message)
{
    if (ok)
        return;
    std::cerr << message << '\n';
    std::exit(1);
}

int main()
{
    const QString section = QStringLiteral("802-11-wireless-security");
    const auto security = [&](const QString &password, bool owe) {
        return Detail::nmWifiSettings(QStringLiteral("Cafe"), password, owe).value(section);
    };

    check(security(QString(), false).isEmpty(), "an open network has no security section");
    check(security(QStringLiteral("secret"), false)
              == QVariantMap{{QStringLiteral("key-mgmt"), QStringLiteral("wpa-psk")},
                             {QStringLiteral("psk"), QStringLiteral("secret")}},
          "a password makes a personal profile");
    check(security(QString(), true)
              == QVariantMap{{QStringLiteral("key-mgmt"), QStringLiteral("owe")}},
          "Enhanced Open is named, or NetworkManager joins nothing");
    std::cout << "network settings: passed\n";
    return 0;
}
