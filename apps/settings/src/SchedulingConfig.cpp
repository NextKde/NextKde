#include "SchedulingConfig.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <cerrno>
#include <sys/stat.h>

QString SchedulingConfig::update(
    const QString& path, const std::function<void(QJsonObject&)>& mutate)
{
    QJsonObject object;
    const QString readError = QStringLiteral("Could not read the scheduling configuration");
    const QString saveError = QStringLiteral("Could not save the scheduling configuration");
    const QByteArray name = QFile::encodeName(path);
    struct stat before {};
    const bool exists = ::stat(name.constData(), &before) == 0;
    if (!exists) {
        if (errno == ENOTDIR)
            return saveError;
        if (errno != ENOENT)
            return readError;
    } else {
        QFile in(path);
        if (!S_ISREG(before.st_mode) || !in.open(QIODevice::ReadOnly))
            return readError;
        const QByteArray content = in.readAll();
        // A short read can look like an empty file or even a valid JSON object.
        if (in.error() != QFileDevice::NoError || content.size() != before.st_size)
            return readError;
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
        || out.write(json) != json.size())
        return saveError;

    // A manual edit may have replaced the file since we read it. On first
    // creation, also refuse to replace a dangling link or a newly created file.
    struct stat current {};
    if (exists) {
        if (::stat(name.constData(), &current) != 0 || current.st_dev != before.st_dev
            || current.st_ino != before.st_ino || current.st_size != before.st_size
            || current.st_mtim.tv_sec != before.st_mtim.tv_sec
            || current.st_mtim.tv_nsec != before.st_mtim.tv_nsec)
            return readError;
    } else if (::lstat(name.constData(), &current) == 0 || errno != ENOENT) {
        return readError;
    }
    if (!out.commit())
        return saveError;
    return { };
}
