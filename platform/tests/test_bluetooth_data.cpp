#include "../src/daemon/BluetoothData.h"
#include "../src/daemon/BluetoothRfkill.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QTemporaryDir>

#undef NDEBUG
#include <cassert>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    QTemporaryDir supplies;
    assert(supplies.isValid());
    const auto writeCapacity = [&supplies](const QString &name, const QByteArray &contents) {
        assert(QDir(supplies.path()).mkpath(name));
        QFile file(supplies.path() + QLatin1Char('/') + name + QStringLiteral("/capacity"));
        assert(file.open(QIODevice::WriteOnly));
        assert(file.write(contents) == contents.size());
    };
    writeCapacity(QStringLiteral("hid-dc:35:62:2f:90:5b-battery"), "84\n");
    writeCapacity(QStringLiteral("hid-aa:bb:cc:dd:ee:ff-battery"), "invalid\n");

    // 1. Connected mouse with explicit BlueZ Icon and Battery1.Percentage (uchar).
    {
        const QVariantMap device{
            {QStringLiteral("Address"), QStringLiteral("DB:23:5F:85:59:82")},
            {QStringLiteral("Name"), QStringLiteral("MX Master 3S B")},
            {QStringLiteral("Icon"), QStringLiteral("input-mouse")},
            {QStringLiteral("Appearance"), static_cast<quint16>(962)},
            {QStringLiteral("Paired"), true},
            {QStringLiteral("Connected"), true},
        };
        const QVariantMap battery{
            {QStringLiteral("Percentage"), QVariant::fromValue(static_cast<uchar>(95))},
        };
        const QJsonObject obj = KosPlatform::buildBluetoothDeviceObject(device, battery, supplies.path());
        assert(obj.value(QStringLiteral("address")).toString() == QStringLiteral("DB:23:5F:85:59:82"));
        assert(obj.value(QStringLiteral("name")).toString() == QStringLiteral("MX Master 3S B"));
        assert(obj.value(QStringLiteral("paired")).toBool());
        assert(obj.value(QStringLiteral("connected")).toBool());
        assert(obj.value(QStringLiteral("icon")).toString() == QStringLiteral("input-mouse"));
        assert(obj.value(QStringLiteral("battery")).toInt(-1) == 95);
    }

    // 2. Disconnected device keeps its icon but omits stale battery.
    {
        const QVariantMap device{
            {QStringLiteral("Address"), QStringLiteral("DC:35:62:2F:90:5B")},
            {QStringLiteral("Name"), QStringLiteral("AULA-F108Pro-1")},
            {QStringLiteral("Icon"), QStringLiteral("input-keyboard")},
            {QStringLiteral("Paired"), true},
            {QStringLiteral("Connected"), false},
        };
        const QVariantMap battery{
            {QStringLiteral("Percentage"), QVariant::fromValue(static_cast<uchar>(50))},
        };
        const QJsonObject obj = KosPlatform::buildBluetoothDeviceObject(device, battery, supplies.path());
        assert(obj.value(QStringLiteral("icon")).toString() == QStringLiteral("input-keyboard"));
        assert(!obj.contains(QStringLiteral("battery")));
    }

    // 3. Connected HID keyboard without BlueZ Battery1 falls back to sysfs power_supply.
    {
        const QVariantMap device{
            {QStringLiteral("Address"), QStringLiteral("DC:35:62:2F:90:5B")},
            {QStringLiteral("Alias"), QStringLiteral("AULA-F108Pro-1")},
            {QStringLiteral("Appearance"), static_cast<quint16>(961)},
            {QStringLiteral("Paired"), true},
            {QStringLiteral("Connected"), true},
        };
        const QJsonObject obj = KosPlatform::buildBluetoothDeviceObject(device, {}, supplies.path());
        assert(obj.value(QStringLiteral("name")).toString() == QStringLiteral("AULA-F108Pro-1"));
        assert(obj.value(QStringLiteral("icon")).toString() == QStringLiteral("input-keyboard"));
        assert(obj.value(QStringLiteral("battery")).toInt(-1) == 84);
    }

    // 4. BR/EDR Class fallback and invalid sysfs capacity ignored.
    {
        const QVariantMap device{
            {QStringLiteral("Address"), QStringLiteral("AA:BB:CC:DD:EE:FF")},
            {QStringLiteral("Class"), static_cast<quint32>(0x240404)}, // Audio/Video Headset
            {QStringLiteral("Paired"), true},
            {QStringLiteral("Connected"), true},
        };
        const QJsonObject obj = KosPlatform::buildBluetoothDeviceObject(device, {}, supplies.path());
        assert(obj.value(QStringLiteral("name")).toString() == QStringLiteral("AA:BB:CC:DD:EE:FF"));
        assert(obj.value(QStringLiteral("icon")).toString() == QStringLiteral("audio-headphones"));
        assert(!obj.contains(QStringLiteral("battery")));
    }

    // 5. Out-of-range BlueZ battery percentage is ignored.
    {
        const QVariantMap device{
            {QStringLiteral("Address"), QStringLiteral("11:22:33:44:55:66")},
            {QStringLiteral("Name"), QStringLiteral("Weird Device")},
            {QStringLiteral("Paired"), true},
            {QStringLiteral("Connected"), true},
        };
        const QVariantMap battery{
            {QStringLiteral("Percentage"), QVariant::fromValue(static_cast<uchar>(255))},
        };
        const QJsonObject obj = KosPlatform::buildBluetoothDeviceObject(device, battery, supplies.path());
        assert(!obj.contains(QStringLiteral("icon")));
        assert(!obj.contains(QStringLiteral("battery")));
    }

    // 6. Only a software block of a Bluetooth radio counts, not one of Wi-Fi.
    {
        QTemporaryDir radios;
        assert(radios.isValid());
        const auto writeRadio = [&radios](const QString &name, const char *type, const char *soft) {
            assert(QDir(radios.path()).mkpath(name));
            for (const auto &[file, contents] : {std::pair("type", type), std::pair("soft", soft)}) {
                QFile entry(radios.path() + QLatin1Char('/') + name + QLatin1Char('/') + QLatin1String(file));
                assert(entry.open(QIODevice::WriteOnly) && entry.write(contents) > 0);
            }
        };
        assert(!KosPlatform::isBluetoothBlocked(radios.path()));
        writeRadio(QStringLiteral("rfkill0"), "wlan\n", "1\n");
        writeRadio(QStringLiteral("rfkill1"), "bluetooth\n", "0\n");
        assert(!KosPlatform::isBluetoothBlocked(radios.path()));
        writeRadio(QStringLiteral("rfkill2"), "bluetooth\n", "1\n");
        assert(KosPlatform::isBluetoothBlocked(radios.path()));
    }

    // 7. Lifting the block is one event for all Bluetooth radios.
    {
        const QString device = supplies.filePath(QStringLiteral("rfkill"));
        assert(!KosPlatform::unblockBluetooth(device));
        QFile file(device);
        assert(file.open(QIODevice::ReadWrite));
        assert(KosPlatform::unblockBluetooth(device));
        const QByteArray event = file.readAll();
        assert(event == QByteArray::fromHex("0000000002030000"));
    }

    return 0;
}
