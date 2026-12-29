#include "../src/ai/AiWorkerClient.h"
#include "../src/ai/AiWorkerEnvironment.h"

#include <QCoreApplication>
#include <QJsonObject>
#include <QTimer>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    constexpr qint64 fourGiB = 4LL * 1024 * 1024 * 1024;
    QProcessEnvironment small;
    KosPlatform::applyArm64WorkerDefaults(small, false, fourGiB);
    if (small.value("OPENBLAS_CORETYPE") != "ARMV8" || small.value("KOS_AI_LOW_MEMORY") != "1"
        || small.value("OPENBLAS_NUM_THREADS") != "1")
        return 1;

    QProcessEnvironment large;
    KosPlatform::applyArm64WorkerDefaults(large, true, fourGiB * 2);
    if (!large.isEmpty())
        return 1;
    KosPlatform::applyArm64WorkerDefaults(large, false, 0);
    if (large.value("OPENBLAS_CORETYPE") != "ARMV8" || large.contains("KOS_AI_LOW_MEMORY"))
        return 1;

    QProcessEnvironment custom;
    custom.insert("OPENBLAS_CORETYPE", "custom");
    custom.insert("OPENBLAS_NUM_THREADS", "3");
    custom.insert("KOS_AI_LOW_MEMORY", "0");
    const auto original = custom;
    KosPlatform::applyArm64WorkerDefaults(custom, false, fourGiB);
    if (custom != original)
        return 1;

    KosPlatform::AiWorkerClient client;
    int completed = 0;
    bool failed = false;

    const auto finish = [&](bool ok, const QJsonObject &result,
                            const QString &, const QString &, bool) {
        if (!ok || result.value(QStringLiteral("depthPath")).toString()
                       != QStringLiteral("/test/depth.png")) {
            failed = true;
            app.quit();
            return;
        }
        ++completed;
        if (completed == 1) {
            // Start after the first response has drained. The worker is warm
            // and waiting for input, which is the regression case.
            QTimer::singleShot(100, &app, [&] {
                client.generateDepth(QStringLiteral("second"),
                                     [&](bool secondOk, const QJsonObject &secondResult,
                                         const QString &, const QString &, bool) {
                    failed = !secondOk
                        || secondResult.value(QStringLiteral("depthPath")).toString()
                               != QStringLiteral("/test/depth.png");
                    ++completed;
                    if (failed) { app.quit(); return; }
                    client.generateDepth("slow", [&](bool ok, const QJsonObject &,
                                                      const QString &code, const QString &, bool retryable) {
                        failed = ok || code != "spatial-canceled" || retryable;
                        ++completed;
                    });
                    QTimer::singleShot(150, &app, [&] {
                        const auto status = client.status();
                        failed = failed || !status.value("busy").toBool()
                            || status.value("received").toInt() != 50;
                        client.cancel();
                        failed = failed || client.status().value("busy").toBool();
                        // A canceled worker must restart immediately, without crash cooldown.
                        client.resourceOperation("spatial.initialize", "", [&](bool ok, const QJsonObject &result,
                            const QString &, const QString &, bool) {
                            failed = failed || !ok || result.value("depthPath").toString() != "/test/depth.png";
                            ++completed;
                            app.quit();
                        });
                    });
                });
            });
        }
    };

    QTimer::singleShot(5000, &app, [&] {
        failed = true;
        app.quit();
    });
    client.generateDepth(QStringLiteral("first"), finish);
    app.exec();
    return failed || completed != 4 ? 1 : 0;
}
