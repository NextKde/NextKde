#include "NewWindowLaunch.h"

#include <KIO/ApplicationLauncherJob>
#include <KIO/CommandLauncherJob>
#include <KIO/DesktopExecParser>
#include <KAuthorized>
#include <KDesktopFile>
#include <QFileInfo>

namespace KosPlatform::NewWindowLaunch {

namespace {

bool hasSingleMainWindowProperty(const KService::Ptr &service)
{
    return service->property<bool>(QStringLiteral("SingleMainWindow"))
        || service->property<bool>(QStringLiteral("X-GNOME-SingleWindow"));
}

} // namespace

bool isSingleMainWindow(const KService::Ptr &service)
{
    return service && hasSingleMainWindowProperty(service);
}

// Plasma's "Open a new window" rule accepts only the established internal
// action names. Broader name matching would turn private, incognito, blank and
// profile actions into an ordinary "new window".
std::optional<KServiceAction> declaredNewWindowAction(const KService::Ptr &service)
{
    if (!service)
        return std::nullopt;
    const QList<KServiceAction> actions = service->actions();
    for (const KServiceAction &action : actions) {
        const QString name = action.name();
        if (name == QLatin1String("new-window")
            || name == QLatin1String("NewWindow")
            || name == QLatin1String("WindowNew")) {
            return action;
        }
    }
    return std::nullopt;
}

std::optional<KServiceAction> declaredAction(const KService::Ptr &service, const QString &id)
{
    if (!service || id.isEmpty())
        return std::nullopt;
    const QList<KServiceAction> actions = service->actions();
    for (const KServiceAction &action : actions) {
        if (!action.isSeparator() && action.name() == id)
            return action;
    }
    return std::nullopt;
}

// Mirrors ApplicationLauncherJob's security checks, and additionally refuses
// entries writable by group or others even when KDesktopFile trusts the owner.
// The job keeps these checks for the normal and action paths, but a hand-built
// command job must not skip a refused or untrusted entry.
bool desktopFileLaunchAllowed(const KService::Ptr &service)
{
    if (!service)
        return false;
    if (!KAuthorized::authorize(QStringLiteral("run_desktop_files")))
        return false;
    const QString entryPath = service->entryPath();
    if (entryPath.isEmpty())
        return true;

    // KDesktopFile trusts files owned by root even when group or others can
    // write to them. Refuse those entries regardless of the current UID.
    const QFileInfo entryInfo(entryPath);
    if (entryInfo.permissions() & (QFileDevice::WriteGroup | QFileDevice::WriteOther))
        return false;

    return KDesktopFile::isAuthorizedDesktopFile(entryPath);
}

Plan plan(const KService::Ptr &service, const QList<QUrl> &urls,
          bool desktopLaunchAllowed)
{
    Plan result;
    if (!service || !service->isApplication())
        return result;

    // Promise a single window before considering an action: an entry that
    // advertises one must not be sent through a new-window action.
    if (hasSingleMainWindowProperty(service))
        return result;

    // Actions describe the action alone and cannot carry the requested URLs.
    if (urls.isEmpty()) {
        if (const std::optional<KServiceAction> action = declaredNewWindowAction(service)) {
            result.kind = Kind::Action;
            result.action = action;
            return result;
        }
    }

    // A plain Exec launch already starts another instance. Only a
    // D-Bus-activatable entry needs help: KIO activates it through
    // org.freedesktop.Application.Activate, which raises the window the
    // application already has, so start the Exec line as a new process.
    if (!service->property<bool>(QStringLiteral("DBusActivatable")))
        return result;
    if (!desktopLaunchAllowed)
        return result;

    const KIO::DesktopExecParser parser(*service, urls);
    result.argv = parser.resultingArguments();
    if (!result.argv.isEmpty())
        result.kind = Kind::Exec;
    return result;
}

KJob *createJob(const Plan &plan, const KService::Ptr &service, QObject *parent)
{
    switch (plan.kind) {
    case Kind::Standard:
        return nullptr;
    case Kind::Action:
        if (!plan.action)
            return nullptr;
        return new KIO::ApplicationLauncherJob(*plan.action, parent);
    case Kind::Exec: {
        if (!service || plan.argv.isEmpty())
            return nullptr;
        auto *job = new KIO::CommandLauncherJob(plan.argv.first(), plan.argv.mid(1), parent);
        job->setDesktopName(service->desktopEntryName());
        if (!service->workingDirectory().isEmpty())
            job->setWorkingDirectory(service->workingDirectory());
        return job;
    }
    }
    return nullptr;
}

// KIO's launcher jobs have no Q_OBJECT of their own, so qobject_cast cannot
// distinguish them; RTTI can.
QJsonArray launchedPids(KJob *job)
{
    QJsonArray pids;
    if (auto *launcher = dynamic_cast<KIO::ApplicationLauncherJob *>(job)) {
        for (const qint64 pid : launcher->pids())
            pids.append(pid);
    } else if (auto *command = dynamic_cast<KIO::CommandLauncherJob *>(job)) {
        if (command->pid() > 0)
            pids.append(command->pid());
    }
    return pids;
}

} // namespace KosPlatform::NewWindowLaunch
