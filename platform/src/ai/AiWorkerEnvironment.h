#pragma once

#include <QProcessEnvironment>

namespace KosPlatform {

// Set defaults only on the child, before the dynamic loader initializes OpenBLAS.
inline void applyArm64WorkerDefaults(QProcessEnvironment &env, bool hasSve, qint64 ramBytes)
{
    if (!hasSve && !env.contains(QStringLiteral("OPENBLAS_CORETYPE")))
        env.insert(QStringLiteral("OPENBLAS_CORETYPE"), QStringLiteral("ARMV8"));

    constexpr qint64 fourGiB = 4LL * 1024 * 1024 * 1024;
    if (ramBytes > 0 && ramBytes <= fourGiB && !env.contains(QStringLiteral("KOS_AI_LOW_MEMORY")))
        env.insert(QStringLiteral("KOS_AI_LOW_MEMORY"), QStringLiteral("1"));
    if (env.value(QStringLiteral("KOS_AI_LOW_MEMORY")) == QStringLiteral("1")
        && !env.contains(QStringLiteral("OPENBLAS_NUM_THREADS")))
        env.insert(QStringLiteral("OPENBLAS_NUM_THREADS"), QStringLiteral("1"));
}

} // namespace KosPlatform
