#include "KimpanelBridge.h"
#include <QCoreApplication>
#include <QDBusConnectionInterface>
#include <QDBusReply>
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
    if (mode == "status") {
        // Properties as Fcitx 5 sends them: name, icon and mode of the input
        // method, and its label at the end.
        const auto shows = [&](const char *property, const char *label, const char *name) {
            QMetaObject::invokeMethod(&bridge, "onUpdateProperty", Q_ARG(QString, QString::fromUtf8(property)));
            const auto state = bridge.currentState();
            const bool ok = state.value(QStringLiteral("imLabel")).toString() == QString::fromUtf8(label)
                && state.value(QStringLiteral("imName")).toString() == QString::fromUtf8(name);
            if (!ok)
                QTextStream(stderr) << property << ": " << QJsonDocument(state).toJson();
            return ok;
        };
        if (!shows("/Fcitx/im:Keyboard - French:input-keyboard::menu,label=fr", "fr", "Keyboard - French")
            || !shows("/Fcitx/im:中州韵:fcitx-rime:朙月拼音:menu,label=朙", "朙", "中州韵 · 朙月拼音")
            || !shows("/Fcitx/im:Mozc:fcitx-mozc:Hiragana:menu,label=あ", "あ", "Mozc · Hiragana")
            // No text field has the focus: the last input method stays.
            || !shows("/Fcitx/im:Not available:input-keyboard::menu,label=", "あ", "Mozc · Hiragana")
            // The option "Prefer Text Icon" of Fcitx.
            || !shows("/Fcitx/im:en::Keyboard - English (US):menu,label=en", "en", "Keyboard - English (US)")
            || !shows("/Fcitx/im:::Not available:menu,label=", "en", "Keyboard - English (US)")
            // An engine without a label, and another Kimpanel client.
            || !shows("/Fcitx/im:Unikey:fcitx-unikey::menu,label=", "U", "Unikey")
            || !shows("/Fcitx/im:Pinyin:fcitx-pinyin:Pinyin Input Method", "Pinyin", "Pinyin Input Method"))
            return 16;
        bridge.toggle();
        return bridge.setUserEnabled(false) ? 0 : 4;
    }
    if (mode == "actions") {
        if (!bridge.candidateActionsSupported()
            || !bridge.currentState().value(QStringLiteral("candidateActionsSupported")).toBool())
            return 6;
        QEventLoop loop;
        QJsonArray received;
        bool supported = false;
        const auto owner = QDBusConnection::sessionBus().interface()->serviceOwner(
            QStringLiteral("org.nextkde.FcitxPanel")).value();
        const auto revision = owner + QStringLiteral("/1");
        auto publish = [&](const QString &token) {
            bridge.handleSetLookupTable({"1", "2"}, {"A", "B"}, {token, ""}, false, false, 0, 0);
        };
        publish(revision);
        if (bridge.currentState().value(QStringLiteral("candidateRevision")).toString() != revision)
            return 12;
        bridge.candidateActions(1, revision, [&](const QJsonArray &actions, bool isSupported) {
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
        bridge.triggerCandidateAction(1, 0, revision, [&](bool ok) {
            triggered = ok;
            loop.quit();
        });
        QTimer::singleShot(1000, &loop, &QEventLoop::quit);
        loop.exec();
        if (!triggered)
            return 9;
        bool staleReplyRejected = false;
        bridge.candidateActions(1, revision, [&](const QJsonArray &actions, bool available) {
            staleReplyRejected = !available && actions.isEmpty();
            loop.quit();
        });
        publish(owner + QStringLiteral("/2"));
        QTimer::singleShot(1000, &loop, &QEventLoop::quit);
        loop.exec();
        if (!staleReplyRejected) return 13;
        bool staleActionRejected = false;
        bridge.triggerCandidateAction(1, 0, revision, [&](bool ok) { staleActionRejected = !ok; });
        if (!staleActionRejected) return 14;
        const auto restart = owner + QStringLiteral("/3");
        publish(restart);
        bool lostSupport = false;
        QObject::connect(&bridge, &KosPlatform::KimpanelBridge::stateChanged, &loop,
                         [&](const QJsonObject &state) {
            if (!state.value(QStringLiteral("candidateActionsSupported")).toBool()) lostSupport = true;
        });
        bool oldReplyRejected = false;
        bridge.candidateActions(1, restart, [&](const QJsonArray &actions, bool available) {
            oldReplyRejected = !available && actions.isEmpty();
            loop.quit();
        });
        QTimer::singleShot(1000, &loop, &QEventLoop::quit);
        loop.exec();
        if (!lostSupport || !oldReplyRejected || bridge.candidateActionsSupported()) return 15;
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
        bridge.candidateActions(0, QString(), [&](const QJsonArray &actions, bool isSupported) {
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
