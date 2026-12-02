#include "PlatformServer.h"
#include "KimpanelBridge.h"
#include "PlatformProcess.h"
#include "../windowanimation/NativeGenie.h"
#include "../windowanimation/AnimationTask.h"
#include "KdeThemeCatalog.h"

#include <QByteArray>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QJsonArray>
#include <QList>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QStringList>
#include <QUrl>
#include <QtConcurrentRun>
#include <functional>

namespace KosPlatform {
using namespace Detail;

// Maps an IPC kind string ("icon" / "lookandfeel" / "cursor") to a catalog
// kind. Returns false for an unknown kind, which callers report as invalid.
static bool parseThemeKind(const QString& kind, KdeThemeCatalog::ThemeKind* out)
{
    if (kind == QStringLiteral("icon"))
        *out = KdeThemeCatalog::ThemeKind::IconTheme;
    else if (kind == QStringLiteral("lookandfeel"))
        *out = KdeThemeCatalog::ThemeKind::LookAndFeel;
    else if (kind == QStringLiteral("cursor"))
        *out = KdeThemeCatalog::ThemeKind::CursorTheme;
    else
        return false;
    return true;
}

// Converts a catalog theme into the IPC payload shared by every
// theme.custom-* response.
static QJsonObject themePayload(const KdeThemeCatalog::Theme &theme)
{
    QString kind;
    if (theme.kind == KdeThemeCatalog::ThemeKind::IconTheme)
        kind = QStringLiteral("icon");
    else if (theme.kind == KdeThemeCatalog::ThemeKind::CursorTheme)
        kind = QStringLiteral("cursor");
    else
        kind = QStringLiteral("lookandfeel");
    return QJsonObject{
        {QStringLiteral("kind"), kind},
        {QStringLiteral("id"), theme.id},
        {QStringLiteral("name"), theme.name},
        {QStringLiteral("preview"), theme.preview},
    };
}

void PlatformServer::runThemeJob(QLocalSocket *socket, const QJsonObject &request,
                                 const QString &errorCode,
                                 std::function<std::pair<QJsonObject, QString>()> job,
                                 std::function<void()> onFinished)
{
    const QPointer<QLocalSocket> guardedSocket(socket);
    auto *watcher = new QFutureWatcher<std::pair<QJsonObject, QString>>(this);
    connect(watcher, &QFutureWatcher<std::pair<QJsonObject, QString>>::finished, this,
            [this, watcher, guardedSocket, request, errorCode, onFinished]() {
        watcher->deleteLater();
        const auto result = watcher->result();
        if (result.second.isEmpty())
            respond(guardedSocket.data(), request, true, result.first);
        else
            respond(guardedSocket.data(), request, false, {}, errorCode,
                    result.second, true);
        if (onFinished)
            onFinished();
    });
    watcher->setFuture(QtConcurrent::run(&m_themePool, std::move(job)));
}

void PlatformServer::applySystemTheme(QLocalSocket *socket,
                                      const QJsonObject &request, bool dark)
{
    const QString colorScheme = dark ? QStringLiteral("BreezeDark")
                                     : QStringLiteral("BreezeLight");
    const QString lookAndFeel = dark ? QStringLiteral("org.kde.breezedark.desktop")
                                     : QStringLiteral("org.kde.breeze.desktop");
    const QString applyColorScheme = QStandardPaths::findExecutable(
        QStringLiteral("plasma-apply-colorscheme"));
    const QString applyLookAndFeel = QStandardPaths::findExecutable(
        QStringLiteral("plasma-apply-lookandfeel"));

    QString program;
    QStringList arguments;
    QString method;
    if (!applyColorScheme.isEmpty()) {
        // A light/dark toggle only needs to change the palette. Applying a
        // complete Look-and-Feel package also replaces icons, cursors and
        // workspace defaults while Quickshell is rendering them, which can
        // tear down the Shell's platform connection mid-request.
        program = applyColorScheme;
        arguments = {colorScheme};
        method = QStringLiteral("colorScheme");
    } else if (!applyLookAndFeel.isEmpty()) {
        program = applyLookAndFeel;
        arguments = {QStringLiteral("--apply"), lookAndFeel};
        method = QStringLiteral("lookAndFeel");
    } else {
        respond(socket, request, false, {}, QStringLiteral("theme-apply-failed"),
                QStringLiteral("未找到可用的 KDE 明暗主题"), true);
        return;
    }

    runCommand(socket, request, program, arguments,
               [this, dark, colorScheme, lookAndFeel, method](const QByteArray &, int) {
        if (m_kimpanelBridge) {
            m_kimpanelBridge->reassertTakeover();
        }
        return QJsonObject{{QStringLiteral("dark"), dark},
                           {QStringLiteral("colorScheme"), colorScheme},
                           {QStringLiteral("lookAndFeel"), lookAndFeel},
                           {QStringLiteral("method"), method}};
    }, 30000);
}

bool PlatformServer::handleThemeOperation(QLocalSocket *socket, const QJsonObject &request)
{
    const QString op = operation(request);
    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    if (op == QStringLiteral("theme.reconfigure")) {
        QDBusInterface kwin(QStringLiteral("org.kde.KWin"), QStringLiteral("/KWin"),
                            QStringLiteral("org.kde.KWin"));
        // Fire-and-forget: the reply is unused, so never block the loop.
        if (kwin.isValid())
            kwin.asyncCall(QStringLiteral("reconfigure"));
        respond(socket, request, true, QJsonObject{{QStringLiteral("reconfigured"), true}});
        return true;
    }
    if (op == QStringLiteral("theme.apply-system")) {
        const bool dark = payload.value(QStringLiteral("dark")).toBool();
        applySystemTheme(socket, request, dark);
        return true;
    }
    if (op == QStringLiteral("theme.sync-glass")) {
        const int contentBlur = qBound(1,
            payload.value(QStringLiteral("contentBlurLevel")).toInt(), 15);
        const int refraction = qBound(0,
            payload.value(QStringLiteral("refractionLevel")).toInt(), 20);
        const double refractionEdgeSize = qBound(0.0,
            payload.value(QStringLiteral("refractionEdgeSize")).toDouble(1.8), 50.0);
        const double refractionNormalPow = qBound(0.1,
            payload.value(QStringLiteral("refractionNormalPow")).toDouble(4.0), 10.0);
        const double refractionRGBFringing = qBound(0.0,
            payload.value(QStringLiteral("refractionRGBFringing")).toDouble(5.4), 20.0);
        const double refractionOffsetStrength = qBound(0.0,
            payload.value(QStringLiteral("refractionOffsetStrength")).toDouble(8.0), 20.0);
        const double materialSoftness = qBound(0.0,
            payload.value(QStringLiteral("materialSoftness")).toDouble(), 1.0);
        const double materialReflection = qBound(0.0,
            payload.value(QStringLiteral("materialReflectionStrength")).toDouble(), 1.0);
        const double cornerExponent = qBound(2.0,
            payload.value(QStringLiteral("cornerExponent")).toDouble(3.0), 8.0);
        const QString kwriteconfig = QStandardPaths::findExecutable(
            QStringLiteral("kwriteconfig6"));
        if (kwriteconfig.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("theme-unavailable"),
                    QStringLiteral("KDE 主题配置工具不可用"), false);
            return true;
        }
        const QList<QStringList> writes{
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("BlurStrength"), QString::number(contentBlur)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("RefractionStrength"), QString::number(refraction)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("RefractionEdgeSize"), QString::number(refractionEdgeSize, 'f', 3)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("RefractionNormalPow"), QString::number(refractionNormalPow, 'f', 3)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("RefractionRGBFringing"), QString::number(refractionRGBFringing, 'f', 3)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("RefractionOffsetStrength"), QString::number(refractionOffsetStrength, 'f', 3)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("MaterialSoftness"), QString::number(materialSoftness, 'f', 3)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("MaterialReflectionStrength"), QString::number(materialReflection, 'f', 3)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blurplus"), QStringLiteral("--key"),
             QStringLiteral("CornerExponent"), QString::number(cornerExponent, 'f', 2)},
            {QStringLiteral("--file"), QStringLiteral("kwinrc"), QStringLiteral("--group"),
             QStringLiteral("Effect-blur"), QStringLiteral("--key"),
             QStringLiteral("BlurStrength"), QString::number(contentBlur)}};
        // QProcess::execute is waitForFinished(-1): a wedged kwriteconfig
        // would freeze the whole event loop. Run the writes as a watchdog-
        // armed async chain instead.
        const QPointer<QLocalSocket> guardedSocket(socket);
        auto pending = std::make_shared<QList<QStringList>>(writes.begin(), writes.end());
        auto step = std::make_shared<std::function<void()>>();
        // Weak capture: a strong step reference inside its own closure would
        // pin the whole chain alive forever.
        *step = [this, guardedSocket, request, kwriteconfig, pending,
                 weakStep = std::weak_ptr<std::function<void()>>(step)]() {
            const auto step = weakStep.lock();
            if (!step)
                return;
            if (pending->isEmpty()) {
                QDBusInterface effects(QStringLiteral("org.kde.KWin"), QStringLiteral("/Effects"),
                                       QStringLiteral("org.kde.kwin.Effects"));
                if (effects.isValid()) {
                    // Fire-and-forget reload notifications; replies unused.
                    effects.asyncCall(QStringLiteral("reconfigureEffect"), QStringLiteral("glass"));
                    effects.asyncCall(QStringLiteral("reconfigureEffect"), QStringLiteral("blur"));
                }
                respond(guardedSocket.data(), request, true,
                        QJsonObject{{QStringLiteral("configured"), true},
                                    {QStringLiteral("kwinAvailable"), effects.isValid()}});
                return;
            }
            const QStringList arguments = pending->takeFirst();
            auto *process = new QProcess(this);
            process->setProgram(kwriteconfig);
            process->setArguments(arguments);
            armProcessWatchdog(process, 10000);
            connect(process, &QProcess::errorOccurred, this,
                    [this, guardedSocket, request, process](QProcess::ProcessError) {
                QObject::disconnect(process, &QProcess::finished, this, nullptr);
                respond(guardedSocket.data(), request, false, {},
                        QStringLiteral("theme-write-failed"),
                        QStringLiteral("无法保存玻璃特效配置"), true);
                process->deleteLater();
            });
            connect(process, &QProcess::finished, this,
                    [this, guardedSocket, request, process, step](int exitCode,
                                                                 QProcess::ExitStatus) {
                process->deleteLater();
                if (exitCode != 0) {
                    respond(guardedSocket.data(), request, false, {},
                            QStringLiteral("theme-write-failed"),
                            QStringLiteral("无法保存玻璃特效配置"), true);
                    return;
                }
                (*step)();
            });
            process->start();
        };
        (*step)();
        return true;
    }
    if (op == QStringLiteral("theme.sync-dock-animation")) {
        const QString style = payload.value(QStringLiteral("style")).toString();
        if (style != QStringLiteral("scale") && style != QStringLiteral("genie")) {
            respond(socket, request, false, {}, QStringLiteral("invalid-style"),
                    QStringLiteral("窗口动画样式无效"), false);
            return true;
        }
        if (m_animationSyncPending) {
            respond(socket, request, false, {}, QStringLiteral("busy"),
                    QStringLiteral("Animation configuration is being updated"), true);
            return true;
        }
        m_animationSyncPending = true;
        const QPointer<QLocalSocket> guardedSocket(socket);
        new KOS::WindowAnimation::AnimationTask(this, [style] {
            QString error;
            // Preserve the separate animation page selection when syncing the
            // legacy appearance preference at Shell startup.
            const bool saved = KOS::WindowAnimation::migrate(error, style);
            return KOS::WindowAnimation::AnimationTask::Result{saved, error};
        }, [this, guardedSocket, request](const auto &result) {
            m_animationSyncPending = false;
            respond(guardedSocket.data(), request, result.first,
                    QJsonObject{{QStringLiteral("configured"), result.first}},
                    result.first ? QString() : QStringLiteral("theme-write-failed"),
                    result.second, !result.first);
        });
        return true;
    }
    if (op == QStringLiteral("theme.toggle")) {
        const QString configPath = QStandardPaths::writableLocation(
            QStandardPaths::GenericConfigLocation) + QStringLiteral("/kdeglobals");
        QSettings settings(configPath, QSettings::IniFormat);
        QString scheme = settings.value(
            QStringLiteral("ColorScheme")).toString();
        if (scheme.isEmpty()) {
            scheme = settings.value(
                QStringLiteral("General/ColorScheme")).toString();
        }
        bool currentlyDark = scheme.contains(
            QStringLiteral("dark"), Qt::CaseInsensitive);
        if (!currentlyDark && scheme.isEmpty()) {
            const QStringList background = settings.value(
                QStringLiteral("Colors:Window/BackgroundNormal")).toStringList();
            if (background.size() >= 3) {
                const int red = background[0].toInt();
                const int green = background[1].toInt();
                const int blue = background[2].toInt();
                currentlyDark = (red * 299 + green * 587 + blue * 114) / 1000 < 128;
            }
        }
        applySystemTheme(socket, request, !currentlyDark);
        return true;
    }
    if (op == QStringLiteral("theme.custom-installed")) {
        runThemeJob(socket, request, QStringLiteral("theme-list-failed"), []() {
            QString error;
            const QVariantList themes = KdeThemeCatalog::installedThemes();
            QJsonArray array;
            for (const auto &value : themes)
                array.append(QJsonObject::fromVariantMap(value.toMap()));
            return std::make_pair(
                QJsonObject{{QStringLiteral("themes"), array}}, error);
        });
        return true;
    }
    if (op == QStringLiteral("theme.custom-install")) {
        // Only one download+install may run at a time: kpackagetool6 and the
        // archive extraction are not re-entrant, and a racing worker could
        // overwrite the same package id mid-install.
        if (m_themeInstallPending) {
            respond(socket, request, false, {}, QStringLiteral("busy"),
                    QStringLiteral("主题安装正在进行"), true);
            return true;
        }
        const QString source = payload.value(QStringLiteral("source")).toString();
        std::function<std::pair<QJsonObject, QString>()> job;
        if (source == QStringLiteral("url")) {
            const QUrl url(payload.value(QStringLiteral("url")).toString());
            if (!KdeThemeCatalog::trustedUrl(url)) {
                respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                        QStringLiteral("不受信任的下载地址"), false);
                return true;
            }
            job = [url]() {
                QString error;
                const auto theme = KdeThemeCatalog::installFromUrl(url, &error);
                return std::make_pair(themePayload(theme), error);
            };
        } else if (source == QStringLiteral("file")) {
            const QString path = payload.value(QStringLiteral("path")).toString();
            if (path.isEmpty() || !QFileInfo::exists(path)) {
                respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                        QStringLiteral("本地主题文件不存在"), false);
                return true;
            }
            job = [path]() {
                QString error;
                const auto theme = KdeThemeCatalog::installFromFile(path, &error);
                return std::make_pair(themePayload(theme), error);
            };
        } else {
            respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                    QStringLiteral("未知的导入来源"), false);
            return true;
        }
        m_themeInstallPending = true;
        runThemeJob(socket, request, QStringLiteral("theme-install-failed"),
                    std::move(job), [this] { m_themeInstallPending = false; });
        return true;
    }
    if (op == QStringLiteral("theme.custom-apply")) {
        const QString kind = payload.value(QStringLiteral("kind")).toString();
        const QString id = payload.value(QStringLiteral("id")).toString();
        KdeThemeCatalog::ThemeKind themeKind;
        if (!parseThemeKind(kind, &themeKind)) {
            respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                    QStringLiteral("无效的主题类型"), false);
            return true;
        }
        if (id.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                    QStringLiteral("无效的主题 ID"), false);
            return true;
        }
        // Default ON: KOS keeps its own window controls/effects when applying
        // a global theme; the user can opt out so the theme's own style wins.
        const bool preserveEffects =
            payload.value(QStringLiteral("preserveEffects")).toBool(true);
        runThemeJob(socket, request, QStringLiteral("theme-apply-failed"),
                    [themeKind, id, preserveEffects]() {
            QString error;
            const bool ok = KdeThemeCatalog::applyTheme(
                themeKind, id, &error, preserveEffects);
            // A bare config write does not reach running Qt/KDE apps:
            // KIconLoader re-reads kdeglobals and rebuilds QIcon::fromTheme's
            // theme only when it receives the org.kde.KIconLoader.iconChanged
            // broadcast. Emit it so the running shell and every KDE app
            // re-resolve themed icons without a restart. Cursors already
            // notify through plasma-apply-cursortheme; look-and-feel themes
            // reload icons via lookandfeeltool.
            if (ok && themeKind == KdeThemeCatalog::ThemeKind::IconTheme) {
                const QDBusConnection bus = QDBusConnection::sessionBus();
                if (bus.isConnected()) {
                    QDBusMessage message = QDBusMessage::createSignal(
                        QStringLiteral("/KIconLoader"),
                        QStringLiteral("org.kde.KIconLoader"),
                        QStringLiteral("iconChanged"));
                    message.setArguments({ 0 });
                    bus.send(message);
                }
            }
            return std::make_pair(
                QJsonObject{{QStringLiteral("applied"), ok}}, error);
        });
        return true;
    }
    if (op == QStringLiteral("theme.custom-preserve-effects")) {
        // The preserve-effects toggle changed: re-state only the currently
        // applied global theme's window decoration (never the whole theme, so
        // separately chosen icon/color overrides stay put).
        const bool preserveEffects =
            payload.value(QStringLiteral("preserveEffects")).toBool(true);
        runThemeJob(socket, request, QStringLiteral("theme-apply-failed"),
                    [preserveEffects]() {
            QString error;
            const bool ok = KdeThemeCatalog::reapplyDecorationForCurrentTheme(
                preserveEffects, &error);
            return std::make_pair(
                QJsonObject{{QStringLiteral("applied"), ok}}, error);
        });
        return true;
    }
    if (op == QStringLiteral("theme.custom-remove")) {
        const QString kind = payload.value(QStringLiteral("kind")).toString();
        const QString id = payload.value(QStringLiteral("id")).toString();
        KdeThemeCatalog::ThemeKind themeKind;
        if (!parseThemeKind(kind, &themeKind)) {
            respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                    QStringLiteral("无效的主题类型"), false);
            return true;
        }
        if (id.isEmpty()) {
            respond(socket, request, false, {}, QStringLiteral("theme-invalid"),
                    QStringLiteral("无效的主题 ID"), false);
            return true;
        }
        // Same single-worker pool as install/apply: removal deletes package
        // files that another job could be reading. The listing is the single
        // source of truth for what may be deleted (user-installed and not in
        // use), so the grid and the daemon cannot disagree.
        runThemeJob(socket, request, QStringLiteral("theme-remove-failed"),
                    [themeKind, id]() {
            QString error;
            QString wantedKind;
            if (themeKind == KdeThemeCatalog::ThemeKind::IconTheme)
                wantedKind = QStringLiteral("icon");
            else if (themeKind == KdeThemeCatalog::ThemeKind::CursorTheme)
                wantedKind = QStringLiteral("cursor");
            else
                wantedKind = QStringLiteral("lookandfeel");
            bool found = false;
            bool removable = false;
            const QVariantList themes = KdeThemeCatalog::installedThemes();
            for (const auto& value : themes) {
                const QVariantMap map = value.toMap();
                if (map.value(QStringLiteral("kind")).toString() != wantedKind
                    || map.value(QStringLiteral("id")).toString() != id)
                    continue;
                found = true;
                removable = map.value(QStringLiteral("removable")).toBool();
                break;
            }
            if (!found) {
                error = QStringLiteral("主题不存在");
                return std::make_pair(QJsonObject{}, error);
            }
            if (!removable) {
                error = QStringLiteral("无法移除当前正在使用或系统自带的主题");
                return std::make_pair(QJsonObject{}, error);
            }
            const bool removed = KdeThemeCatalog::removeTheme(themeKind, id, &error);
            return std::make_pair(
                QJsonObject{{QStringLiteral("removed"), removed}}, error);
        });
        return true;
    }
    return false;
}

} // namespace KosPlatform
