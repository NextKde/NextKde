// Why the firmware holds the performance mode back.
//
// power-profiles-daemon knows two reasons, "lap-detected" and
// "high-operating-temperature". Quickshell calls them "LapDetected" and
// "HighTemperature".
export function describe(reason, tr) {
    if (/^lap-?detected$/i.test(reason))
        return tr("Performance is limited while the computer is on your lap");
    if (/^high-?(operating-?)?temperature$/i.test(reason))
        return tr("Performance is limited because the computer is hot");
    return tr("Performance is limited: %1").replace("%1", () => reason);
}
