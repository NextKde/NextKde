#include "SettingsBridge.h"
#include "KWinPluginAbi.h"

#include <QDBusArgument>
#include <QDBusError>
#include <QDBusMetaType>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusInterface>
#include <QDBusVariant>
#include <QDBusMessage>
#include <QDBusReply>
#include <QCryptographicHash>
#include <QDateTime>
#include <QThread>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>

namespace {
QString notificationSoundDirPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
        + QStringLiteral("/kos/notification-sounds");
}

bool isSupportedAudioFile(const QString& localPath, QString* normalizedExt, QString* errorOut)
{
    const QFileInfo info(localPath);
    if (!info.exists() || !info.isFile()) {
        if (errorOut) *errorOut = QStringLiteral("所选音频文件不存在");
        return false;
    }
    constexpr qint64 kMaxAudioBytes = 10 * 1024 * 1024;
    if (info.size() <= 0 || info.size() > kMaxAudioBytes) {
        if (errorOut) *errorOut = QStringLiteral("音频文件大小需在 1 B 到 10 MB 之间");
        return false;
    }
    const QString ext = info.suffix().toLower();
    static const QStringList kAllowedExts {
        QStringLiteral("wav"), QStringLiteral("ogg"), QStringLiteral("oga"),
        QStringLiteral("mp3"), QStringLiteral("flac"), QStringLiteral("m4a"),
        QStringLiteral("aac"), QStringLiteral("opus")
    };
    if (!kAllowedExts.contains(ext)) {
        if (errorOut) *errorOut = QStringLiteral("仅支持 WAV / OGG / MP3 / FLAC / M4A / AAC / OPUS 音频文件");
        return false;
    }
    QFile f(localPath);
    if (!f.open(QIODevice::ReadOnly)) {
        if (errorOut) *errorOut = QStringLiteral("无法读取所选音频文件");
        return false;
    }
    const QByteArray head = f.read(16);
    const auto byteAt = [&head](int idx) -> unsigned char {
        return idx < head.size() ? static_cast<unsigned char>(head.at(idx)) : 0;
    };
    bool magicOk = false;
    if (ext == QLatin1String("wav")) {
        magicOk = head.size() >= 12 && head.mid(0, 4) == "RIFF" && head.mid(8, 4) == "WAVE";
    } else if (ext == QLatin1String("ogg") || ext == QLatin1String("oga") || ext == QLatin1String("opus")) {
        magicOk = head.size() >= 4 && head.mid(0, 4) == "OggS";
    } else if (ext == QLatin1String("flac")) {
        magicOk = head.size() >= 4 && head.mid(0, 4) == "fLaC";
    } else if (ext == QLatin1String("mp3")) {
        magicOk = (head.size() >= 3 && head.mid(0, 3) == "ID3")
            || (head.size() >= 2 && byteAt(0) == 0xFF && (byteAt(1) & 0xE0) == 0xE0);
    } else if (ext == QLatin1String("m4a") || ext == QLatin1String("aac")) {
        magicOk = (head.size() >= 8 && head.mid(4, 4) == "ftyp")
            || (head.size() >= 2 && byteAt(0) == 0xFF && (byteAt(1) & 0xF6) == 0xF0);
    }
    if (!magicOk) {
        if (errorOut) *errorOut = QStringLiteral("文件内容与音频格式不匹配，请选择有效音频文件");
        return false;
    }
    if (normalizedExt) *normalizedExt = ext;
    return true;
}

void cleanupManagedNotificationSounds(const QString& keepFileName = QString())
{
    QDir dir(notificationSoundDirPath());
    if (!dir.exists()) return;
    const QFileInfoList files = dir.entryInfoList(QStringList{ QStringLiteral("custom-*") }, QDir::Files);
    for (const QFileInfo& entry : files) {
        if (!keepFileName.isEmpty() && entry.fileName() == keepFileName)
            continue;
        QFile::remove(entry.absoluteFilePath());
    }
}
} // namespace

void SettingsBridge::launchSystemSettings()
{
    // Match the desktop entry and KWin window identity so app-launch can
    // restore an existing window instead of resolving a hidden alias.
    callShell(QStringLiteral("app-launch"),
        { QStringLiteral("open"), QStringLiteral("systemsettings.desktop") },
        QStringLiteral("Unable to open KDE system settings"), RequestKind::OpenApp);
}

void SettingsBridge::dockSnapshot() { callDock({ QStringLiteral("snapshot") }); }

void SettingsBridge::updateDockLayout(double height)
{
    callDock({ QStringLiteral("updateLayout"), QString::number(height, 'f', 2) });
}

void SettingsBridge::updateDockPosition(const QString& position)
{
    callDock({ QStringLiteral("updatePosition"), position });
}

void SettingsBridge::updateDockBuiltinVisibility(const QString& id, bool visible)
{
    callShell(QStringLiteral("dock-settings"),
        { QStringLiteral("updateBuiltinVisibility"), id,
            visible ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("Dock icon display request failed"), RequestKind::DockBuiltinVisibility);
}

void SettingsBridge::notificationSnapshot()
{
    callShell(QStringLiteral("notification-settings"), { QStringLiteral("snapshot") },
        QStringLiteral("无法读取通知设置"), RequestKind::Notifications);
}

void SettingsBridge::setNotificationPreference(const QString& key, bool value)
{
    callShell(QStringLiteral("notification-settings"),
        { QStringLiteral("setPreference"), key,
            value ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("通知设置更新失败"), RequestKind::Notifications);
}

void SettingsBridge::setNotificationBlocked(const QString& key, bool blocked)
{
    callShell(QStringLiteral("notification-settings"),
        { QStringLiteral("setBlocked"), key,
            blocked ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("应用通知设置更新失败"), RequestKind::Notifications);
}

void SettingsBridge::importNotificationSound(const QUrl& fileUrl)
{
    const QString localPath = fileUrl.isLocalFile()
        ? fileUrl.toLocalFile()
        : fileUrl.toString().trimmed();
    QString ext;
    QString error;
    if (!isSupportedAudioFile(localPath, &ext, &error)) {
        setLastError(error);
        emit notificationSnapshotChanged({ });
        return;
    }
    QFile source(localPath);
    if (!source.open(QIODevice::ReadOnly)) {
        setLastError(QStringLiteral("无法读取所选音频文件"));
        emit notificationSnapshotChanged({ });
        return;
    }
    const QByteArray bytes = source.readAll();
    const QString hashHex = QString::fromLatin1(
        QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex().left(12));
    const QString destDirPath = notificationSoundDirPath();
    if (!QDir().mkpath(destDirPath)) {
        setLastError(QStringLiteral("无法创建自定义提示音存储目录"));
        emit notificationSnapshotChanged({ });
        return;
    }
    const QString fileName = QStringLiteral("custom-%1.%2").arg(hashHex, ext);
    const QString destPath = destDirPath + QLatin1Char('/') + fileName;
    QSaveFile out(destPath);
    if (!out.open(QIODevice::WriteOnly) || out.write(bytes) != bytes.size() || !out.commit()) {
        setLastError(QStringLiteral("保存自定义提示音失败"));
        emit notificationSnapshotChanged({ });
        return;
    }
    cleanupManagedNotificationSounds(fileName);
    callShell(QStringLiteral("notification-settings"),
        { QStringLiteral("setCustomSound"), destPath, QFileInfo(localPath).fileName() },
        QStringLiteral("自定义提示音保存失败"), RequestKind::Notifications);
}

void SettingsBridge::clearNotificationSound()
{
    cleanupManagedNotificationSounds();
    callShell(QStringLiteral("notification-settings"),
        { QStringLiteral("setCustomSound"), QString(), QString() },
        QStringLiteral("恢复默认提示音失败"), RequestKind::Notifications);
}

void SettingsBridge::setNotificationSoundVolume(double volume)
{
    const double clamped = qBound(0.0, volume, 1.0);
    callShell(QStringLiteral("notification-settings"),
        { QStringLiteral("setSoundVolume"), QString::number(clamped, 'f', 2) },
        QStringLiteral("通知音量更新失败"), RequestKind::Notifications);
}

void SettingsBridge::previewNotificationSound()
{
    m_shellClient.request(QStringLiteral("notification-settings"),
        { QStringLiteral("previewSound") }, QStringLiteral("无法试听通知提示音"),
        [this](const ShellIpcClient::Result& result) {
            if (!result.error.isEmpty())
                setLastError(result.error);
        });
}

void SettingsBridge::updateDockNotificationBadgeVisibility(bool visible)
{
    callShell(QStringLiteral("dock-settings"),
        { QStringLiteral("updateNotificationBadgeVisibility"),
            visible ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("Dock notification badge request failed"),
        RequestKind::DockNotificationBadgeVisibility);
}

void SettingsBridge::updateDockRevealIndicatorVisibility(bool visible)
{
    callShell(QStringLiteral("dock-settings"),
        { QStringLiteral("updateRevealIndicatorVisibility"),
            visible ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("Dock hide hint bar request failed"),
        RequestKind::DockRevealIndicatorVisibility);
}

void SettingsBridge::updateDockContentStyle(const QString& style)
{
    callDock({ QStringLiteral("updateContentStyle"), style });
}

void SettingsBridge::updateDockStyle(const QString& style)
{
    callDock({ QStringLiteral("updateDockStyle"), style });
}

void SettingsBridge::updateDockHoverScale(double scale)
{
    callDock({ QStringLiteral("updateHoverScale"), QString::number(scale, 'f', 4) });
}

void SettingsBridge::updateDockIconMode(const QString& mode)
{
    callDock({ QStringLiteral("updateIconMode"), mode });
}

void SettingsBridge::updateDockIconOpacity(double opacity)
{
    callDock({ QStringLiteral("updateIconOpacity"), QString::number(opacity, 'f', 2) });
}

void SettingsBridge::updateDockIconTintColor(const QString& color)
{
    callDock({ QStringLiteral("updateIconTintColor"), color });
}

void SettingsBridge::updateDockVisibilityMode(const QString& mode)
{
    callDock({ QStringLiteral("updateVisibilityMode"), mode });
}

void SettingsBridge::updateDockAutoHideApp(const QString& appId, bool enabled)
{
    callShell(QStringLiteral("dock-settings"),
        { QStringLiteral("updateAutoHideApp"), appId,
            enabled ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("Dock app auto-hide request failed"), RequestKind::DockAutoHideApp);
}

void SettingsBridge::updateDockWindowGrouping(const QString& mode)
{
    callDock({ QStringLiteral("updateWindowGrouping"), mode });
}

void SettingsBridge::launcherSnapshot() { callLauncher({ QStringLiteral("snapshot") }); }

void SettingsBridge::shortcutsSnapshot() { callShortcuts({ QStringLiteral("snapshot") }); }

void SettingsBridge::updateShortcut(const QString& id, const QString& combo)
{
    callShortcuts({ QStringLiteral("updateShortcut"), id, combo });
}

void SettingsBridge::resetShortcut(const QString& id)
{
    callShortcuts({ QStringLiteral("resetShortcut"), id });
}

void SettingsBridge::updateLauncherDisplayMode(const QString& mode)
{
    callLauncher({ QStringLiteral("updateDisplayMode"), mode });
}

void SettingsBridge::updateLauncherMotion(const QString& style)
{
    callLauncher({ QStringLiteral("updateMotion"), style });
}

void SettingsBridge::updateLauncherProfileIconSize(const QString& mode, const QString& size)
{
    callLauncher({ QStringLiteral("updateProfileIconSize"), mode, size });
}

void SettingsBridge::updateLauncherProfileDensity(const QString& mode, const QString& density)
{
    callLauncher({ QStringLiteral("updateProfileDensity"), mode, density });
}

void SettingsBridge::updateLauncherProfileFontWeight(const QString& mode, const QString& weight)
{
    callLauncher({ QStringLiteral("updateProfileFontWeight"), mode, weight });
}

void SettingsBridge::resetLauncherLayoutProfile(const QString& mode)
{
    callLauncher({ QStringLiteral("resetProfile"), mode });
}

void SettingsBridge::integrationSnapshot()
{
    if (m_integrationPending)
        return;
    m_integrationPending = true;
    callShell(QStringLiteral("integration-status"), { QStringLiteral("snapshot") },
        QStringLiteral("Integration status request failed"), RequestKind::Integration);
}

void SettingsBridge::setInputMethodEnabled(bool enabled)
{
    callShell(QStringLiteral("inputmethod-settings"),
        { QStringLiteral("setEnabled"), enabled ? QStringLiteral("true") : QStringLiteral("false") },
        QStringLiteral("Input method settings request failed"), RequestKind::Integration);
}

void SettingsBridge::setInputMethodPresentation(const QVariantMap& patch)
{
    callShell(QStringLiteral("inputmethod-settings"),
        { QStringLiteral("updatePresentation"),
            QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(patch)).toJson(QJsonDocument::Compact)) },
        QStringLiteral("Input method settings request failed"), RequestKind::Integration);
}

void SettingsBridge::i18nSnapshot() { callI18n({ QStringLiteral("snapshot") }); }

void SettingsBridge::updateLanguage(const QString& language)
{
    callI18n({ QStringLiteral("updateLanguage"), language });
}

QVariantMap SettingsBridge::notificationSnapshotFromReply(const QString& payload)
{
    QJsonParseError error;
    const QJsonDocument document = QJsonDocument::fromJson(payload.toUtf8(), &error);
    const QJsonObject object = document.object();
    if (error.error != QJsonParseError::NoError || !document.isObject()
        || !object.value(QStringLiteral("ready")).isBool()
        || !object.value(QStringLiteral("sources")).isArray()
        || !object.value(QStringLiteral("blockedKeys")).isArray()) {
        setLastError(QStringLiteral("桌面环境返回了无效的通知设置"));
        return { };
    }
    setLastError({ });
    return object.toVariantMap();
}

QVariantMap SettingsBridge::snapshotFromReply(const QString& payload)
{
    if (payload.isEmpty())
        return { };

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(payload.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(
            QStringLiteral("The desktop environment returned an invalid Dock configuration"));
        return { };
    }

    const QJsonObject object = document.object();
    if (!object.contains(QStringLiteral("baseHeight"))
        || !object.contains(QStringLiteral("windowGrouping"))) {
        setLastError(
            QStringLiteral("The Dock configuration from the desktop environment is incomplete"));
        return { };
    }

    setLastError(object.value(QStringLiteral("error")).toString());
    return {
        { QStringLiteral("autoHideApps"), object.value(QStringLiteral("autoHideApps")).toArray().toVariantList() },
        { QStringLiteral("runningApps"), object.value(QStringLiteral("runningApps")).toArray().toVariantList() },
        { QStringLiteral("baseHeight"), object.value(QStringLiteral("baseHeight")).toDouble() },
        { QStringLiteral("position"), object.value(QStringLiteral("position")).toString() },
        // contentStyle/dockStyle are read straight back by the dock page's
        // applyState; without them the two pickers snap back to index 0 on
        // every snapshot refresh.
        { QStringLiteral("contentStyle"), object.value(QStringLiteral("contentStyle")).toString() },
        { QStringLiteral("dockStyle"), object.value(QStringLiteral("dockStyle")).toString() },
        // Hover magnification. The shell sends the effective values, so an
        // untouched profile opens on exactly what the Dock is drawing; the
        // fallbacks match the macOS defaults the page starts with.
        { QStringLiteral("hoverScale"), object.value(QStringLiteral("hoverScale")).toDouble(1.19) },
        { QStringLiteral("iconMode"), object.value(QStringLiteral("iconMode")).toString() },
        { QStringLiteral("iconOpacity"), object.value(QStringLiteral("iconOpacity")).toDouble() },
        { QStringLiteral("iconTintColor"),
            object.value(QStringLiteral("iconTintColor")).toString() },
        { QStringLiteral("visibilityMode"),
            object.value(QStringLiteral("visibilityMode")).toString() },
        { QStringLiteral("windowGrouping"),
            object.value(QStringLiteral("windowGrouping")).toString() },
        { QStringLiteral("showLauncher"),
            object.value(QStringLiteral("showLauncher")).toBool(true) },
        { QStringLiteral("showTrash"), object.value(QStringLiteral("showTrash")).toBool(true) },
        { QStringLiteral("showNotificationBadges"),
            object.value(QStringLiteral("showNotificationBadges")).toBool(true) },
        { QStringLiteral("showRevealIndicator"),
            object.value(QStringLiteral("showRevealIndicator")).toBool(true) },
    };
}

QVariantMap SettingsBridge::i18nSnapshotFromReply(const QString& payload)
{
    if (payload.isEmpty())
        return { };

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(payload.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(
            QStringLiteral("The desktop environment returned an invalid language configuration"));
        return { };
    }

    const QJsonObject object = document.object();
    setLastError({ });
    // No default: a reply without a language leaves the window on the persisted
    // value applied at startup instead of guessing a concrete language.
    return {
        { QStringLiteral("language"),
            object.value(QStringLiteral("language")).toString() },
    };
}

QVariantMap SettingsBridge::launcherSnapshotFromReply(const QString& payload)
{
    if (payload.isEmpty())
        return { };

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(payload.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(
            QStringLiteral("The desktop environment returned an invalid launcher configuration"));
        return { };
    }

    const QJsonObject object = document.object();
    if (object.contains(QStringLiteral("error"))) {
        setLastError(object.value(QStringLiteral("error")).toString());
        return { };
    }
    if (!object.contains(QStringLiteral("displayMode"))) {
        setLastError(QStringLiteral(
            "The launcher configuration from the desktop environment is incomplete"));
        return { };
    }

    setLastError({ });
    return {
        { QStringLiteral("displayMode"), object.value(QStringLiteral("displayMode")).toString() },
        { QStringLiteral("layoutProfiles"),
            object.value(QStringLiteral("layoutProfiles")).toObject().toVariantMap() },
        { QStringLiteral("motion"), object.value(QStringLiteral("motion")).toObject().toVariantMap() },
    };
}

QVariantMap SettingsBridge::integrationSnapshotFromReply(const QString& payload)
{
    if (payload.isEmpty())
        return { { QStringLiteral("shellReady"), false } };

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(payload.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(
            QStringLiteral("The desktop environment returned an invalid integration status"));
        return { { QStringLiteral("shellReady"), false } };
    }
    setLastError({ });
    return document.object().toVariantMap();
}

QVariantMap SettingsBridge::shortcutsSnapshotFromReply(const QString& payload)
{
    if (payload.isEmpty())
        return { };

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(payload.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(
            QStringLiteral("The desktop environment returned an invalid shortcuts configuration"));
        return { };
    }

    const QJsonObject object = document.object();
    if (!object.contains(QStringLiteral("shortcuts"))) {
        setLastError(QStringLiteral(
            "The shortcuts configuration from the desktop environment is incomplete"));
        return { };
    }

    QVariantList shortcuts;
    for (const QJsonValue& value : object.value(QStringLiteral("shortcuts")).toArray()) {
        const QJsonObject item = value.toObject();
        shortcuts.append(QVariantMap {
            { QStringLiteral("id"), item.value(QStringLiteral("id")).toString() },
            { QStringLiteral("description"), item.value(QStringLiteral("description")).toString() },
            { QStringLiteral("defaultCombo"),
                item.value(QStringLiteral("defaultCombo")).toString() },
            { QStringLiteral("combo"), item.value(QStringLiteral("combo")).toString() },
            { QStringLiteral("custom"), item.value(QStringLiteral("custom")).toBool() },
        });
    }

    // The Shell validates rebinding requests and reports rejections
    // (unknown id, malformed combo, duplicate binding) inline instead of
    // failing the IPC call, so surface it the same way as transport errors.
    const QString error = object.value(QStringLiteral("error")).toString();
    setLastError(error);
    return {
        { QStringLiteral("shortcuts"), shortcuts },
        { QStringLiteral("error"), error },
    };
}

namespace {
// A probe runs on a worker thread whose owner joins it during shutdown; every
// D-Bus round-trip in it must be bounded or a hung service stalls the exit for
// as long as the service stays silent (measured at 4.5s against a 5s-lag
// responder). kDbusProbeTimeoutMs mirrors the daemon's kDbusCallTimeoutMs.
constexpr int kDbusProbeTimeoutMs = 2000;

QDBusMessage boundedBusCall(const QDBusConnection& bus, const QString& service,
    const QString& path, const QString& interface, const QString& method,
    const QVariantList& arguments = {})
{
    QDBusInterface target(service, path, interface, bus);
    target.setTimeout(kDbusProbeTimeoutMs);
    if (arguments.isEmpty())
        return target.call(method);
    return target.callWithArgumentList(QDBus::Block, method, arguments);
}

} // namespace

void SettingsBridge::startIntegrationProbe(const QVariantMap& replyMap)
{
    m_probeTasks.start(
        [replyMap] {
            QVariantMap result = replyMap;

            const QDBusConnection sessionBus = QDBusConnection::sessionBus();
            auto* busInterface = sessionBus.interface();
            const QThread* worker = QThread::currentThread();
            QString notificationProvider = QStringLiteral("none");
            QString notificationOwner;
            uint notificationPid = 0;
            if (busInterface && !worker->isInterruptionRequested()) {
                // Direct bus messages with an explicit timeout: serviceOwner/
                // servicePid on the shared QDBusConnectionInterface cannot be
                // bounded, and a hung notification service would stall the
                // probe past its owner's shutdown join.
                const QDBusMessage ownerReply = boundedBusCall(sessionBus,
                    QStringLiteral("org.freedesktop.DBus"),
                    QStringLiteral("/org/freedesktop/DBus"),
                    QStringLiteral("org.freedesktop.DBus"), QStringLiteral("GetNameOwner"),
                    { QVariant(QStringLiteral("org.freedesktop.Notifications")) });
                if (ownerReply.type() == QDBusMessage::ReplyMessage
                    && !ownerReply.arguments().isEmpty()) {
                    notificationOwner = ownerReply.arguments().constFirst().toString();
                }
                if (!notificationOwner.isEmpty()) {
                    const QDBusMessage pidReply = boundedBusCall(sessionBus,
                        QStringLiteral("org.freedesktop.DBus"),
                        QStringLiteral("/org/freedesktop/DBus"),
                        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("GetConnectionUnixProcessID"),
                        { QVariant(notificationOwner) });
                    if (pidReply.type() == QDBusMessage::ReplyMessage
                        && !pidReply.arguments().isEmpty()) {
                        notificationPid = pidReply.arguments().constFirst().toUInt();
                    }

                    QFile commandLine(QStringLiteral("/proc/%1/cmdline").arg(notificationPid));
                    QString command;
                    if (commandLine.open(QIODevice::ReadOnly)) {
                        QByteArray raw = commandLine.readAll();
                        raw.replace('\0', ' ');
                        command = QString::fromLocal8Bit(raw).trimmed();
                    }
                    if (command.contains(QStringLiteral("plasmashell"))) {
                        notificationProvider = QStringLiteral("plasma");
                    } else if (command.contains(QStringLiteral("/qs"))
                        || command.contains(QStringLiteral("quickshell"))) {
                        notificationProvider = QStringLiteral("kos");
                    } else {
                        notificationProvider = QStringLiteral("other");
                    }
                    result.insert(QStringLiteral("notificationCommand"), command);
                }
            }
            result.insert(QStringLiteral("notificationProvider"), notificationProvider);
            result.insert(QStringLiteral("notificationOwner"), notificationOwner);
            result.insert(QStringLiteral("notificationPid"), notificationPid);

            const bool interrupted = worker->isInterruptionRequested();
            // loadedEffects is an async Q_PROPERTY, not a D-Bus method: read it
            // through the Properties interface so the round-trip carries the
            // same explicit timeout as everything else in this probe. The
            // property lives on KWin's /Effects object (not /org/kde/KWin),
            // and Properties.Get wraps its reply in a D-Bus variant whose
            // payload demarshals to QStringList.
            QStringList loadedEffects;
            bool kwinAvailable = false;
            if (!interrupted) {
                QDBusInterface effectsService(QStringLiteral("org.kde.KWin"),
                    QStringLiteral("/Effects"),
                    QStringLiteral("org.freedesktop.DBus.Properties"), sessionBus);
                effectsService.setTimeout(kDbusProbeTimeoutMs);
                const QDBusMessage propertyReply = effectsService.call(QStringLiteral("Get"),
                    QStringLiteral("org.kde.kwin.Effects"), QStringLiteral("loadedEffects"));
                kwinAvailable = propertyReply.type() == QDBusMessage::ReplyMessage
                    && !propertyReply.arguments().isEmpty();
                if (kwinAvailable) {
                    const QVariant value = propertyReply.arguments().constFirst();
                    const QVariant payload
                        = value.metaType() == QMetaType::fromType<QDBusVariant>()
                        ? qvariant_cast<QDBusVariant>(value).variant() : value;
                    loadedEffects = payload.toStringList();
                }
            }
            result.insert(
                QStringLiteral("glassLoaded"), loadedEffects.contains(QStringLiteral("glass")));
            result.insert(QStringLiteral("dockAnimationLoaded"),
                loadedEffects.contains(QStringLiteral("kos_dock_window_animation")));
            result.insert(QStringLiteral("contextMenuInputLoaded"),
                loadedEffects.contains(QStringLiteral("kos_context_menu_input")));
            if (!worker->isInterruptionRequested()) {
                const KWinPluginAbiStatus abi = inspectInstalledKWinPluginAbi();
                result.insert(QStringLiteral("kwinAbiChecked"), abi.checked);
                result.insert(QStringLiteral("kwinAbiMismatch"), abi.mismatch);
                result.insert(QStringLiteral("kwinCurrentVersion"), abi.kwinVersion);
                result.insert(QStringLiteral("kwinPluginVersion"), abi.pluginVersion);
                result.insert(QStringLiteral("kwinMismatchedPlugins"), abi.mismatchedPlugins);
            }
            if (!result.contains(QStringLiteral("inputMethodEnabled"))) {
                const QString configPath = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                    + QStringLiteral("/kos/inputmethod.json");
                QFile file(configPath);
                bool enabled = false;
                if (file.open(QIODevice::ReadOnly)) {
                    const auto doc = QJsonDocument::fromJson(file.readAll());
                    enabled = doc.object().value(QStringLiteral("enabled")).toBool(false);
                }
                result.insert(QStringLiteral("inputMethodEnabled"), enabled);
            }
            result.insert(QStringLiteral("updatedAt"),
                QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss")));

            return result;
        },
        [this](const QVariantMap& result) {
            m_integrationPending = false;
            emit integrationSnapshotChanged(result);
        });
}

void SettingsBridge::callDock(const QStringList& arguments)
{
    callShell(QStringLiteral("dock-settings"), arguments,
        QStringLiteral("Dock settings request failed"), RequestKind::Dock);
}

void SettingsBridge::pumpDockRequests()
{
    if (m_dockBusy || m_dockQueue.isEmpty())
        return;
    m_dockBusy = true;
    const DockRequest request = m_dockQueue.takeFirst();
    sendShellRequest(
        QStringLiteral("dock-settings"), request.arguments, request.fallbackError, request.kind);
}

QVariantMap SettingsBridge::latestDockState(const QString& payload)
{
    const QVariantMap state = snapshotFromReply(payload);
    // Intermediate acknowledgements clear pending flags without replacing
    // a newer selection that is still queued for the Shell.
    return m_dockQueue.isEmpty() ? state : QVariantMap { };
}

void SettingsBridge::finishDockRequest()
{
    m_dockBusy = false;
    pumpDockRequests();
}

void SettingsBridge::callLauncher(const QStringList& arguments)
{
    callShell(QStringLiteral("applauncher-settings"), arguments,
        QStringLiteral("Launcher settings request failed"), RequestKind::Launcher);
}

void SettingsBridge::callShortcuts(const QStringList& arguments)
{
    callShell(QStringLiteral("shortcuts-settings"), arguments,
        QStringLiteral("Shortcuts request failed"), RequestKind::Shortcuts);
}

void SettingsBridge::callI18n(const QStringList& arguments)
{
    callShell(QStringLiteral("i18n-settings"), arguments,
        QStringLiteral("Language settings request failed"), RequestKind::I18nSnapshot);
}
