// Titles can change while a window is open. Selection and usage follow its
// handle, and two files with the same basename remain independent.
export function keyOf(item) {
    if (!item)
        return "";
    if (item.kind === "file")
        return "file:" + item.path;
    if (item.kind === "window")
        return "window:" + item.windowId;
    return "app:" + (item.desktopId || item.title);
}

// Follow AppLauncherWindow.searchScore's name / word / desktop ID priorities.
// The hundreds align with the platform's prefix, word and substring tiers.
function nameScore(text, term, bonus) {
    let at = text.indexOf(term);
    if (at === -1)
        return 0;
    if (at === 0)
        return 700 + bonus;
    while (at !== -1) {
        if (/[\s._:/()—-]/.test(text[at - 1]))
            return 600 + bonus;
        at = text.indexOf(term, at + 1);
    }
    return 500 + bonus;
}

function localScore(item, query, words) {
    const title = (item.title || "").toLowerCase();
    const owner = item.kind === "window" ? (item.subtitle || "").toLowerCase() : "";
    const id = (item.desktopId || "").toLowerCase();
    const stem = id.replace(/\.desktop$/, "");
    if (title === query)
        return item.kind === "window" ? 1008 : 1004;
    if (owner === query)
        return 1000;
    if (id === query || stem === query)
        return 830;

    function match(term) {
        // Don't let the common .desktop suffix match every application.
        const target = term.includes(".") ? id : stem;
        return Math.max(nameScore(title, term, 60), nameScore(owner, term, 35),
            target.startsWith(term) ? 580 : target.includes(term) ? 430 : 0);
    }
    const phrase = match(query);
    if (phrase || words.length < 2)
        return phrase;

    // All words must match, possibly across different fields. Prefer the
    // same words in their original order when contiguous.
    let score = Infinity;
    for (const word of words) {
        score = Math.min(score, match(word));
        if (!score)
            return 0;
    }
    return score - 10;
}

function ordered(items, usage) {
    if (items.length < 2)
        return items;
    const rows = items.map((item, index) => {
        const choice = usage?.[keyOf(item)];
        // Even a frequently selected substring stays below a word match.
        const bonus = choice ? Math.min(18, 6 + 3 * choice.count) : 0;
        return { item, index, score: item.score + bonus, last: choice?.last || 0 };
    });
    rows.sort((a, b) => b.score - a.score || b.last - a.last
        || (b.item.lastActive || 0) - (a.item.lastActive || 0) || a.index - b.index);
    return rows.map(row => row.item);
}

export function rankLocal(windows, apps, query, usage) {
    const needle = query.trim().toLowerCase();
    if (!needle) {
        // Browsing preserves the launcher layout and the current window MRU.
        const recent = windows.map((item, index) => ({ item, index }));
        recent.sort((a, b) => (b.item.lastActive || 0) - (a.item.lastActive || 0)
            || a.index - b.index);
        return recent.map(row => row.item).concat(apps);
    }
    const words = needle.split(/\s+/);
    const matches = [];
    for (const item of windows.concat(apps)) {
        const score = localScore(item, needle, words);
        if (score)
            matches.push(Object.assign({}, item, { score }));
    }
    return ordered(matches, usage);
}

export function merge(local, files, usage) {
    // Preserve base scores on each result so asynchronous refreshes cannot
    // accumulate usage bonuses. Equal files retain the platform's order.
    return files.length ? ordered(local.concat(files), usage) : local;
}
