#pragma once

#include <QFile>
#include <QString>

#include <cerrno>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

// The update and AI service agents hold agent.lock in their state directory
// for as long as they live. A status file that still reports work without that
// lock was left behind by an agent that was killed: out of memory during a
// build, a shutdown, a crash.
//
// Read the status again after this returns false: the agent writes its result
// before it lets go of the lock.
inline bool agentHoldsLock(const QString &stateDirectory)
{
    const QByteArray path = QFile::encodeName(stateDirectory + QStringLiteral("/agent.lock"));
    const int lock = ::open(path.constData(), O_RDONLY | O_CLOEXEC);
    if (lock < 0)
        return errno != ENOENT; // Unknown: leave it to the time limit.
    const bool held = ::flock(lock, LOCK_SH | LOCK_NB) != 0;
    ::close(lock);
    return held;
}
