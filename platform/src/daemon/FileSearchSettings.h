#pragma once

#include <QJsonObject>
#include <QStringList>

namespace KosPlatform {

// User choices only. The catalogue and queries never enter this file.
struct FileSearchSettings {
    bool useDefaultRoots = true;
    QStringList folders;
    QString error;

    static FileSearchSettings load();
    static bool save(const QJsonObject &payload, FileSearchSettings &settings, QString &error);
    QJsonObject snapshot() const;
    QStringList roots() const;
};

} // namespace KosPlatform
