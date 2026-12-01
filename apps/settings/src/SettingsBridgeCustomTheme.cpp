#include "SettingsBridge.h"

#include <QJsonArray>
#include <QJsonObject>
#include <QSettings>
#include <QStringList>

namespace {

// Converts the daemon's themes array (JSON objects) into the QVariantList the
// QML grid consumes. Each entry keeps the same keys: kind, id, name, preview.
QVariantList themesFromReply(const QJsonObject& result)
{
    QVariantList themes;
    const QJsonArray array = result.value(QStringLiteral("themes")).toArray();
    for (const auto& value : array) {
        if (value.isObject())
            themes.append(value.toObject().toVariantMap());
    }
    return themes;
}

} // namespace

void SettingsBridge::customThemeSnapshot()
{
    m_platformThemeClient.request(QStringLiteral("theme.custom-installed"), {},
        [this](const CustomThemeIpcClient::Result& result) {
        if (!result.ok) {
            setCustomThemeError(result.errorMessage.isEmpty()
                ? QStringLiteral("Unable to list installed themes")
                : result.errorMessage);
            return;
        }
        emit customThemeSnapshotChanged(themesFromReply(result.result));
    });
}

void SettingsBridge::installCustomThemeUrl(const QString& url)
{
    m_platformThemeClient.request(QStringLiteral("theme.custom-install"),
        { { QStringLiteral("source"), QStringLiteral("url") },
          { QStringLiteral("url"), url } },
        [this](const CustomThemeIpcClient::Result& result) {
        if (!result.ok) {
            setCustomThemeError(result.errorMessage.isEmpty()
                ? QStringLiteral("Unable to install the theme")
                : result.errorMessage);
            return;
        }
        emit customThemeInstallFinished(result.result.toVariantMap());
    });
}

void SettingsBridge::installCustomThemeFile(const QString& path)
{
    m_platformThemeClient.request(QStringLiteral("theme.custom-install"),
        { { QStringLiteral("source"), QStringLiteral("file") },
          { QStringLiteral("path"), path } },
        [this](const CustomThemeIpcClient::Result& result) {
        if (!result.ok) {
            setCustomThemeError(result.errorMessage.isEmpty()
                ? QStringLiteral("Unable to install the theme")
                : result.errorMessage);
            return;
        }
        emit customThemeInstallFinished(result.result.toVariantMap());
    });
}

void SettingsBridge::applyCustomTheme(const QString& kind, const QString& id)
{
    // The toggle's choice is persisted and sent along so the daemon restores
    // (or honors) the theme's own window controls accordingly.
    const bool preserveEffects = customThemePreserveEffects();
    m_platformThemeClient.request(QStringLiteral("theme.custom-apply"),
        { { QStringLiteral("kind"), kind },
          { QStringLiteral("id"), id },
          { QStringLiteral("preserveEffects"), preserveEffects } },
        [this](const CustomThemeIpcClient::Result& result) {
        if (!result.ok) {
            setCustomThemeError(result.errorMessage.isEmpty()
                ? QStringLiteral("Unable to apply the theme")
                : result.errorMessage);
            return;
        }
        emit customThemeApplied(result.result.value(QStringLiteral("applied")).toBool());
    });
}

void SettingsBridge::removeCustomTheme(const QString& kind, const QString& id)
{
    m_platformThemeClient.request(QStringLiteral("theme.custom-remove"),
        { { QStringLiteral("kind"), kind },
          { QStringLiteral("id"), id } },
        [this](const CustomThemeIpcClient::Result& result) {
        if (!result.ok) {
            setCustomThemeError(result.errorMessage.isEmpty()
                ? QStringLiteral("Unable to remove the theme")
                : result.errorMessage);
            return;
        }
        emit customThemeRemoved(result.result.value(QStringLiteral("removed")).toBool());
    });
}

bool SettingsBridge::customThemePreserveEffects() const
{
    QSettings settings;
    return settings.value(QStringLiteral("customTheme/preserveEffects"), true).toBool();
}

QString SettingsBridge::customThemeError() const
{
    return m_customThemeError;
}

void SettingsBridge::setCustomThemePreserveEffects(bool preserve)
{
    QSettings settings;
    settings.setValue(QStringLiteral("customTheme/preserveEffects"), preserve);
    emit customThemePreserveEffectsChanged();
    // The toggle must take effect on the active theme immediately. Re-state
    // only the window decoration (never the whole theme), so a separately
    // chosen icon/color set is not reset to the theme's defaults.
    m_platformThemeClient.request(QStringLiteral("theme.custom-preserve-effects"),
        { { QStringLiteral("preserveEffects"), preserve } },
        [](const CustomThemeIpcClient::Result&) {
            // Fire-and-forget: the daemon re-states the decoration; errors
            // surface on the next snapshot/apply.
        });
}
