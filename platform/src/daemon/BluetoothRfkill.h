#pragma once

#include <QDir>
#include <QFile>
#include <QString>

#include <cstring>
#include <linux/rfkill.h>

namespace KosPlatform {

// Plasma turns Bluetooth off by blocking the radio, not only the adapter. BlueZ
// then refuses to switch the adapter on until the block is gone.
inline bool isBluetoothBlocked(const QString &root = QStringLiteral("/sys/class/rfkill"))
{
    const auto read = [&root](const QString &entry, const char *name) {
        QFile file(root + QLatin1Char('/') + entry + QLatin1Char('/') + QLatin1String(name));
        return file.open(QIODevice::ReadOnly) ? file.read(32).trimmed() : QByteArray();
    };
    for (const QString &entry : QDir(root).entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        if (read(entry, "type") == "bluetooth" && read(entry, "soft") == "1")
            return true;
    }
    return false;
}

// Lifts the software block of all Bluetooth radios, as Plasma does. The user of
// the active session may write to the device.
inline bool unblockBluetooth(const QString &device = QStringLiteral("/dev/rfkill"))
{
    rfkill_event event;
    std::memset(&event, 0, sizeof(event));
    event.type = RFKILL_TYPE_BLUETOOTH;
    event.op = RFKILL_OP_CHANGE_ALL;
    QFile file(device);
    return file.open(QIODevice::WriteOnly | QIODevice::ExistingOnly | QIODevice::Unbuffered)
        && file.write(reinterpret_cast<const char *>(&event), sizeof(event)) == sizeof(event);
}

} // namespace KosPlatform
