#include "FileSearchSettings.h"
#include "FileSearch.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QStandardPaths>

namespace KosPlatform {
namespace {
QString settingsPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
        + QStringLiteral("/NextKde/search.json");
}

bool parse(const QJsonObject &value, FileSearchSettings &settings)
{
    if (!value.value("useDefaultRoots").isBool() || !value.value("folders").isArray()
        || value.value("folders").toArray().size() > 32)
        return false;
    settings.useDefaultRoots = value.value("useDefaultRoots").toBool();
    settings.folders.clear();
    for (const auto &item : value.value("folders").toArray()) {
        const QString raw = item.toString();
        const QString path = QDir::cleanPath(raw);
        if (!item.isString() || raw.contains(QChar::Null) || raw.size() > 4096
            || !QDir::isAbsolutePath(raw) || path == "/" || path == QDir::homePath()
            || path.contains("/."))
            return false;
        if (!settings.folders.contains(path))
            settings.folders.append(path);
    }
    return true;
}
}

FileSearchSettings FileSearchSettings::load()
{
    FileSearchSettings settings;
    QFile file(settingsPath());
    if (!file.exists())
        return settings;
    if (file.open(QIODevice::ReadOnly) && file.size() <= 256 * 1024) {
        QJsonParseError error;
        const auto document = QJsonDocument::fromJson(file.readAll(), &error);
        if (error.error == QJsonParseError::NoError && document.isObject()
            && document.object().value("version").toInt() == 1
            && parse(document.object(), settings))
            return settings;
    }
    // A damaged preference file must not silently expand the search scope.
    settings.useDefaultRoots = false;
    settings.folders.clear();
    settings.error = QStringLiteral("Search settings could not be read. Save the search folders again.");
    return settings;
}

bool FileSearchSettings::save(const QJsonObject &payload, FileSearchSettings &settings, QString &error)
{
    FileSearchSettings next;
    if (!parse(payload, next)) {
        error = QStringLiteral("Choose up to 32 absolute folder paths, excluding Home, hidden folders and the filesystem root.");
        return false;
    }
    const QString path = settingsPath();
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) {
        error = QStringLiteral("Search settings could not be saved.");
        return false;
    }
    QSaveFile file(path);
    const QByteArray data = QJsonDocument(QJsonObject{
        {"version", 1}, {"useDefaultRoots", next.useDefaultRoots},
        {"folders", QJsonArray::fromStringList(next.folders)}}).toJson();
    if (!file.open(QIODevice::WriteOnly) || file.write(data) != data.size() || !file.commit()) {
        error = QStringLiteral("Search settings could not be saved.");
        return false;
    }
    settings = next;
    return true;
}

QJsonObject FileSearchSettings::snapshot() const
{
    return {{"useDefaultRoots", useDefaultRoots}, {"folders", QJsonArray::fromStringList(folders)},
            {"defaultFolders", QJsonArray::fromStringList(FileSearch::standardRoots())},
            {"configurationError", error}};
}

QStringList FileSearchSettings::roots() const
{
    QStringList result = useDefaultRoots ? FileSearch::standardRoots() : QStringList{};
    result.append(folders);
    result.removeDuplicates();
    return result;
}
} // namespace KosPlatform
