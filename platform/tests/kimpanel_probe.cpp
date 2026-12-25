#include "KimpanelBridge.h"
#include <QCoreApplication>
#include <QEventLoop>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTextStream>
#include <QTimer>
#include <cstdlib>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    KosPlatform::KimpanelBridge bridge;
    const QString mode = app.arguments().value(1);
    if (mode == "off") {
        bridge.setShellConnected(true);
        return bridge.isTakeoverActive() ? 1 : 0;
    }
    if (mode == "recover")
        return bridge.isTakeoverActive() ? 1 : 0;
    bridge.setShellConnected(true);
    const bool enabled = bridge.setUserEnabled(true);
    if (mode == "failure")
        return !enabled && !bridge.isTakeoverActive() ? 0 : 2;
    if (!enabled || !bridge.isTakeoverActive()) {
        QTextStream(stderr) << QJsonDocument(bridge.currentState()).toJson();
        return 3;
    }
    if (mode == "actions") {
        if (!bridge.candidateActionsSupported()
            || !bridge.currentState().value(QStringLiteral("candidateActionsSupported")).toBool())
            return 6;
        QEventLoop loop;
        QJsonArray received;
        bool supported = false;
        bridge.candidateActions(1, [&](const QJsonArray &actions, bool isSupported) {
            received = actions;
            supported = isSupported;
            loop.quit();
        });
        QTimer::singleShot(1000, &loop, &QEventLoop::quit);
        loop.exec();
        if (!supported || received.size() != 1)
            return 7;
        const auto first = received.at(0).toObject();
        if (first.value(QStringLiteral("id")).toInt() != 0
            || first.value(QStringLiteral("text")).toString() != QStringLiteral("忘记词汇"))
            return 8;
        bool triggered = false;
        bridge.triggerCandidateAction(1, 0, [&](bool ok) {
            triggered = ok;
            loop.quit();
        });
        QTimer::singleShot(1000, &loop, &QEventLoop::quit);
        loop.exec();
        if (!triggered)
            return 9;
        if (!bridge.setUserEnabled(false))
            return 4;
        return bridge.isTakeoverActive() ? 5 : 0;
    }
    if (mode == "actions-legacy") {
        if (bridge.candidateActionsSupported()
            || bridge.currentState().value(QStringLiteral("candidateActionsSupported")).toBool())
            return 10;
        QJsonArray received;
        bool supported = true;
        bridge.candidateActions(0, [&](const QJsonArray &actions, bool isSupported) {
            received = actions;
            supported = isSupported;
        });
        if (supported || !received.isEmpty())
            return 11;
        if (!bridge.setUserEnabled(false))
            return 4;
        return bridge.isTakeoverActive() ? 5 : 0;
    }
    if (mode == "crash")
        std::_Exit(0); // Simulate SIGKILL; takeover must leave no durable addon state.
    if (mode == "disconnect")
        bridge.setShellConnected(false);
    else if (!bridge.setUserEnabled(false))
        return 4;
    return bridge.isTakeoverActive() ? 5 : 0;
}
