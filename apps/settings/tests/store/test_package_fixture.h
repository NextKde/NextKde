#pragma once

#include <QDir>
#include <QFile>
#include <QUrl>
#include <QVariantMap>

inline QVariantMap testPackageFields(const QString& directory, const QVariantMap& overrides = {})
{
    QDir root(directory);
    QFile icon(root.filePath("test-package.png"));
    const auto png = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a9sAAAAASUVORK5CYII=");
    if (!icon.open(QIODevice::WriteOnly) || icon.write(png) != png.size()) return {};
    icon.close();
    QVariantMap fields{{"appId", "org.example.Notes"}, {"name", "Test notes"},
        {"icon", QUrl::fromLocalFile(icon.fileName())}, {"version", "1.0.0-rc.1"}, {"sha256", QString(64, 'a')},
        {"releaseUrl", "https://github.com/Example/Notes/releases/download/v1.0.0-rc.1/notes.flatpak"}};
    fields.insert(overrides);
    return fields;
}
