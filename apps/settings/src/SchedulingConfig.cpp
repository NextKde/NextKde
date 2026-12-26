#include "SchedulingConfig.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>

QString SchedulingConfig::update(
    const QString& path, const std::function<void(QJsonObject&)>& mutate)
{
    QJsonObject object;
    QFile in(path);
    if (in.exists()) {
        if (!in.open(QIODevice::ReadOnly))
            return QStringLiteral("Could not read the scheduling configuration");
        const QByteArray content = in.readAll();
        const QJsonDocument document = QJsonDocument::fromJson(content);
        // An empty file has nothing to lose.
        if (!document.isObject() && !content.trimmed().isEmpty())
            return QStringLiteral("The scheduling configuration (fg-sched/config.json) is damaged; "
                                  "it was left unchanged");
        object = document.object();
        in.close();
    }
    mutate(object);
    QSaveFile out(path);
    const QByteArray json = QJsonDocument(object).toJson(QJsonDocument::Indented);
    if (!QDir().mkpath(QFileInfo(path).absolutePath()) || !out.open(QIODevice::WriteOnly)
        || out.write(json) != json.size() || !out.commit())
        return QStringLiteral("Could not save the scheduling configuration");
    return { };
}
