#include "SettingsBridge.h"

#include <QJsonArray>

void SettingsBridge::searchSettingsSnapshot(int requestId)
{
    m_platformThemeClient.request(QStringLiteral("file.search.settings.get"), {},
        [this, requestId](const CustomThemeIpcClient::Result &reply) {
            emit searchSettingsChanged(requestId, reply.result.toVariantMap(), reply.ok ? QString()
                : reply.errorCode == QStringLiteral("unknown-operation")
                    ? QStringLiteral("Update the platform service to configure file search.")
                    : reply.errorMessage);
        });
}

void SettingsBridge::setSearchFolders(int requestId, bool useDefaultRoots, const QStringList &folders)
{
    m_platformThemeClient.request(QStringLiteral("file.search.settings.set"),
        {{QStringLiteral("useDefaultRoots"), useDefaultRoots},
         {QStringLiteral("folders"), QJsonArray::fromStringList(folders)}},
        [this, requestId](const CustomThemeIpcClient::Result &reply) {
            if (reply.ok)
                searchSettingsSnapshot(requestId);
            else
                emit searchSettingsChanged(requestId, {}, reply.errorMessage);
        });
}
