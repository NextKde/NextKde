#include "PlatformServer.h"
#include "Shortcuts.h"
#include "PlatformDbus.h"
#include "PlatformPaths.h"

#include <QCryptographicHash>
#include <QDir>
#include <QTimer>
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusVariant>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QProcess>
#include <QProcessEnvironment>
#include <QSet>
#include <QStandardPaths>
#include <QStringList>
#include <QUrl>
#include <QVariant>
#include <memory>
#include <unistd.h>

namespace {

// Bounded synchronous system-bus call. Switch-user is a one-shot user action
// and every peer here is local, so a short timeout is enough to keep a wedged
// display manager from stalling the daemon for Qt's default 25 s.
QDBusMessage systemBusCall(const QString &service, const QString &path,
                           const QString &interface, const QString &method,
                           const QVariantList &arguments = {})
{
    QDBusMessage message = QDBusMessage::createMethodCall(service, path, interface, method);
    message.setArguments(arguments);
    return QDBusConnection::systemBus().call(message, QDBus::Block, 5000);
}

// A logind property as a plain value: Properties.Get returns a variant of a
// variant.
QVariant loginProperty(const QString &path, const QString &interface, const QString &name)
{
    const QDBusMessage reply = systemBusCall(
        QStringLiteral("org.freedesktop.login1"), path,
        QStringLiteral("org.freedesktop.DBus.Properties"), QStringLiteral("Get"),
        {interface, name});
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return {};
    const QVariant value = reply.arguments().first();
    if (value.metaType() == QMetaType::fromType<QDBusVariant>())
        return qvariant_cast<QDBusVariant>(value).variant();
    return value;
}

QJsonObject readSessionUserProfile()
{
    const QString userName = qEnvironmentVariable("USER").trimmed();
    QString displayName;
    QString avatarPath;

    const auto existingFile = [](const QString &candidate) -> QString {
        if (candidate.isEmpty())
            return {};
        const QFileInfo info(candidate);
        if (info.exists() && info.isFile() && info.isReadable() && info.size() > 0)
            return info.canonicalFilePath();
        return {};
    };

    const QDBusConnection bus = QDBusConnection::systemBus();
    if (KosPlatform::Detail::dbusServiceRegistered(bus, QStringLiteral("org.freedesktop.Accounts"))) {
        const QString userPath = QStringLiteral("/org/freedesktop/Accounts/User%1")
            .arg(static_cast<qulonglong>(geteuid()));
        const auto accountsProp = [&](const QString &prop) -> QString {
            const QDBusMessage reply = systemBusCall(
                QStringLiteral("org.freedesktop.Accounts"),
                userPath,
                QStringLiteral("org.freedesktop.DBus.Properties"),
                QStringLiteral("Get"),
                {QStringLiteral("org.freedesktop.Accounts.User"), prop});
            if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
                return {};
            const QVariant value = reply.arguments().first();
            const QVariant unwrapped = value.metaType() == QMetaType::fromType<QDBusVariant>()
                ? qvariant_cast<QDBusVariant>(value).variant() : value;
            return unwrapped.toString().trimmed();
        };
        displayName = accountsProp(QStringLiteral("RealName"));
        avatarPath = existingFile(accountsProp(QStringLiteral("IconFile")));
    }

    if (avatarPath.isEmpty()) {
        const QString home = QDir::homePath();
        QStringList candidates{
            home + QStringLiteral("/.face.icon"),
            home + QStringLiteral("/.face"),
        };
        if (!userName.isEmpty() && !userName.contains(QLatin1Char('/'))
            && userName != QStringLiteral(".") && userName != QStringLiteral("..")) {
            candidates.append(QStringLiteral("/var/lib/AccountsService/icons/") + userName);
        }
        for (const QString &candidate : candidates) {
            avatarPath = existingFile(candidate);
            if (!avatarPath.isEmpty())
                break;
        }
    }

    if (displayName.isEmpty())
        displayName = userName;

    const QString avatarUrl = avatarPath.isEmpty()
        ? QString() : QUrl::fromLocalFile(avatarPath).toString();
    return QJsonObject{
        {QStringLiteral("userName"), userName},
        {QStringLiteral("displayName"), displayName},
        {QStringLiteral("avatarPath"), avatarPath},
        {QStringLiteral("avatarUrl"), avatarUrl},
    };
}

// True for errors that mean "this bus has no such service/object/method",
// i.e. this display-manager mechanism is absent and the next one may apply.
bool isUnsupportedError(const QString &name)
{
    return name == QLatin1String("org.freedesktop.DBus.Error.ServiceUnknown")
        || name == QLatin1String("org.freedesktop.DBus.Error.NameHasNoOwner")
        || name == QLatin1String("org.freedesktop.DBus.Error.UnknownMethod")
        || name == QLatin1String("org.freedesktop.DBus.Error.UnknownObject")
        || name == QLatin1String("org.freedesktop.DBus.Error.UnknownInterface");
}

// SDDM implements the freedesktop DisplayManager seat interface, where
// "switch user" is SwitchToGreeter. LightDM implements it too, but dm-tool
// wins there.
bool switchToGreeterViaSeat(QString *errorName, QString *error)
{
    const QDBusMessage reply = systemBusCall(
        QStringLiteral("org.freedesktop.DisplayManager"),
        QStringLiteral("/org/freedesktop/DisplayManager/Seat0"),
        QStringLiteral("org.freedesktop.DisplayManager.Seat"),
        QStringLiteral("SwitchToGreeter"));
    if (reply.type() == QDBusMessage::ReplyMessage)
        return true;
    *errorName = reply.errorName();
    *error = reply.errorMessage();
    return false;
}

// GDM does not implement the seat interface. This mirrors upstream libgdm's
// gdm_goto_login_session(): resolve the caller's seat through logind, activate
// an already-running greeter session (service "gdm-launch-environment") on
// that seat, and otherwise ask GDM for a transient display. GDM's own system-
// bus policy allows every user to call CreateTransientDisplay.
bool switchToGreeterViaGdm(QString *errorName, QString *error)
{
    const QDBusMessage sessionReply = systemBusCall(
        QStringLiteral("org.freedesktop.login1"),
        QStringLiteral("/org/freedesktop/login1"),
        QStringLiteral("org.freedesktop.login1.Manager"),
        QStringLiteral("GetSession"), {QStringLiteral("auto")});
    if (sessionReply.type() != QDBusMessage::ReplyMessage || sessionReply.arguments().isEmpty()) {
        *errorName = sessionReply.errorName();
        *error = sessionReply.errorMessage();
        return false;
    }
    const QString sessionPath =
        qvariant_cast<QDBusObjectPath>(sessionReply.arguments().first()).path();
    const QString seatPath = loginProperty(sessionPath,
        QStringLiteral("org.freedesktop.login1.Session"), QStringLiteral("Seat"))
        .value<QDBusObjectPath>().path();
    const QString seatId = loginProperty(seatPath,
        QStringLiteral("org.freedesktop.login1.Seat"), QStringLiteral("Id")).toString();
    if (seatPath.isEmpty() || seatId.isEmpty()) {
        errorName->clear();
        *error = QStringLiteral("无法确定当前会话所在的 seat");
        return false;
    }

    // Seat.Sessions is a(so): (session id, object path) per session. The
    // property read can fail, so only walk the array when it really is one.
    QString greeterSessionId;
    const QVariant sessionsValue = loginProperty(seatPath,
        QStringLiteral("org.freedesktop.login1.Seat"), QStringLiteral("Sessions"));
    if (sessionsValue.metaType() == QMetaType::fromType<QDBusArgument>()) {
        QDBusArgument sessions = qvariant_cast<QDBusArgument>(sessionsValue);
        sessions.beginArray();
        while (!sessions.atEnd()) {
            QString id;
            QDBusObjectPath path;
            sessions.beginStructure();
            sessions >> id >> path;
            sessions.endStructure();
            if (!greeterSessionId.isEmpty())
                continue;
            const QString service = loginProperty(path.path(),
                QStringLiteral("org.freedesktop.login1.Session"), QStringLiteral("Service"))
                .toString();
            if (service == QStringLiteral("gdm-launch-environment"))
                greeterSessionId = id;
        }
        sessions.endArray();
    }

    if (!greeterSessionId.isEmpty()) {
        const QDBusMessage activateReply = systemBusCall(
            QStringLiteral("org.freedesktop.login1"),
            QStringLiteral("/org/freedesktop/login1"),
            QStringLiteral("org.freedesktop.login1.Manager"),
            QStringLiteral("ActivateSessionOnSeat"),
            {greeterSessionId, seatId});
        if (activateReply.type() == QDBusMessage::ReplyMessage)
            return true;
        // Like libgdm, fall through to a fresh transient display: an activation
        // refusal does not prove that creating one will fail too.
        *errorName = activateReply.errorName();
        *error = activateReply.errorMessage();
    }

    const QDBusMessage createReply = systemBusCall(
        QStringLiteral("org.gnome.DisplayManager"),
        QStringLiteral("/org/gnome/DisplayManager/LocalDisplayFactory"),
        QStringLiteral("org.gnome.DisplayManager.LocalDisplayFactory"),
        QStringLiteral("CreateTransientDisplay"));
    if (createReply.type() == QDBusMessage::ReplyMessage)
        return true;
    *errorName = createReply.errorName();
    *error = createReply.errorMessage();
    return false;
}

} // namespace

namespace KosPlatform {
using namespace Detail;

bool PlatformServer::handleDesktopOperation(QLocalSocket *socket, const QJsonObject &request)
{
    const QString op = operation(request);
    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    if (op == QStringLiteral("settings.open")) {
        QString module = payload.value(QStringLiteral("module")).toString();
        if (module == QStringLiteral("kcm_nightcolor")) {
            module = QStringLiteral("kcm_nightlight");
        }
        static const QSet<QString> allowedModules{
            QStringLiteral("kcm_bluetooth"),
            QStringLiteral("kcm_keys"),
            QStringLiteral("kcm_networkmanagement"),
            QStringLiteral("kcm_kscreen"),
            QStringLiteral("kcm_pulseaudio"),
            QStringLiteral("kcm_nightlight"),
            QStringLiteral("kcm_notifications"),
            QStringLiteral("kcm_soundtheme")};
        if (!allowedModules.contains(module)) {
            respond(socket, request, false, {}, QStringLiteral("invalid-settings-module"),
                    QStringLiteral("设置模块不受支持"), false);
            return true;
        }
        const QString kcmshell = QStandardPaths::findExecutable(QStringLiteral("kcmshell6"));
        const QString systemsettings = QStandardPaths::findExecutable(QStringLiteral("systemsettings"));
        const QString executable = !kcmshell.isEmpty() ? kcmshell : systemsettings;
        if (executable.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("settings-unavailable"),
                    QStringLiteral("KDE 系统设置不可用"), false);
            return true;
        }
        const bool started = QProcess::startDetached(executable, {module});
        respond(socket, request, started, {{QStringLiteral("started"), started}});
        return true;
    }
    if (op == QStringLiteral("settings.launch")) {
        // Fixed argv on purpose: the op exists so the Shell never has to spawn
        // a shell just to resolve kos-settings on PATH, and no caller-supplied
        // argument can turn it into arbitrary command execution.
        //
        // The optional app destination is restricted below. Settings talks to its
        // Shell over Quickshell IPC, so a development Shell passes its
        // Quickshell.shellDir through `shellDir` and the child reconnects to
        // that same session instead of the installed `kos` configuration.
        // The value must canonicalise to an existing directory; it is data in
        // KOS_SHELL_DIR, never part of the argv.
        QString shellDir;
        const QJsonValue shellDirValue = payload.value(QStringLiteral("shellDir"));
        if (!shellDirValue.isUndefined()) {
            const QString raw = shellDirValue.toString();
            if (raw.isEmpty() || raw.size() > 1024 || raw.contains(QChar('\0'))) {
                respond(socket, request, false, {}, QStringLiteral("invalid-shell-dir"),
                        QStringLiteral("Shell 目录无效"), false);
                return true;
            }
            const QFileInfo info(raw);
            if (!info.isAbsolute()) {
                respond(socket, request, false, {}, QStringLiteral("invalid-shell-dir"),
                        QStringLiteral("Shell 目录无效"), false);
                return true;
            }
            const QString canonical = info.canonicalFilePath();
            if (canonical.isEmpty() || !QFileInfo(canonical).isDir()) {
                respond(socket, request, false, {}, QStringLiteral("invalid-shell-dir"),
                        QStringLiteral("Shell 目录无效"), false);
                return true;
            }
            shellDir = canonical;
        }
        const QString executable = resolveOwnExecutable(
            QStringLiteral("kos-settings"));
        if (executable.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("settings-unavailable"),
                    QStringLiteral("KOS 设置应用不可用"), true);
            return true;
        }
        const QString app = payload.value(QStringLiteral("app")).toString();
        if (payload.contains(QStringLiteral("app")) && app != QLatin1String("calendar")
                && app != QLatin1String("weather") && app != QLatin1String("plugins")) {
            respond(socket, request, false, {}, QStringLiteral("invalid-widget-app"), QStringLiteral("Unsupported application Settings destination"), false);
            return true;
        }
        QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
        if (!shellDir.isEmpty())
            environment.insert(QStringLiteral("KOS_SHELL_DIR"), shellDir);
        if (app.isEmpty()) {
            QProcess process;
            process.setProgram(executable);
            process.setProcessEnvironment(environment);
            const bool started = process.startDetached();
            respond(socket, request, started, {{QStringLiteral("started"), started}});
            return true;
        }

        // Navigate an existing window first. A new process is started at most
        // once, and success requires the window's acknowledgement, not spawn.
        const QByteArray session = QCryptographicHash::hash(
            environment.value(QStringLiteral("KOS_SHELL_DIR")).toUtf8(),
            QCryptographicHash::Sha256).toHex().left(16);
        const QString navigationPath = QDir(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation))
            .filePath(QStringLiteral("kos-settings-navigation-") + QString::fromLatin1(session));
        auto *navigation = new QLocalSocket(this);
        navigation->setReadBufferSize(64);
        auto *retry = new QTimer(navigation);
        retry->setInterval(200);
        const QPointer<QLocalSocket> peer(socket);
        auto finished = std::make_shared<bool>(false);
        auto spawned = std::make_shared<bool>(false);
        auto reply = std::make_shared<QByteArray>();
        const auto finish = [this, navigation, retry, peer, request, finished](bool ok, const QString &message) {
            if (*finished) return;
            *finished = true;
            retry->stop();
            respond(peer.data(), request, ok,
                    ok ? QJsonObject{{QStringLiteral("started"), true}, {QStringLiteral("navigated"), true}} : QJsonObject{},
                    ok ? QString() : QStringLiteral("settings-navigation-failed"), message, !ok);
            navigation->abort();
            navigation->deleteLater();
        };
        connect(navigation, &QLocalSocket::connected, navigation, [navigation, app, reply] {
            reply->clear();
            navigation->write(app.toUtf8() + '\n');
        });
        connect(navigation, &QLocalSocket::readyRead, navigation, [navigation, reply, finish] {
            reply->append(navigation->readAll());
            if (*reply == "ok\n") finish(true, {});
            else if (reply->size() >= 64 || reply->contains('\n'))
                finish(false, QStringLiteral("Settings returned an invalid navigation acknowledgement"));
        });
        connect(navigation, &QLocalSocket::errorOccurred, navigation,
                [navigation, executable, environment, app, spawned, finished, finish](QLocalSocket::LocalSocketError) {
            if (*finished || *spawned) return;
            *spawned = true;
            QProcess process;
            process.setProgram(executable);
            process.setArguments({QStringLiteral("--app=") + app});
            process.setProcessEnvironment(environment);
            if (!process.startDetached())
                finish(false, QStringLiteral("Could not start application Settings"));
        });
        connect(retry, &QTimer::timeout, navigation, [navigation, navigationPath, peer, finish] {
            if (!peer || peer->state() != QLocalSocket::ConnectedState) {
                finish(false, QStringLiteral("Settings navigation requester disconnected"));
                return;
            }
            if (navigation->state() == QLocalSocket::UnconnectedState)
                navigation->connectToServer(navigationPath);
        });
        QTimer::singleShot(20000, navigation, [finish] {
            finish(false, QStringLiteral("Settings did not acknowledge the application page within 20 seconds; try again"));
        });
        retry->start();
        navigation->connectToServer(navigationPath);
        return true;
    }
    if (op == QStringLiteral("notify")) {
        // Bounded freedesktop notification. The daemon prefers the session
        // D-Bus interface (owned by the Shell's own NotificationServer or
        // Plasma) and falls back to a fixed-argv notify-send spawn; either way
        // the payload is validated data, never a command line.
        const QString summary = payload.value(QStringLiteral("summary")).toString();
        const QString body = payload.value(QStringLiteral("body")).toString();
        const QString icon = payload.value(QStringLiteral("icon")).toString();
        // appName is cosmetic (notification grouping / banner header); an
        // empty or oversized value silently falls back to the daemon's name
        // instead of rejecting the whole notification.
        const QString appName = [] (const QString &raw) {
            return (!raw.isEmpty() && raw.size() <= 128
                    && !raw.contains(QChar('\0')))
                ? raw : QStringLiteral("KOS Shell");
        }(payload.value(QStringLiteral("appName")).toString());
        const QString urgencyName = payload.value(QStringLiteral("urgency"))
            .toString(QStringLiteral("normal"));
        uchar urgency = 1;
        if (urgencyName == QStringLiteral("low"))
            urgency = 0;
        else if (urgencyName == QStringLiteral("critical"))
            urgency = 2;
        else if (urgencyName != QStringLiteral("normal")) {
            respond(socket, request, false, {}, QStringLiteral("invalid-notification"),
                    QStringLiteral("通知 urgency 无效"), false);
            return true;
        }
        if (summary.isEmpty() || summary.size() > 256 || body.size() > 1024
            || icon.size() > 255
            || summary.contains(QChar('\0')) || body.contains(QChar('\0'))
            || icon.contains(QChar('\0'))) {
            respond(socket, request, false, {}, QStringLiteral("invalid-notification"),
                    QStringLiteral("通知内容无效或超过长度上限"), false);
            return true;
        }
        if (dbusServiceRegistered(QDBusConnection::sessionBus(),
                                  QStringLiteral("org.freedesktop.Notifications"))) {
            QDBusMessage call = QDBusMessage::createMethodCall(
                QStringLiteral("org.freedesktop.Notifications"),
                QStringLiteral("/org/freedesktop/Notifications"),
                QStringLiteral("org.freedesktop.Notifications"),
                QStringLiteral("Notify"));
            const QVariantMap hints{
                {QStringLiteral("urgency"), QVariant::fromValue<uchar>(urgency)}};
            call.setArguments({appName, 0U, icon, summary, body,
                               QStringList{}, hints, 5000});
            // Fire-and-forget: the notification UI owns delivery, and a slow
            // or absent implementation must not hold the socket reply.
            QDBusConnection::sessionBus().asyncCall(call, kDbusCallTimeoutMs);
            respond(socket, request, true, QJsonObject{{QStringLiteral("delivered"), true}});
            return true;
        }
        const QString notifySend = QStandardPaths::findExecutable(
            QStringLiteral("notify-send"));
        if (notifySend.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("notify-unavailable"),
                    QStringLiteral("没有可用的通知服务"), true);
            return true;
        }
        QStringList args{QStringLiteral("-a"), appName};
        if (!icon.isEmpty())
            args << QStringLiteral("-i") << icon;
        args << QStringLiteral("-u") << urgencyName
             << QStringLiteral("-t") << QStringLiteral("5000")
             // A summary starting with '-' would otherwise be parsed as a
             // GOption flag; "--" terminates option parsing.
             << QStringLiteral("--") << summary << body;
        const bool started = QProcess::startDetached(notifySend, args);
        respond(socket, request, started,
                QJsonObject{{QStringLiteral("delivered"), started}});
        return true;
    }
    if (op == QStringLiteral("shortcuts.apply")) {
        // The Shell owns shortcut semantics: it composes each Exec line to
        // match how that Shell instance was launched. The daemon registers
        // the set with KGlobalAccel and runs the Exec lines on activation.
        const QJsonArray shortcuts = payload.value(QStringLiteral("shortcuts")).toArray();
        if (shortcuts.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("invalid-shortcut-payload"),
                    QStringLiteral("快捷键请求无效"), false);
            return true;
        }
        QJsonArray normalized;
        for (const QJsonValue &value : shortcuts) {
            QJsonObject item = value.toObject();
            item.insert(QStringLiteral("combo"),
                        normalizedShortcutCombo(item.value(QStringLiteral("combo")).toString()));
            normalized.append(item);
        }
        QString error;
        if (!applyShortcutSet(normalized, &error)) {
            respond(socket, request, false, {},
                    QStringLiteral("shortcuts-apply-failed"),
                    error.isEmpty() ? QStringLiteral("无法应用快捷键") : error, false);
            return true;
        }
        QJsonArray applied;
        for (const QJsonValue &value : normalized)
            applied.append(value.toObject().value(QStringLiteral("id")).toString());
        respond(socket, request, true, QJsonObject{{QStringLiteral("applied"), applied}});
        return true;
    }
    if (op == QStringLiteral("shortcuts.uninstall")) {
        removeShortcuts();
        respond(socket, request, true, QJsonObject{{QStringLiteral("uninstalled"), true}});
        return true;
    }
    if (op == QStringLiteral("session.user")) {
        respond(socket, request, true, readSessionUserProfile());
        return true;
    }
    if (op == QStringLiteral("session.farewell")) {
        // Fade every application window out before the Shell commits the
        // session action. The effect is optional on purpose: an older KWin, a
        // disabled plugin or a compositor that is already shutting down only
        // means the Shell falls back to its own scrim fade. Never surface that
        // as a request error and never block the daemon on the compositor.
        const QString kind = payload.value(QStringLiteral("kind"))
                                 .toString(QStringLiteral("poweroff"));
        // kind "restore" is the rollback counterpart: a session commit can be
        // rejected after the windows already faded out, and an interactive
        // desktop must not stay with every window invisible.
        const bool restoring = kind == QLatin1String("restore");
        QDBusMessage call = QDBusMessage::createMethodCall(
            QStringLiteral("org.kde.KWin"),
            QStringLiteral("/KOSWindowFarewell"),
            QStringLiteral("org.kos.KWin.WindowFarewell"),
            restoring ? QStringLiteral("restore") : QStringLiteral("play"));
        if (!restoring)
            call.setArguments({kind});
        const QPointer<QLocalSocket> guarded(socket);
        auto *watcher = new QDBusPendingCallWatcher(
            QDBusConnection::sessionBus().asyncCall(call, 1500), this);
        connect(watcher, &QDBusPendingCallWatcher::finished, this,
            [this, guarded, request, kind, restoring](QDBusPendingCallWatcher *completed) {
                const QDBusMessage reply = completed->reply();
                bool played = false;
                bool restored = false;
                int durationMs = 0;
                int windowCount = 0;
                if (reply.type() == QDBusMessage::ReplyMessage
                        && !reply.arguments().isEmpty()) {
                    QJsonParseError error;
                    const QJsonDocument document = QJsonDocument::fromJson(
                        reply.arguments().constFirst().toString().toUtf8(), &error);
                    if (error.error == QJsonParseError::NoError
                            && document.isObject()) {
                        const QJsonObject result = document.object();
                        if (restoring) {
                            restored = result.value(QStringLiteral("ok")).toBool()
                                && result.value(QStringLiteral("restored")).toBool();
                        } else {
                            played = result.value(QStringLiteral("ok")).toBool();
                            durationMs = result.value(QStringLiteral("durationMs")).toInt();
                        }
                        windowCount = result.value(QStringLiteral("windowCount")).toInt();
                    }
                }
                respond(guarded.data(), request, true,
                        {{QStringLiteral("played"), played},
                         {QStringLiteral("restored"), restored},
                         {QStringLiteral("kind"), kind},
                         {QStringLiteral("durationMs"), played ? durationMs : 0},
                         {QStringLiteral("windowCount"), played || restored ? windowCount : 0}});
                completed->deleteLater();
            });
        return true;
    }
    if (op == QStringLiteral("session.lock")) {
        runCommand(socket, request, QStringLiteral("loginctl"), {QStringLiteral("lock-session")}, {}, 15000);
        return true;
    }
    if (op == QStringLiteral("session.suspend") || op == QStringLiteral("session.hibernate")
        || op == QStringLiteral("session.reboot") || op == QStringLiteral("session.poweroff")) {
        const QString action = op.mid(QStringLiteral("session.").size());
        runCommand(socket, request, QStringLiteral("systemctl"), {action}, {}, 15000);
        return true;
    }
    if (op == QStringLiteral("session.logout")) {
        // plasma-kwin_wayland/kos-shell/kos-platform are PartOf=graphical-
        // session.target, not members of the login session's scope, so
        // `loginctl terminate-session` never reaches them: it kills the PAM
        // helper trio and leaves the compositor running, still holding the
        // DRM device, so the next login's fresh compositor fails to become
        // DRM master and the new session hangs on a blank screen. Stopping
        // the target is what actually tears the session down; --no-block
        // matters because this daemon is itself PartOf=graphical-session
        // .target and would be stopped by this same command, so the call
        // must return before its own process is reaped by that stop.
        // replace-irreversibly: a queued job for an unrelated user unit (a
        // restarting session service, for example) makes the default job mode
        // refuse the whole stop transaction with "Requested transaction
        // contradicts existing jobs" and the logout silently does nothing.
        // Replacing the conflicting job is what a logout means: the session
        // is going away either way.
        runCommand(socket, request, QStringLiteral("systemctl"),
                   {QStringLiteral("--user"), QStringLiteral("--no-block"),
                    QStringLiteral("--job-mode=replace-irreversibly"),
                    QStringLiteral("stop"), QStringLiteral("graphical-session.target")},
                   {}, 15000);
        return true;
    }
    if (op == QStringLiteral("session.switch-user")) {
        // dm-tool is LightDM's helper and does not exist on SDDM systems,
        // where the dm-tool-only path always failed with "command-unavailable"
        // — the UI's "switch user" could never work on the KOS default display
        // manager. Keep dm-tool where it is present (LightDM); otherwise try
        // the two system-bus mechanisms that actually exist: SDDM's freedesktop
        // seat interface, then GDM's own transient-greeter path.
        if (!QStandardPaths::findExecutable(QStringLiteral("dm-tool")).isEmpty()) {
            runCommand(socket, request, QStringLiteral("dm-tool"),
                       {QStringLiteral("switch-to-greeter")}, {}, 15000);
            return true;
        }
        if (!QDBusConnection::systemBus().isConnected()) {
            respond(socket, request, false, {}, QStringLiteral("command-unavailable"),
                    QStringLiteral("没有可用的切换用户方式"));
            return true;
        }
        QString errorName;
        QString error;
        bool switched = switchToGreeterViaSeat(&errorName, &error);
        // Only a missing mechanism falls through: a real refusal from the
        // running display manager must be reported, not masked by the next
        // probe's "service not found".
        if (!switched && isUnsupportedError(errorName))
            switched = switchToGreeterViaGdm(&errorName, &error);
        if (!switched) {
            respond(socket, request, false, {}, QStringLiteral("command-failed"),
                    isUnsupportedError(errorName)
                        ? QStringLiteral("当前显示管理器不支持切换用户")
                        : QStringLiteral("切换用户失败：%1").arg(error));
            return true;
        }
        respond(socket, request, true);
        return true;
    }
    if (op == QStringLiteral("screenshot.capture")) {
        const QStringList candidates{QStringLiteral("mark-shot"), QStringLiteral("markshot"),
                                     QStringLiteral("flameshot"), QStringLiteral("ksnip"),
                                     QStringLiteral("spectacle"), QStringLiteral("grimblast")};
        for (const QString &candidate : candidates) {
            const QString executable = QStandardPaths::findExecutable(candidate);
            if (executable.isEmpty())
                continue;
            QStringList args;
            if (candidate == QStringLiteral("mark-shot") || candidate == QStringLiteral("markshot")) args = {QStringLiteral("--capture")};
            else if (candidate == QStringLiteral("flameshot")) args = {QStringLiteral("gui")};
            else if (candidate == QStringLiteral("ksnip")) args = {QStringLiteral("-r")};
            else if (candidate == QStringLiteral("spectacle")) args = {QStringLiteral("-r")};
            else args = {QStringLiteral("copy"), QStringLiteral("area")};
            // Interactive capture tools (flameshot gui, region pickers) stay
            // alive until the user finishes; no watchdog.
            runCommand(socket, request, executable, args, {}, 0);
            return true;
        }
        respond(socket, request, false, {}, QStringLiteral("screenshot-unavailable"),
                QStringLiteral("没有可用的截图工具"), false);
        return true;
    }
    return false;
}

} // namespace KosPlatform
