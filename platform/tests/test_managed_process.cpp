#include "../src/ManagedProcess.h"

#include <QCoreApplication>
#include <QProcess>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    if (argc == 2) {
        int signal = 0;
        if (::prctl(PR_GET_PDEATHSIG, &signal) != 0)
            return 1;
        return signal == (app.arguments().at(1) == QStringLiteral("watcher") ? SIGTERM : 0)
            ? 0 : 2;
    }

    // Check the actual setting after exec, without stopping any session process.
    for (bool managed : {false, true}) {
        QProcess child;
        if (managed)
            KosPlatform::configureManagedProcess(child);
        child.start(app.applicationFilePath(),
                    {managed ? QStringLiteral("watcher") : QStringLiteral("ordinary")});
        if (!child.waitForFinished(3000) || child.exitStatus() != QProcess::NormalExit
            || child.exitCode() != 0)
            return managed ? 3 : 4;
    }
    return 0;
}
