#include "SettingsBridge.h"

#include <QJsonArray>

void SettingsBridge::searchSettingsSnapshot()
{
    m_platformThemeClient.request(QStringLiteral("file.search.settings.get"), {},
        [this](const CustomThemeIpcClient::Result &reply) {
            emit searchSettingsChanged(reply.result.toVariantMap(), reply.ok ? QString()
                : reply.errorCode == QStringLiteral("unknown-operation")
                    ? QStringLiteral("Update the platform service to configure file search.")
                    : reply.errorMessage);
        });
}

void SettingsBridge::setSearchFolders(bool useDefaultRoots, const QStringList &folders)
{
    m_platformThemeClient.request(QStringLiteral("file.search.settings.set"),
        {{QStringLiteral("useDefaultRoots"), useDefaultRoots},
         {QStringLiteral("folders"), QJsonArray::fromStringList(folders)}},
        [this](const CustomThemeIpcClient::Result &reply) {
            if (reply.ok)
                searchSettingsSnapshot();
            else
                emit searchSettingsChanged({}, reply.errorMessage);
        });
}
