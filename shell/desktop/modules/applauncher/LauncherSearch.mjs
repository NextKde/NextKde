// Which apps a query finds in the launcher, best match first.
//
// Plain functions, so CI can check the ranking without a compositor.

const notFound = 8;

// Han and kana can occur inside an unspaced phrase in translated metadata.
function matchesMetadata(text, needle, allowSubstring) {
    if (allowSubstring)
        return text.includes(needle);
    for (let at = text.indexOf(needle); at >= 0; at = text.indexOf(needle, at + 1)) {
        if (at === 0 || /[\s._-]/.test(text[at - 1]))
            return true;
    }
    return false;
}

// What the app is called decides first, then its id, and last what it says
// about itself: "browser" has to find Firefox, but behind GNOME Web Browser.
function searchScore(app, needle, allowSubstring) {
    const name = String(app.name || "").toLowerCase();
    const appId = String(app.id || "").toLowerCase();
    if (name === needle)
        return 0;
    if (name.startsWith(needle))
        return 1;
    // This lets e.g. "code" find "Visual Studio Code" before a loose substring.
    if (name.split(/[\s._-]+/).some(word => word.startsWith(needle)))
        return 2;
    if (appId.startsWith(needle))
        return 3;
    if (name.includes(needle))
        return 4;
    if (appId.includes(needle))
        return 5;

    // Nearly every app has a keyword for any single letter.
    if (!allowSubstring && needle.length === 1)
        return notFound;
    if (matchesMetadata(String(app.genericName || "").toLowerCase(), needle, allowSubstring))
        return 6;
    // Some translations separate the keywords with a full-width semicolon.
    const keywords = String(app.keywords || "").toLowerCase().split(/[;\uff1b]/);
    return keywords.some(keyword => matchesMetadata(keyword, needle, allowSubstring)) ? 7 : notFound;
}

export function search(apps, query) {
    const needle = String(query || "").trim().toLowerCase();
    const allowSubstring = /[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff66-\uff9f]/.test(needle);
    const ranked = [];
    for (let i = 0; i < apps.length; i++) {
        const score = searchScore(apps[i], needle, allowSubstring);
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
