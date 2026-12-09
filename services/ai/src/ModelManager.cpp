#include <LiquidAI/ModelManager.h>

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>

namespace {

QString modelCacheDirectory()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
        + QStringLiteral("/liquid-shell/models");
}

QJsonObject manifestEntry(const std::string &fileName)
{
    QString stateDir = qEnvironmentVariable("KOS_AI_STATE_DIR");
    if (stateDir.isEmpty()) {
        QString stateBase = qEnvironmentVariable("XDG_STATE_HOME");
        if (stateBase.isEmpty())
            stateBase = QDir::homePath() + QStringLiteral("/.local/state");
        stateDir = stateBase + QStringLiteral("/kos/ai");
    }
    QFile file(stateDir + QStringLiteral("/models-manifest.json"));
    if (!file.open(QIODevice::ReadOnly) || file.size() > 1024 * 1024)
        return {};
    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
    if (!doc.isObject())
        return {};
    return doc.object().value(QStringLiteral("models")).toObject()
        .value(QString::fromStdString(fileName)).toObject();
}

bool isValidSha256Hex(const QString &value)
{
    if (value.size() != 64)
        return false;
    for (const QChar ch : value) {
        if (!((ch >= QLatin1Char('0') && ch <= QLatin1Char('9'))
              || (ch >= QLatin1Char('a') && ch <= QLatin1Char('f'))
              || (ch >= QLatin1Char('A') && ch <= QLatin1Char('F'))))
            return false;
    }
    return true;
}

std::filesystem::path toPath(const QString &path)
{
#ifdef _WIN32
    return std::filesystem::path(path.toStdWString());
#else
    return std::filesystem::path(path.toLocal8Bit().constData());
#endif
}

bool hashFile(const QString &path, QByteArray *digest)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return false;
    QCryptographicHash hash(QCryptographicHash::Sha256);
    while (!file.atEnd()) {
        const QByteArray chunk = file.read(1024 * 1024);
        if (chunk.isEmpty() && file.error() != QFileDevice::NoError)
            return false;
        hash.addData(chunk);
    }
    *digest = hash.result().toHex();
    return true;
}

bool ensureVerifiedLocalModel(const QString &fileName, const char *expectedSha256,
                              std::filesystem::path *path, std::string *error)
{
    const QString directory = modelCacheDirectory();
    if (directory.isEmpty()) {
        *error = "未找到模型缓存目录";
        return false;
    }
    const QString destination = directory + QLatin1Char('/') + fileName;
    const std::string label = fileName.startsWith("depth-")
        ? "深度估计模型"
        : (fileName.startsWith("lama-") ? "背景补全模型" : "前景分割模型");
    if (LiquidAI::ModelManager::progress)
        LiquidAI::ModelManager::progress("正在校验" + label, -1, -1);

    QByteArray digest;
    if (QFileInfo(destination).isFile() && hashFile(destination, &digest)
        && digest == QByteArray(expectedSha256)) {
        *path = toPath(destination);
        return true;
    }

    *error = "未安装空间壁纸模型，请在「设置 → 应用与服务 → 服务」中安装";
    return false;
}

} // namespace

namespace LiquidAI {

thread_local ModelManager::Progress ModelManager::progress;

std::string ModelManager::resolvedModelSha256(const std::string &fileName,
                                              const char *fallbackSha256)
{
    const QString overrideSha = manifestEntry(fileName)
        .value(QStringLiteral("sha256")).toString().trimmed().toLower();
    if (isValidSha256Hex(overrideSha))
        return overrideSha.toStdString();
    return fallbackSha256 ? std::string(fallbackSha256) : std::string();
}

bool ModelManager::ensureDepthAnythingV2Small(std::filesystem::path *path,
                                             std::string *error) const
{
    const std::string sha = resolvedModelSha256("depth-anything-v2-small-vits.onnx", modelSha256);
    return ensureVerifiedLocalModel(QStringLiteral("depth-anything-v2-small-vits.onnx"),
                                    sha.c_str(), path, error);
}

bool ModelManager::ensureForegroundBiRefNet(std::filesystem::path *path,
                                            std::string *error) const
{
    const std::string sha = resolvedModelSha256("birefnet-lite.onnx", birefnetModelSha256);
    return ensureVerifiedLocalModel(QStringLiteral("birefnet-lite.onnx"),
                                    sha.c_str(), path, error);
}

bool ModelManager::ensureInpaintLaMa(std::filesystem::path *path,
                                     std::string *error) const
{
    const std::string sha = resolvedModelSha256("lama-inpaint.onnx", inpaintModelSha256);
    return ensureVerifiedLocalModel(QStringLiteral("lama-inpaint.onnx"),
                                    sha.c_str(), path, error);
}

} // namespace LiquidAI
