// Menu entries of games installed through Steam.
//
// Steam gives the window of a Proton game the class "steam_app_<number>", while
// the entry it writes to the application menu is named after the game
// ("Hades.desktop") and has no StartupWMClass. The number in its command is the
// only thing the two have in common:
//
//   Exec=steam steam://rungameid/1145360
//
// Without this, the fuzzy lookup finds "steam" in "steam_app_1145360" and the
// game becomes one more window of the Steam client.

// The number of the game a window belongs to, or "" for any other window.
export function steamAppId(windowClass) {
    const match = /^steam_app_(\d+)$/i.exec(String(windowClass ?? "").trim());
    return match ? match[1] : "";
}

// The entry that starts this game, or null. `entries` is a V4Sequence inside the
// shell, so only its length and indices are used (see ProcessIdentity.mjs).
export function steamGameEntry(entries, windowClass) {
    const id = steamAppId(windowClass);
    if (!id)
        return null;
    const count = entries?.length ?? 0;
    for (let i = 0; i < count; i++) {
        const command = entries[i]?.command;
        for (let j = 0; j < (command?.length ?? 0); j++) {
            const link = /^steam:\/\/(?:rungameid|run|launch)\/(\d+)/i.exec(String(command[j]));
            if (link && link[1] === id)
                return entries[i];
        }
    }
    return null;
}
