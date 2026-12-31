#include "NativeBundlePrivate.h"

#include <QBuffer>
#include <QImageReader>

namespace NativeBundle {
namespace {
void check(bool ok)
{
    require(ok, "NATIVE_ARCHIVE", "Unsafe or inconsistent native archive.");
}

// Narrow, canonical POSIX ustar profile. No filesystem extraction, extension
// records, prefix, device metadata, links or file permissions from the input.
QByteArray header(const QByteArray &name, qsizetype size)
{
    QByteArray h(512, '\0');
    h.replace(0, name.size(), name);
    h.replace(100, 7, name == "bin/app" ? "0000755" : "0000644");
    h.replace(108, 7, "0000000");
    h.replace(116, 7, "0000000");
    h.replace(124, 11, QByteArray::number(qlonglong(size), 8).rightJustified(11, '0'));
    h.replace(136, 11, "00000000000");
    h.replace(148, 8, "        ");
    h[156] = '0';
    h.replace(257, 8, QByteArray("ustar\0" "00", 8));
    uint checksum = 0;
    for (const unsigned char c : h) checksum += c;
    h.replace(148, 7, QByteArray::number(checksum, 8).rightJustified(6, '0') + '\0');
    return h;
}
bool zeroes(QByteArrayView bytes)
{
    return std::all_of(bytes.begin(), bytes.end(), [](char c) { return !c; });
}
}

bool allowedFile(const QString &name)
{
    return name == "bin/app" || name == "share/icon.png"
        || (matches("licenses/[A-Za-z0-9][A-Za-z0-9._-]{0,79}", name) && !name.contains(".."));
}

Files unpack(const QByteArray &archive, const Selection &package, const AppCatalog::Cancelled &cancelled)
{
    const QByteArrayView input(archive);
    check(input.size() == package.bytes && input.size() <= MaxBytes && input.size() % 512 == 0);
    Files files;
    qsizetype offset = 0, total = 0;
    while (input.size() - offset >= 512 && input[offset] != '\0') {
        checkpoint(cancelled);
        const auto record = input.sliced(offset, 512);
        const auto length = record.first(100).indexOf('\0');
        check(length > 0 && files.size() < 18);
        const auto name = QString::fromLatin1(record.first(length));
        check(allowedFile(name) && !files.contains(name));
        bool ok = false;
        const auto size = record.sliced(124, 11).toByteArray().toLongLong(&ok, 8);
        check(ok && size > 0 && size <= MaxBytes && total + size <= package.installed);
        check(record == header(name.toLatin1(), size));
        offset += 512;
        const auto padded = (size + 511) & ~qint64(511);
        check(padded <= input.size() - offset && zeroes(input.sliced(offset + size, padded - size)));
        if (name.startsWith("licenses/")) check(size <= 1024 * 1024);
        if (name == "share/icon.png") check(size <= 512 * 1024);
        files.insert(name, input.sliced(offset, size).toByteArray());
        offset += padded;
        total += size;
    }
    check(total == package.installed && input.size() - offset >= 1024 && zeroes(input.sliced(offset)));
    check(files.size() >= 3 && files.contains("bin/app") && files.contains("share/icon.png"));
    QBuffer icon(&files["share/icon.png"]);
    check(icon.open(QIODevice::ReadOnly));
    QImageReader image(&icon, "png");
    image.setAutoDetectImageFormat(false);
    const QSize size = image.size();
    check(!size.isEmpty() && size.width() <= 1024 && size.height() <= 1024 && !image.read().isNull());
    validateElf(files.value("bin/app"), package.arch);
    return files;
}
}
