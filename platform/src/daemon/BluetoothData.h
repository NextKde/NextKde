#pragma once

#include <QDir>
#include <QFile>
#include <QJsonObject>
#include <QString>
#include <QVariantMap>
#include <optional>

namespace KosPlatform {

inline QString resolveBluetoothDeviceIcon(const QVariantMap &device)
{
    const QString explicitIcon = device.value(QStringLiteral("Icon")).toString().trimmed();
    if (!explicitIcon.isEmpty())
        return explicitIcon;

    if (device.contains(QStringLiteral("Appearance"))) {
        bool ok = false;
        const quint32 appearance = device.value(QStringLiteral("Appearance")).toUInt(&ok);
        if (ok && appearance > 0) {
            switch (appearance) {
            case 961: // HID Keyboard (0x03C1)
                return QStringLiteral("input-keyboard");
            case 962: // HID Mouse (0x03C2)
                return QStringLiteral("input-mouse");
            case 963: // HID Joystick (0x03C3)
            case 964: // HID Gamepad (0x03C4)
                return QStringLiteral("input-gaming");
            case 965: // HID Digitizer Tablet (0x03C5)
                return QStringLiteral("input-tablet");
            default:
                break;
            }
            const quint32 category = appearance >> 6;
            if (category == 1)
                return QStringLiteral("phone");
            if (category == 2)
                return QStringLiteral("computer");
            if (category == 3)
                return QStringLiteral("watch");
            if (category == 33 || category == 34)
                return QStringLiteral("audio-headphones");
        }
    }

    if (device.contains(QStringLiteral("Class"))) {
        bool ok = false;
        const quint32 cod = device.value(QStringLiteral("Class")).toUInt(&ok);
        if (ok && cod > 0) {
            const quint32 major = (cod >> 8) & 0x1Fu;
            const quint32 minor = (cod >> 2) & 0x3Fu;
            switch (major) {
            case 1:
                return QStringLiteral("computer");
            case 2:
                return QStringLiteral("phone");
            case 4: // Audio/Video
                if (minor == 1 || minor == 2 || minor == 6)
                    return QStringLiteral("audio-headphones");
                if (minor >= 11 && minor <= 16)
                    return QStringLiteral("video-display");
                return QStringLiteral("audio-card");
            case 5: // Peripheral
                if ((minor & 0x30u) == 0x20u)
                    return QStringLiteral("input-mouse");
                if ((minor & 0x10u) != 0u)
                    return QStringLiteral("input-keyboard");
                if ((minor & 0x0Fu) == 1u || (minor & 0x0Fu) == 2u)
                    return QStringLiteral("input-gaming");
                break;
            case 6: // Imaging
                if ((minor & 0x20u) != 0u)
                    return QStringLiteral("printer");
                if ((minor & 0x08u) != 0u)
                    return QStringLiteral("camera-photo");
                break;
            case 7: // Wearable
                return QStringLiteral("watch");
            default:
                break;
            }
        }
    }

    return {};
}

inline std::optional<int> readSysfsBluetoothBattery(
    const QString &address,
    const QString &powerSupplyRoot = QStringLiteral("/sys/class/power_supply"))
{
    const QString normalized = address.trimmed().toLower();
    if (normalized.isEmpty())
        return std::nullopt;

    const QDir rootDir(powerSupplyRoot);
    if (!rootDir.exists() || !rootDir.isReadable())
        return std::nullopt;

    const QStringList entries = rootDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &entry : entries.mid(0, 64)) {
        if (!entry.toLower().contains(normalized))
            continue;
        QFile capacityFile(powerSupplyRoot + QLatin1Char('/') + entry + QStringLiteral("/capacity"));
        if (!capacityFile.open(QIODevice::ReadOnly))
            continue;
        const QByteArray raw = capacityFile.read(32).trimmed();
        if (capacityFile.error() != QFileDevice::NoError || raw.isEmpty())
            continue;
        bool ok = false;
        const int percent = raw.toInt(&ok);
        if (ok && percent >= 0 && percent <= 100)
            return percent;
    }
    return std::nullopt;
}

inline QJsonObject buildBluetoothDeviceObject(
    const QVariantMap &device,
    const QVariantMap &battery,
    const QString &powerSupplyRoot = QStringLiteral("/sys/class/power_supply"))
{
    const QString address = device.value(QStringLiteral("Address")).toString().trimmed();
    // Alias is the name the user gave the device, or else the same as Name.
    QString name = device.value(QStringLiteral("Alias")).toString().trimmed();
    if (name.isEmpty())
        name = device.value(QStringLiteral("Name")).toString().trimmed();
    if (name.isEmpty())
        name = address;

    const bool paired = device.value(QStringLiteral("Paired")).toBool();
    const bool connected = device.value(QStringLiteral("Connected")).toBool();

    QJsonObject result{
        {QStringLiteral("address"), address},
        {QStringLiteral("name"), name},
        {QStringLiteral("paired"), paired},
        {QStringLiteral("connected"), connected},
    };

    const QString icon = resolveBluetoothDeviceIcon(device);
    if (!icon.isEmpty())
        result.insert(QStringLiteral("icon"), icon);

    if (connected) {
        std::optional<int> percent;
        if (battery.contains(QStringLiteral("Percentage"))) {
            bool ok = false;
            const int value = battery.value(QStringLiteral("Percentage")).toInt(&ok);
            if (ok && value >= 0 && value <= 100)
                percent = value;
        }
        if (!percent && !address.isEmpty())
            percent = readSysfsBluetoothBattery(address, powerSupplyRoot);
        if (percent)
            result.insert(QStringLiteral("battery"), *percent);
    }

    return result;
}

} // namespace KosPlatform
