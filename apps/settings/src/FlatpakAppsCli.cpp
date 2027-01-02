#include "FlatpakAppsClient.h"
#ifdef KOS_FLATPAK_NATIVE_HELPERS
#include "FlatpakCompatibility.h"
#include "FlatpakTransactionProcess.h"
#endif
#include "IndependentAppRegistry.h"
#include "NativeBundle.h"

#include <QDir>
#include <QGuiApplication>
#include <QJsonArray>
#include <QPluginLoader>
#include <QImageReader>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QScopedPointer>

#include <QCoreApplication>
#include <QCommandLineParser>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>
#include <cstdio>
#include <csignal>

namespace {
volatile std::sig_atomic_t interrupted = 0;
void interrupt(int) { interrupted = 1; }

void printState(const QString& appId, const QString& action, const QVariantMap& state,
    const QString& code = {}, const QString& message = {})
{
    const QJsonObject result{{"schemaVersion", 1}, {"appId", appId}, {"action", action},
        {"code", code}, {"message", message}, {"success", code.isEmpty()}, {"testMode", AppCatalog::testMode()},
        {"state", QJsonObject::fromVariantMap(state)}};
    std::puts(QJsonDocument(result).toJson(QJsonDocument::Compact).constData());
}
// Check the host's actual desktop plugin without connecting the isolated
// probe to the user's display. The caller passes only a fixed session kind.
bool desktopPlugin()
{
    const auto session = qgetenv("KOS_NATIVE_SESSION");
    for (const auto &path : QCoreApplication::libraryPaths()) {
        if (path == QCoreApplication::applicationDirPath()) continue;
        const QDir dir(path + "/platforms");
        for (const auto &name : dir.entryList({"libqxcb.so", "libqwayland*.so"}, QDir::Files)) {
            QPluginLoader loader(dir.absoluteFilePath(name));
            loader.setLoadHints(QLibrary::ResolveAllSymbolsHint | QLibrary::PreventUnloadHint);
            const auto keys = loader.metaData().value("MetaData").toObject().value("Keys").toArray();
            const bool match = (session != "wayland" && keys.contains(QStringLiteral("xcb")))
                || (session != "x11" && keys.contains(QStringLiteral("wayland")));
            if (match && loader.load()) return true;
        }
    }
    return false;
}
// This probe is part of the trusted Settings distribution. Its source and
// imports are fixed here, never taken from the catalog or the application.
int probeQt(int argc, char **argv)
{
    QGuiApplication application(argc, argv);
    QQmlEngine engine;
    QQmlComponent probe(&engine);
    probe.setData(R"(
        import QtCore
        import QtQml
        import QtQml.Models
        import QtQml.WorkerScript
        import QtQuick
        import QtQuick.Controls
        import QtQuick.Controls.Basic as Basic
        import QtQuick.Dialogs
        import QtQuick.Layouts
        import QtQuick.Effects
        import QtQuick.Shapes
        import QtQuick.Templates as Templates
        import QtQuick.Window
        import Qt5Compat.GraphicalEffects as Compat
        import Qt.labs.folderlistmodel
        Basic.Button {}
    )", QUrl("qrc:/NativeRuntime.qml"));
    if (!probe.isReady()) {
        std::fputs(probe.errorString().toUtf8().constData(), stderr);
        return 2;
    }
    const QScopedPointer<QObject> object(probe.create());
    const auto images = QImageReader::supportedImageFormats();
    if (!object) return 2;
    if (!images.contains("svg") || !images.contains("png")) {
        std::fputs("Missing Qt SVG or PNG image handler.\n", stderr);
        return 2;
    }
    if (!desktopPlugin()) {
        std::fputs("Missing Qt desktop platform plugin.\n", stderr);
        return 2;
    }
    std::puts("nextkde-native-qt-ok");
    return 0;
}

int nativeAction(const QVariantMap &entry, const QString &action, const QCommandLineParser &parser)
{
    const auto id = entry.value("appId").toString();
    const auto cancelled = [] { return interrupted != 0; };
    std::signal(SIGINT, interrupt);
    std::signal(SIGTERM, interrupt);
    QVariantMap result;
    if (action == "check-update") {
        const auto error = AppCatalog::refreshCatalog(cancelled, false, {}).appError;
        if (!error.isEmpty()) result = {{"code",cancelled() ? "CANCELLED" : "CATALOG_ERROR"},{"message",error}};
    } else if (action == "open" || (action != "status" && parser.isSet("yes"))) {
        result = NativeBundle::execute(id, action, parser.value("plan-id"), cancelled);
    } else if (action != "status") {
        result = NativeBundle::prepare(id, action);
        const auto plan = result.value("plan").toMap();
        if (!plan.isEmpty()) {
            std::puts(QJsonDocument::fromVariant(plan).toJson(QJsonDocument::Compact).constData());
            result["code"] = "CONFIRMATION_REQUIRED";
            result["message"] = action == "uninstall"
                ? "Only this market-managed native copy will be removed. Review the plan and use --plan-id PLAN_ID --yes."
                : "Native apps run with your user privileges outside Flatpak. Dependencies are not installed. Review the plan and use --plan-id PLAN_ID --yes.";
        }
    }
    const auto current = NativeBundle::find(id);
    const auto state = NativeBundle::inventory(current.isEmpty() ? entry : current);
    if (result.isEmpty() && (action == "status" || action == "check-update")
        && (!state.value("known").toBool() || action == "check-update")) result = state;
    const auto code = result.value("code").toString();
    printState(id, action, state, code, result.value("message").toString());
    return code.isEmpty() ? 0 : code == "CANCELLED" ? 130 : 2;
}
}

int main(int argc, char** argv)
{
#ifdef KOS_FLATPAK_NATIVE_HELPERS
    if (argc == 2 && QByteArray(argv[1]) == "--flatpak-transaction-helper")
        return FlatpakTransactionProcess::helperMain();
    if (argc == 2 && QByteArray(argv[1]) == "--probe-flatpak-bundle-cleanup")
        return FlatpakCompatibility::probeBundleCleanup();
#endif
    if (argc == 2 && QByteArray(argv[1]) == "--probe-native-qt-runtime") return probeQt(argc, argv);
    QCoreApplication application(argc, argv);
    QCoreApplication::setApplicationName("kos-apps");
    QCommandLineParser parser;
    parser.setApplicationDescription("Manage catalogued user Flatpaks and native bundles. Native dependencies must already be installed. Normal uninstall preserves personal data.");
    parser.addHelpOption();
    parser.addOption({"app", "Application ID or unique key from the trusted catalog", "app"});
    parser.addOption({"backend", "Select flatpak or native-bundle when formats coexist", "format"});
    parser.addOption({"yes", "Confirm a previously displayed plan without a terminal prompt"});
    parser.addOption({"plan-id", "Opaque plan ID returned by a prior plan operation", "plan-id"});
    parser.addPositionalArgument("action", "status, check-update, install, update, uninstall or open (native)");
    parser.process(application);
    const auto actions = parser.positionalArguments();
    const QStringList supported{"status", "check-update", "install", "update", "uninstall", "open"};
    const auto requested = parser.value("app");
    const auto format = parser.value("backend");
    if (requested.isEmpty() || actions.size() != 1 || !supported.contains(actions.first())
        || (!format.isEmpty() && format != "flatpak" && format != "native-bundle")) parser.showHelp(2);
    const auto action = actions.first();
    const auto entry = IndependentAppRegistry::find(requested);
    if (format == "native-bundle" || (format.isEmpty() && !entry)) {
        const auto native = NativeBundle::find(requested);
        if (NativeBundle::handles(native)) return nativeAction(native, action, parser);
        parser.showHelp(2);
    }
    if (!entry || action == "open") parser.showHelp(2);
    const QString appId = entry->appId;
    if (action == "install" && entry->repository == "NextKde/kos-apps")
        std::fputs("This is a separate application: old program/data is not adopted or imported. Existing data for the new ID is kept. Legacy cleanup is a separate explicit operation.\n", stderr);

    FlatpakAppsClient backend;
    bool started = false;
    bool mutationStarted = false;
    bool done = false;
    const auto finish = [&](const QString& code, const QString& message) {
        if (done) return;
        done = true;
        printState(appId, action, backend.state(appId), code, message);
        application.exit(code.isEmpty() ? 0 : code == "CANCELLED" ? 130 : 2);
    };
    QObject::connect(&backend, &FlatpakAppsClient::operationFinished, &application,
        [&](const QString& completedId, const QString& code, const QString& message) {
            if (completedId != appId) return;
            if ((action == "install" || action == "update") && code.isEmpty()) {
                if (mutationStarted) { finish(code, message); return; }
                if (parser.isSet("yes")) return;
                const auto plan = backend.plan(appId);
                if (plan.isEmpty()) {
                    finish("PLAN_REQUIRED", "No dependency plan was returned; prepare a fresh plan.");
                    return;
                }
                std::fputs(QJsonDocument(QJsonObject::fromVariantMap(plan)).toJson(QJsonDocument::Compact).constData(), stdout);
                std::fputc('\n', stdout);
                finish("CONFIRMATION_REQUIRED", "Review the plan and rerun with --plan-id PLAN_ID --yes.");
                return;
            }
            finish(code, message);
        });
    QObject::connect(&backend, &FlatpakAppsClient::changed, &application, [&] {
        if (done || backend.querying()) return;
        if (interrupted) { backend.cancel(); return; }
        const auto state = backend.state(appId);
        if (!state.value("known").toBool()) {
            if (!state.value("querying").toBool()) finish("RESULT_UNKNOWN", state.value("error").toString());
            return;
        }
        if (action == "status") { finish({}, {}); return; }
        if (action == "check-update") {
            if (!started) {
                started = true;
                if (!backend.checkUpdates(appId)) finish("FLATPAK_UNAVAILABLE", "The application state is unknown or conflicts with another installation.");
            }
            return;
        }
        if (action == "uninstall") {
            if (!started) {
                started = true;
                if (!parser.isSet("yes")) { finish("CONFIRMATION_REQUIRED", "Use --yes to confirm uninstall; personal data is kept."); return; }
                if (!backend.uninstall(appId)) finish("FLATPAK_UNAVAILABLE", "No matching user Flatpak is installed.");
            }
            return;
        }
        const bool installing = action == "install";
        if (started) return;
        if (parser.isSet("yes")) {
            if (parser.value("plan-id").isEmpty()) {
                finish("PLAN_REQUIRED", "A plan must be prepared first; use --plan-id PLAN_ID --yes.");
                return;
            }
            started = true;
            mutationStarted = true;
            if (!backend.confirmPlan(appId, parser.value("plan-id")))
                finish("PLAN_CHANGED", "The requested plan is no longer available; prepare a fresh plan.");
            return;
        }
        if (parser.isSet("plan-id")) {
            finish("PLAN_REQUIRED", "Use --yes together with --plan-id PLAN_ID to confirm a plan.");
            return;
        }
        started = true;
        if (!backend.preparePlan(appId, installing))
            finish("FLATPAK_UNAVAILABLE", "Unable to prepare a dependency plan without downloading payloads.");
    });
    std::signal(SIGINT, interrupt);
    std::signal(SIGTERM, interrupt);
    QTimer signalTimer;
    signalTimer.setInterval(100);
    QObject::connect(&signalTimer, &QTimer::timeout, &application, [&] {
        if (interrupted) backend.cancel();
    });
    signalTimer.start();
    QTimer::singleShot(0, &backend, &FlatpakAppsClient::refresh);
    return application.exec();
}
