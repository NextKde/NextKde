#pragma once

#include <QString>
#include <QStringList>

namespace KosPlatform {

// Before registering KOS shortcuts, release overlapping keys from KWin
// actions while retaining their other keys. Actions whose default keys
// overlap are also re-presented to recover lost activation state.
// Only the matching Show Desktop action may give up its last key. Return
// that key on rebind/uninstall unless the user edited KWin's bindings.
//
// Returns descriptions of repairs confirmed by KGlobalAccel's reply.
// Failures are reported through error; callers can still apply KOS shortcuts.
QStringList repairKWinKeyConflicts(const QStringList &combos,
                                   QString *error = nullptr,
                                   const QString &desktopCombo = {});

} // namespace KosPlatform
