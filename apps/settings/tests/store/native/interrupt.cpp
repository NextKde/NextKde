#include "NativeInstall.h"
#include <QCoreApplication>
#include <QDir>
#include <QLockFile>
#include <unistd.h>

// Uses only public checkpoints. Simulate an abrupt process exit in this
// disposable child after the new version is durable but before the switch.
int main(int argc, char **argv)
{
    QCoreApplication tool(argc, argv);
    const auto args = tool.arguments();
    if (args.size() != 5 || args[2] != "org.example.NativeSample") return 1;
    const NativeBundle::Installation app(args[2]);
    const auto action = args[1];
    if (action == "initial-crash") {
        NativeBundle::execute(app.id, "install", args[3], [&] {
            if (QFileInfo(app.desktop).isSymLink() && !QFileInfo::exists(app.root)) _exit(94);
            return false;
        });
        return 7;
    }
    if (action == "space") {
        try { app.ensureSpace(qint64(1) << 60); }
        catch (const NativeBundle::Failure &e) { return e.code == "NATIVE_SPACE" ? 0 : 2; }
        return 3;
    }
    if (action == "busy") {
        QLockFile blocker(app.lockPath());
        if (!blocker.tryLock(0)) return 4;
        return NativeBundle::execute(app.id, "update", args[3]).value("code") == "BUSY" ? 0 : 5;
    }
    const auto result = NativeBundle::execute(app.id, "update", args[3], [&] {
        const QString relative = "/versions/" + args[4];
        if (!QFileInfo::exists(app.root + relative)) return false;
        const QDir parent(app.parent);
        for (const auto &name : parent.entryList({".staging-*"}, QDir::Hidden | QDir::Dirs | QDir::NoSymLinks)) {
            const auto staged = parent.filePath(name + "/app");
            if (QFileInfo(staged + "/current").isSymLink()) {
                if (action == "crash") _exit(95);
                return true;
            }
        }
        return false;
    });
    return result.value("code") == "CANCELLED" ? 0 : 6;
}
