#include "PlatformServer.h"

#include <KIO/ApplicationLauncherJob>
#include <KIO/CommandLauncherJob>
#include <KIO/DesktopExecParser>
#include <KAuthorized>
#include <KDesktopFile>
#include <KService>
#include <QJsonArray>
#include <QJsonValue>
#include <QList>
#include <QUrl>
#include <QDate>
#include <QTimer>
#include <QSet>
#include <QFutureWatcher>
#include <QRegularExpression>
#include <QtConcurrentRun>
#include <KShell>
#include <optional>
#include "IndependentAppWidgets.h"

namespace KosPlatform {

namespace {

// Plasma's "Open a new window" rule: an entry advertises another window
// through an action whose name mentions a new window, e.g. `new-window`,
// `NewWindow` or `WindowNew`.
std::optional<KServiceAction> declaredNewWindowAction(const KService::Ptr &service)
{
    const QList<KServiceAction> actions = service->actions();
    for (const KServiceAction &action : actions) {
        const QString name = action.name();
        const QString lower = name.toLower();
        if ((lower.startsWith(QLatin1String("new")) && lower.endsWith(QLatin1String("window")))
            || name == QLatin1String("WindowNew")) {
            return action;
        }
    }
    return std::nullopt;
}

// Mirrors ApplicationLauncherJob's security checks. The job keeps them for
// the normal and action paths, but a hand-built command job must not skip a
// refused or untrusted entry.
bool desktopFileLaunchAllowed(const KService::Ptr &service)
{
    if (!KAuthorized::authorize(QStringLiteral("run_desktop_files")))
        return false;
    const QString entryPath = service->entryPath();
    return entryPath.isEmpty() || KDesktopFile::isAuthorizedDesktopFile(entryPath);
}

// Builds the job that opens an additional window instead of raising the one
// the application already has. Returns nullptr when the entry offers no way
// to do better than a normal launch.
KJob *newWindowJob(const KService::Ptr &service, const QList<QUrl> &urls, QObject *parent)
{
    // An entry that declares a new-window action knows how to open another
    // window, including through D-Bus ActivateAction. Actions cannot carry
    // URLs, so a request that opens files keeps the normal path.
    if (urls.isEmpty()) {
        if (const std::optional<KServiceAction> action = declaredNewWindowAction(service))
            return new KIO::ApplicationLauncherJob(*action, parent);
    }

    // A plain Exec launch already starts another instance. Only a
    // D-Bus-activatable entry needs help: KIO activates it through
    // org.freedesktop.Application.Activate, which raises the window the
    // application already has, so start the Exec line as a new process.
    if (!service->property<bool>(QStringLiteral("DBusActivatable")))
        return nullptr;
    // SingleMainWindow promises a single window; a second process would only
    // forward to the first one.
    if (service->property<bool>(QStringLiteral("SingleMainWindow"))
        || service->property<bool>(QStringLiteral("X-GNOME-SingleWindow"))) {
        return nullptr;
    }
    if (!desktopFileLaunchAllowed(service))
        return nullptr; // Let the standard job report the refusal.

    const KIO::DesktopExecParser parser(*service, urls);
    const QStringList argv = parser.resultingArguments();
    if (argv.isEmpty())
        return nullptr;
    auto *job = new KIO::CommandLauncherJob(argv.first(), argv.mid(1), parent);
    job->setDesktopName(service->desktopEntryName());
    if (!service->workingDirectory().isEmpty())
        job->setWorkingDirectory(service->workingDirectory());
    return job;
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

} // namespace

bool PlatformServer::handleApplication(QLocalSocket *socket,
                                       const QJsonObject &request)
{
    const QString op = operation(request);
    if (op == QLatin1String("application.widget-snapshot") || op == QLatin1String("application.widget-open")) {
        const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
        const QString key = payload.value(QStringLiteral("app")).toString();
        if (!IndependentAppWidgets::supported(key)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-widget-app"), QStringLiteral("Unsupported widget application"), false);
            return true;
        }
        const bool opening = op == QLatin1String("application.widget-open");
        QStringList arguments;
        const QJsonObject options = payload.value(QStringLiteral("options")).toObject();
        const QSet<QString> allowed = key == QLatin1String("calendar")
            ? QSet<QString>{QStringLiteral("date"), QStringLiteral("view"), QStringLiteral("item")}
            : QSet<QString>{QStringLiteral("location")};
        for (auto it = options.begin(); it != options.end(); ++it) {
            const QString value = it.value().toString();
            const bool valid = allowed.contains(it.key()) && it.value().isString()
                && !value.isEmpty() && value.size() <= 512
                && !value.contains(QRegularExpression(QStringLiteral("[\\x00-\\x1f\\x7f]")))
                && (it.key() != QLatin1String("date") || (QDate::fromString(value, Qt::ISODate).isValid()
                    && QDate::fromString(value, Qt::ISODate).toString(Qt::ISODate) == value))
                && (it.key() != QLatin1String("view") || QStringList{QStringLiteral("today"), QStringLiteral("reminders"),
                    QStringLiteral("day"), QStringLiteral("week"), QStringLiteral("month"), QStringLiteral("year")}.contains(value));
            if (!valid) {
                respond(socket, request, false, {}, QStringLiteral("invalid-widget-options"), QStringLiteral("Invalid widget navigation arguments"), false);
                return true;
            }
            arguments << QStringLiteral("--") + it.key() << value;
        }
        if (payload.contains(QStringLiteral("options")) && !payload.value(QStringLiteral("options")).isObject()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-widget-options"), QStringLiteral("Invalid widget navigation arguments"), false);
            return true;
        }
        const QString token = payload.value(QStringLiteral("sourceToken")).toString();
        if (opening && token.size() != 64) {
            respond(socket, request, false, {}, QStringLiteral("source-changed"), QStringLiteral("Application source changed; refresh the widget"), true);
            return true;
        }
        const QString flight = QStringLiteral("widget:") + key + QStringLiteral(":snapshot");
        if (m_widgetTimedOut.contains(key) || (m_widgetQueries.contains(key) && (opening || m_widgetOpening.contains(key)))) {
            respond(socket, request, false, {}, QStringLiteral("widget-query-busy"),
                    QStringLiteral("Application inspection is still running; installation state is unknown"), true);
            return true;
        }
        if (opening) {
            if (m_widgetOpening.contains(key)) {
                respond(socket, request, false, {}, QStringLiteral("busy"), QStringLiteral("Application launch is already in progress"), true);
                return true;
            }
            m_widgetOpening.insert(key);
        } else if (queueIfInFlight(flight, socket, request)) {
            return true;
        }
        m_widgetQueries.insert(key);
        const auto control = std::make_shared<IndependentAppWidgets::QueryControl>();
        const auto timedOut = std::make_shared<bool>(false);
        auto *watcher = new QFutureWatcher<QJsonObject>(this);
        auto *deadline = new QTimer(watcher);
        deadline->setSingleShot(true);
        const QPointer<QLocalSocket> guarded(socket);
        const auto expire = [this, control, timedOut, key, opening, guarded, request, flight] {
            if (*timedOut) return;
            *timedOut = true;
            control->cancel();
            m_widgetTimedOut.insert(key);
            if (opening) {
                m_widgetOpening.remove(key);
                respond(guarded.data(), request, false, {}, QStringLiteral("widget-query-timeout"),
                        QStringLiteral("Application inspection timed out; installation state is unknown"), true);
            } else {
                completeInFlight(flight, false, {}, QStringLiteral("widget-query-timeout"),
                                 QStringLiteral("Application inspection timed out; installation state is unknown"), true);
            }
        };
        connect(deadline, &QTimer::timeout, this, expire);
        if (opening) connect(socket, &QLocalSocket::disconnected, watcher, [control] { control->cancel(); });
        connect(watcher, &QObject::destroyed, this, [control] { control->cancel(); });
        deadline->start(15000);
        connect(watcher, &QFutureWatcher<QJsonObject>::finished, this,
                [this, watcher, deadline, control, timedOut, expire, guarded, request, key, opening, flight, token, arguments] {
            const auto result = watcher->result();
            deadline->stop();
            if (control->expired()) expire();
            m_widgetQueries.remove(key);
            m_widgetTimedOut.remove(key);
            watcher->deleteLater();
            if (*timedOut) return;
            if (!opening) {
                completeInFlight(flight, true, result);
                return;
            }
            if (!guarded || guarded->state() != QLocalSocket::ConnectedState) {
                m_widgetOpening.remove(key);
                return;
            }
            if (!result.value(QStringLiteral("installed")).toBool()
                || result.value(QStringLiteral("sourceToken")).toString() != token) {
                m_widgetOpening.remove(key);
                respond(guarded.data(), request, false, {}, QStringLiteral("source-changed"), QStringLiteral("Application installation changed; refresh the widget"), true);
                return;
            }
            if (!IndependentAppWidgets::launchEntryMatches(result)) {
                m_widgetOpening.remove(key);
                respond(guarded.data(), request, false, {}, QStringLiteral("source-changed"), QStringLiteral("Application entry or deployment changed"), true);
                return;
            }
            KService::Ptr service(new KService(result.value(QStringLiteral("entryPath")).toString()));
            if (!service->isApplication() || service->exec() != result.value(QStringLiteral("command")).toString()
                || !IndependentAppWidgets::launchEntryMatches(result)) {
                m_widgetOpening.remove(key);
                respond(guarded.data(), request, false, {}, QStringLiteral("source-changed"), QStringLiteral("Application entry changed"), true);
                return;
            }
            // Include the final local checks in the preflight deadline too.
            if (control->expired()) {
                m_widgetOpening.remove(key);
                respond(guarded.data(), request, false, {}, QStringLiteral("widget-query-timeout"),
                        QStringLiteral("Application inspection timed out; installation state is unknown"), true);
                return;
            }
            QString exec = service->exec();
            for (const auto &argument : arguments) {
                QString escaped = argument;
                escaped.replace(QLatin1Char('%'), QStringLiteral("%%"));
                exec += QLatin1Char(' ') + KShell::quoteArg(escaped);
            }
            service->setExec(exec);
            launchDesktopService(guarded.data(), request, service, {}, false, key);
        });
        watcher->setFuture(QtConcurrent::run([key, control] { return IndependentAppWidgets::snapshot(key, control); }));
        return true;
    }
    if (op != QStringLiteral("application.launch"))
        return false;

    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    const QString desktopId = payload.value(QStringLiteral("desktopId")).toString().trimmed();
    if (desktopId.isEmpty() || desktopId.contains(QChar('/'))
        || desktopId.contains(QChar('\\')) || desktopId.size() > 255) {
        respond(socket, request, false, {}, QStringLiteral("invalid-desktop-id"),
                QStringLiteral("应用标识无效"), false);
        return true;
    }

    const KService::Ptr service = KService::serviceByStorageId(desktopId);
    if (!service || !service->isApplication()) {
        respond(socket, request, false, {}, QStringLiteral("application-not-found"),
                QStringLiteral("应用启动器不存在"), false);
        return true;
    }

    QList<QUrl> urls;
    const QJsonValue urlsValue = payload.value(QStringLiteral("urls"));
    if (!urlsValue.isUndefined() && !urlsValue.isArray()) {
        respond(socket, request, false, {}, QStringLiteral("invalid-urls"),
                QStringLiteral("应用 URL 参数无效"), false);
        return true;
    }
    const QJsonArray urlArray = urlsValue.toArray();
    if (urlArray.size() > 64) {
        respond(socket, request, false, {}, QStringLiteral("too-many-urls"),
                QStringLiteral("应用 URL 参数过多"), false);
        return true;
    }
    for (const QJsonValue &value : urlArray) {
        if (!value.isString()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-urls"),
                    QStringLiteral("应用 URL 参数无效"), false);
            return true;
        }
        const QUrl url = QUrl::fromUserInput(value.toString());
        if (!url.isValid()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-urls"),
                    QStringLiteral("应用 URL 参数无效"), false);
            return true;
        }
        urls.append(url);
    }

    const QJsonValue newWindowValue = payload.value(QStringLiteral("newWindow"));
    if (!newWindowValue.isUndefined() && !newWindowValue.isBool()) {
        respond(socket, request, false, {}, QStringLiteral("invalid-new-window"),
                QStringLiteral("应用新窗口参数无效"), false);
        return true;
    }

    launchDesktopService(socket, request, service, urls, newWindowValue.toBool());
    return true;
}

void PlatformServer::launchDesktopService(QLocalSocket *socket, const QJsonObject &request,
                                          const KService::Ptr &service, const QList<QUrl> &urls,
                                          bool newWindow, const QString &widgetKey)
{
    if (!service || !service->isApplication()) {
        m_widgetOpening.remove(widgetKey);
        respond(socket, request, false, {}, QStringLiteral("invalid-desktop-file"),
                QStringLiteral("应用启动器无效"), false);
        return;
    }
    KJob *job = newWindow ? newWindowJob(service, urls, this) : nullptr;
    if (!job) {
        auto *launcher = new KIO::ApplicationLauncherJob(service, this);
        launcher->setUrls(urls);
        job = launcher;
    }
    connect(job, &QObject::destroyed, this, [this, widgetKey] {
        m_widgetOpening.remove(widgetKey);
    });
    const QPointer<QLocalSocket> guardedSocket(socket);
    connect(job, &KJob::result, this,
            [this, guardedSocket, request, job]() {
        if (job->error() != 0) {
            respond(guardedSocket.data(), request, false, {},
                    QStringLiteral("application-launch-failed"),
                    job->errorText().isEmpty() ? QStringLiteral("应用启动失败")
                                               : job->errorText(),
                    true);
            return;
        }
        respond(guardedSocket.data(), request, true,
                QJsonObject{{QStringLiteral("started"), true},
                            {QStringLiteral("pids"), launchedPids(job)}});
    });
    job->start();
}

} // namespace KosPlatform
