// Which apps a query finds in the launcher, best match first.
//
// Plain functions, so CI can check the ranking without a compositor.

const notFound = 8;

// Whether the needle is found at the start of a word. Chinese and Japanese are
// written without spaces, so there any position counts.
function startsWord(text, needle) {
    if (/[^\x00-\x7f]/.test(needle))
        return text.includes(needle);
    for (let at = text.indexOf(needle); at >= 0; at = text.indexOf(needle, at + 1)) {
        if (at === 0 || /[\s._-]/.test(text[at - 1]))
            return true;
    }
    return false;
}

// What the app is called decides first, then its id, and last what it says
// about itself: "browser" has to find Firefox, but behind GNOME Web Browser.
function searchScore(app, needle) {
    const name = String(app.name || "").toLowerCase();
    const appId = String(app.id || "").toLowerCase();
    if (name === needle)
        return 0;
    if (name.startsWith(needle))
        return 1;
    // This lets e.g. "code" find "Visual Studio Code" before a loose substring.
    if (startsWord(name, needle))
        return 2;
    if (appId.startsWith(needle))
        return 3;
    if (name.includes(needle))
        return 4;
    if (appId.includes(needle))
        return 5;

    // Nearly every app has a keyword for any single letter.
    if (/^[\x00-\x7f]$/.test(needle))
        return notFound;
    if (startsWord(String(app.genericName || "").toLowerCase(), needle))
        return 6;
    // Some translations separate the keywords with a full-width semicolon.
    const keywords = String(app.keywords || "").toLowerCase().split(/[;\uff1b]/);
    return keywords.some(keyword => startsWord(keyword, needle)) ? 7 : notFound;
}

export function search(apps, query) {
    const needle = String(query || "").trim().toLowerCase();
    const ranked = [];
    for (let i = 0; i < apps.length; i++) {
        const score = searchScore(apps[i], needle);
        if (score < notFound)
            ranked.push({ app: apps[i], score: score, originalIndex: i });
    }
    // Preserve the user's existing order whenever two results are equally
    // relevant. Search ranking is therefore ephemeral presentation, not a
    // hidden rewrite of the launcher layout.
    ranked.sort((left, right) => left.score - right.score
        || left.originalIndex - right.originalIndex);
    return ranked.map(result => result.app);
}
