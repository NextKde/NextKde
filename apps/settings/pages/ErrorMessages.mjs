// Backends report errors as English source strings. I18n.tr() finds the fixed
// ones, but not those that carry a path, a version or another program's output.
// Each template below stands for one of them, with the variable parts as %1, %2.
const recordHint = " Run ./tools/kosctl install once from the checkout so it records the path."

export const templates = [
    // UpdateController.cpp
    "The recorded source checkout (%1) is gone. Run ./tools/kosctl install from a valid checkout.",
    // tools/update/kos-update-agent.py
    "Recorded source checkout does not exist: %1." + recordHint,
    "Not a Git checkout: %1." + recordHint,
    "Source path is not the root of a Git checkout: %1." + recordHint,
    "No network access to %1. Check the connection and try again.",
    "Cannot check for updates: %1",
    "Update check failed: %1",
    "Cannot run %1: %2",
    "kosctl install timed out after %1s. %2",
    "kosctl install failed (exit %1). %2",
    "Cannot select %1: %2",
    "Selecting the %1 channel failed: %2",
    "The source checkout is now %1, but the installed copy still runs the previous build. Rerun the update, or run ./tools/kosctl install from the checkout. See the log for details.",
    // WindowSettings.cpp
    "The configuration file is corrupted; original left untouched: %1",
    "Could not synchronize GTK window controls: %1",
    // FontSettings.cpp
    "Could not load KDE font settings: %1",
    "Could not initialize KDE font settings: %1",
]

// The values of %1, %2 … in text, or null when it is another message.
export function valuesOf(template, text) {
    const pattern = template.split(/%[1-9]/).map(part => part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
        .join("([^]*?)")
    const match = new RegExp("^" + pattern + "$").exec(text)
    return match ? match.slice(1) : null
}

export function errorMessage(i18n, message) {
    const text = String(message || "").trim()
    if (!text || i18n.tr(text) !== text)
        return i18n.tr(text)
    for (const template of templates) {
        const values = valuesOf(template, text)
        if (values)
            // A value can be a message itself, such as what to do next. All
            // are filled in at once, so a % in a path stays what it is.
            return i18n.tr(template).replace(/%([1-9])/g,
                (_, number) => errorMessage(i18n, values[number - 1]))
    }
    return text
}
