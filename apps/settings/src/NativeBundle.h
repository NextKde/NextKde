#pragma once

#include "AppCatalog.h"

// No caller-provided URL, executable, destination or shell arguments.
// Mutations always resolve their own current, verified catalog selection.
namespace NativeBundle {
inline bool handles(const QVariantMap &entry)
{
    return entry.value("format") == QStringLiteral("native-bundle");
}
QVariantList entries(); // Includes owned, withdrawn apps for offline removal.
QVariantMap find(const QString &id);
QVariantMap inventory(const QVariantMap &entry);
QVariantMap prepare(const QString &id, const QString &action);
QVariantMap execute(const QString &id, const QString &action, const QString &planId,
                    const AppCatalog::Cancelled &cancelled = [] { return false; });
}
