#include "PlatformServer.h"
#include "../wallpaper/PlasmaWallpaperAdapter.h"

#include <QCoreApplication>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QtConcurrent>

namespace KosPlatform {

bool PlatformServer::handleWallpaperOperation(QLocalSocket *socket,
                                               const QJsonObject &request)
{
    const QString op = operation(request);
    if (op == QStringLiteral("wallpaper.palette.set")) {
        const bool ok = m_wallpaperPalette.update(socket, request.value(QStringLiteral("payload")).toObject());
        respond(socket, request, ok, {}, ok ? QString() : QStringLiteral("wallpaper-palette-rejected"),
                ok ? QString() : QStringLiteral("No confirmed wallpaper or invalid palette"));
        return true;
    }
    if (op == QStringLiteral("wallpaper.preview.desktop")) {
        const QPointer<QLocalSocket> guardedSocket(socket);
        const QPointer<PlatformServer> guard(this);
        const bool showing = request.value(QStringLiteral("payload")).toObject()
            .value(QStringLiteral("showing")).toBool();
        PlasmaWallpaperAdapter::showDesktop(showing,
            [guard, guardedSocket, request](bool ok, bool previous, const QString &error) {
                if (guard && guardedSocket)
                    guard->respond(guardedSocket, request, ok,
                        QJsonObject{{QStringLiteral("previous"), previous}},
                        ok ? QString() : QStringLiteral("desktop-preview-failed"), error);
            });
        return true;
    }
    if (op != QStringLiteral("wallpaper.plasma.proxy")
            && op != QStringLiteral("wallpaper.plasma.restore"))
        return false;

    const auto generation = m_wallpaperPalette.beginHandoff();
    const bool proxy = op == QStringLiteral("wallpaper.plasma.proxy");
    // A shell that keeps the Plasma wallpaper in sync is only meaningful while
    // a plasmashell owns the desktop. Without it (masked by the user, or a
    // session where the takeover never ran) the mirror is a no-op: reporting a
    // failure would make the Shell retry a service that does not exist and
    // leave a permanent error in the wallpaper page.
    if (!PlasmaWallpaperAdapter::available()) {
        if (proxy)
            m_wallpaperPalette.confirm(generation, socket);
        respond(socket, request, true,
            QJsonObject{{QStringLiteral("skipped"), true}});
        return true;
    }

    const QJsonObject payload = request.value(QStringLiteral("payload")).toObject();
    const int screens = payload.value(QStringLiteral("screenCount")).toInt();
    const QString accent = payload.value(QStringLiteral("accent")).toString();
    // Fallback for screens past the saved backup when the takeover is undone.
    const QString image = payload.value(QStringLiteral("imagePath")).toString();
    const bool dark = payload.value(QStringLiteral("dark")).toBool();
    const QPointer<QLocalSocket> guardedSocket(socket);
    auto *watcher = new QFutureWatcher<QPair<bool, QString>>(this);
    connect(watcher, &QFutureWatcherBase::finished, this,
            [this, watcher, guardedSocket, request, proxy, generation] {
        const auto result = watcher->result();
        if (result.first && proxy)
            m_wallpaperPalette.confirm(generation, guardedSocket.data());
        if (guardedSocket) {
            respond(guardedSocket.data(), request, result.first, {},
                    result.first ? QString() : QStringLiteral("plasma-wallpaper-failed"),
                    result.second, !result.first);
        }
        watcher->deleteLater();
    });
    watcher->setFuture(QtConcurrent::run([op, accent, dark, screens, image] {
        QString error;
        const bool ok = op == QStringLiteral("wallpaper.plasma.proxy")
            ? PlasmaWallpaperAdapter::applyProxy(accent, dark, screens, &error)
            : PlasmaWallpaperAdapter::restoreImage(image, screens, &error);
        return QPair<bool, QString>(ok, error);
    }));
    return true;
}

void PlatformServer::runDepthGenerate(QLocalSocket *socket, const QJsonObject &request)
{
    const QFileInfo worker(QCoreApplication::applicationDirPath()
        + QStringLiteral("/kos-ai-worker"));
    if (!worker.exists() || !worker.isFile() || !worker.isExecutable()) {
        respond(socket, request, false, {}, QStringLiteral("ai-worker-not-installed"),
                QStringLiteral("端侧 AI 引擎未安装"), false);
        return;
    }

    const QString requestedPath = request.value(QStringLiteral("payload")).toObject()
        .value(QStringLiteral("imagePath")).toString();
    const QFileInfo imageInfo(requestedPath);
    if (!imageInfo.isAbsolute() || !imageInfo.exists() || !imageInfo.isFile()
        || imageInfo.canonicalFilePath().isEmpty()) {
        respond(socket, request, false, {}, QStringLiteral("invalid-image-path"),
                QStringLiteral("图片路径无效或文件不存在"), false);
        return;
    }

    const QPointer<QLocalSocket> guardedSocket(socket);
    const QString imagePath = imageInfo.canonicalFilePath();
    const bool prepareSpatial = request.value(QStringLiteral("payload"))
        .toObject().value(QStringLiteral("prepareSpatial")).toBool(false);
    m_aiWorker.generateDepth(imagePath,
        [this, guardedSocket, request](bool ok, const QJsonObject &result,
                                      const QString &code, const QString &message,
                                      bool retryable) {
        if (!ok) {
            respond(guardedSocket.data(), request, false, {}, code, message, retryable);
            return;
        }
        respond(guardedSocket.data(), request, true, result);
    }, prepareSpatial);
}

} // namespace KosPlatform
