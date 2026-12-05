// LRC timestamps are seconds; a positive offset advances the lyrics.
export function parse(source) {
    const lines = [];
    const text = String(source ?? "");
    const offsetPattern = /\[offset:([+-]?\d+)\]/gi;
    let offset = 0, offsetMatch;
    while ((offsetMatch = offsetPattern.exec(text)))
        offset = Number(offsetMatch[1]) / 1000;
    for (const raw of text.split(/\r?\n/)) {
        let rest = raw.trim();
        const times = [];
        let match;
        while ((match = rest.match(/^\[(\d+):(\d{2})(?:\.(\d{1,3}))?\]/))) {
            if (Number(match[2]) < 60)
                times.push(Number(match[1]) * 60 + Number(match[2])
                    + Number("0." + (match[3] || "0")) - offset);
            rest = rest.slice(match[0].length);
        }
        for (const time of times)
            lines.push({ time, text: rest.trim() });
    }
    return lines.sort((a, b) => a.time - b.time);
}

export function indexAt(lines, position) {
    if (!Number.isFinite(position)) return -1;
    let low = 0, high = lines.length;
    while (low < high) {
        const mid = (low + high) >>> 1;
        if (lines[mid].time <= position) low = mid + 1;
        else high = mid;
    }
    return low - 1;
}

// ── Rich word-timed & scroll math (inspired by SPlayer-Next) ──

function parseFractionMs(frac) {
    if (!frac) return 0;
    if (frac.length === 1) return Number(frac) * 100;
    if (frac.length === 2) return Number(frac) * 10;
    return Number(frac.slice(0, 3));
}

export function parseRich(source) {
    const text = String(source ?? "");
    if (!text.trim()) return { lines: [], wordTimed: false };
    const offsetPattern = /\[offset:([+-]?\d+)\]/gi;
    let offsetMs = 0, offsetMatch;
    while ((offsetMatch = offsetPattern.exec(text)))
        offsetMs = Number(offsetMatch[1]) || 0;

    const lines = [];
    let wordTimed = false;
    const wordTagRe = /<(\d+):(\d{2})(?:[.:](\d{1,3}))?>/g;

    for (const raw of text.split(/\r?\n/)) {
        let rest = raw.trim();
        if (!rest) continue;
        const times = [];
        let match;
        while ((match = rest.match(/^\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]/))) {
            const sec = Number(match[2]);
            if (sec < 60) {
                const ms = Math.max(0, (Number(match[1]) * 60 + sec) * 1000
                    + parseFractionMs(match[3]) - offsetMs);
                times.push(ms);
            }
            rest = rest.slice(match[0].length);
        }
        if (!times.length) continue;
        rest = rest.trim();

        const wordMatches = [];
        wordTagRe.lastIndex = 0;
        let wm;
        while ((wm = wordTagRe.exec(rest)) !== null) {
            wordMatches.push({
                index: wm.index,
                end: wm.index + wm[0].length,
                ms: Math.max(0, (Number(wm[1]) * 60 + Number(wm[2])) * 1000
                    + parseFractionMs(wm[3]) - offsetMs)
            });
        }

        if (wordMatches.length > 0) {
            const words = [];
            let plain = "";
            for (let i = 0; i < wordMatches.length; i++) {
                const cur = wordMatches[i];
                const nextIdx = i + 1 < wordMatches.length ? wordMatches[i + 1].index : rest.length;
                const token = rest.slice(cur.end, nextIdx);
                if (!token) continue;
                words.push({ startMs: cur.ms, endMs: cur.ms, text: token });
                plain += token;
            }
            if (words.length > 1) wordTimed = true;
            for (const startMs of times) {
                lines.push({
                    startMs,
                    endMs: startMs,
                    text: plain.trim(),
                    translation: "",
                    words: words.map(w => ({ startMs: w.startMs, endMs: w.endMs, text: w.text }))
                });
            }
        } else {
            for (const startMs of times) {
                lines.push({ startMs, endMs: startMs, text: rest, translation: "", words: [] });
            }
        }
    }

    lines.sort((a, b) => a.startMs - b.startMs);
    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];
        if (line.endMs <= line.startMs) {
            line.endMs = (i + 1 < lines.length && lines[i + 1].startMs > line.startMs)
                ? lines[i + 1].startMs : line.startMs + 5000;
        }
        for (let w = 0; w < line.words.length; w++) {
            const word = line.words[w];
            if (word.endMs <= word.startMs) {
                word.endMs = (w + 1 < line.words.length && line.words[w + 1].startMs > word.startMs)
                    ? line.words[w + 1].startMs : line.endMs;
            }
        }
    }
    return { lines, wordTimed };
}

export function pickAdvanceOnEndIndex(lines, currentMs) {
    if (!lines || !lines.length || !Number.isFinite(currentMs)) return -1;
    let low = 0, high = lines.length;
    while (low < high) {
        const mid = (low + high) >>> 1;
        if (lines[mid].startMs <= currentMs) low = mid + 1;
        else high = mid;
    }
    return low - 1;
}

export function hasRealWordTiming(line) {
    return Boolean(line && line.words && line.words.length > 1
        && line.words[0].endMs > line.words[0].startMs);
}

export function computeSingingProgress(line, currentMs) {
    if (!line || !Number.isFinite(currentMs)) return 0;
    if (hasRealWordTiming(line)) {
        const words = line.words;
        let totalChars = 0;
        for (let i = 0; i < words.length; i++) totalChars += (words[i].text || "").length;
        if (totalChars === 0) return 0;
        let passed = 0;
        for (let i = 0; i < words.length; i++) {
            const word = words[i];
            const nextStart = i + 1 < words.length ? words[i + 1].startMs : word.endMs;
            if (currentMs < nextStart) {
                const span = nextStart - word.startMs;
                const within = span > 0
                    ? Math.max(0, Math.min(1, (currentMs - word.startMs) / span)) : 1;
                return (passed + within * (word.text || "").length) / totalChars;
            }
            passed += (word.text || "").length;
        }
        return 1;
    }
    const span = Math.max(1, (line.endMs ?? line.startMs + 4000) - line.startMs);
    return Math.max(0, Math.min(1, (currentMs - line.startMs) / span));
}

export function computeLyricScrollOffset(line, currentMs, containerWidth, contentWidth) {
    const distance = contentWidth - containerWidth;
    if (!line || distance <= 1 || containerWidth <= 0) return 0;

    if (hasRealWordTiming(line)) {
        const progress = computeSingingProgress(line, currentMs);
        const singingX = progress * contentWidth;
        const travel = Math.max(0, Math.min(distance, singingX - containerWidth * 0.5));
        return -travel;
    }

    const duration = Math.max(1200, (line.endMs ?? line.startMs + 4000) - line.startMs);
    const endMargin = Math.min(2000, duration * 0.2);
    const motionDuration = Math.max(1, duration - endMargin);
    const progress = Math.max(0, Math.min(1, (currentMs - line.startMs) / motionDuration));
    if (progress <= 0.3) return 0;
    const ratio = (progress - 0.3) / 0.7;
    return -distance * ratio;
}
