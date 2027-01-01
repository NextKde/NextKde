#pragma once

#include <QProcess>

#ifdef Q_OS_LINUX
#include <csignal>
#include <sys/prctl.h>
#include <unistd.h>
#endif

namespace KosPlatform {

// The platform's systemd unit preserves detached application launches when it
// restarts. Only attached platform helpers should die with their parent, even
// when SIGTERM or a crash bypasses QObject destruction.
inline void configureManagedProcess(QProcess &process)
{
#ifdef Q_OS_LINUX
    const pid_t parentPid = ::getpid();
    process.setChildProcessModifier([parentPid] {
        if (::prctl(PR_SET_PDEATHSIG, SIGTERM) != 0 || ::getppid() != parentPid)
            ::_exit(127);
    });
#else
    Q_UNUSED(process);
#endif
}

} // namespace KosPlatform
