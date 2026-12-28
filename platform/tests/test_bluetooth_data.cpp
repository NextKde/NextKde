#include "../src/daemon/BluetoothData.h"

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

    // 2. Disconnected device renamed by the user; keeps its icon but omits stale battery.
    {
        const QVariantMap device{
            {QStringLiteral("Address"), QStringLiteral("DC:35:62:2F:90:5B")},
            {QStringLiteral("Name"), QStringLiteral("AULA-F108Pro-1")},
            {QStringLiteral("Alias"), QStringLiteral("Desk keyboard")},
            {QStringLiteral("Icon"), QStringLiteral("input-keyboard")},
            {QStringLiteral("Paired"), true},
            {QStringLiteral("Connected"), false},
        };
        const QVariantMap battery{
            {QStringLiteral("Percentage"), QVariant::fromValue(static_cast<uchar>(50))},
        };
        const QJsonObject obj = KosPlatform::buildBluetoothDeviceObject(device, battery, supplies.path());
        assert(obj.value(QStringLiteral("name")).toString() == QStringLiteral("Desk keyboard"));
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

    return 0;
}
