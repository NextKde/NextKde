#pragma once

#include <KService>

#include <QJsonArray>
#include <QList>
#include <QStringList>
#include <QUrl>

#include <optional>

class KJob;
class QObject;

namespace KosPlatform::NewWindowLaunch {

enum class Kind {
    Standard,
    Action,
    Exec,
};

struct Plan {
    Kind kind = Kind::Standard;
    std::optional<KServiceAction> action;
    QStringList argv;
};

bool isSingleMainWindow(const KService::Ptr &service);
std::optional<KServiceAction> declaredNewWindowAction(const KService::Ptr &service);
// The action an entry declares under this id, for a caller that names one.
std::optional<KServiceAction> declaredAction(const KService::Ptr &service, const QString &id);
bool desktopFileLaunchAllowed(const KService::Ptr &service);
Plan plan(const KService::Ptr &service, const QList<QUrl> &urls,
          bool desktopLaunchAllowed);
KJob *createJob(const Plan &plan, const KService::Ptr &service, QObject *parent);
QJsonArray launchedPids(KJob *job);

} // namespace KosPlatform::NewWindowLaunch
