import test from "node:test";
import assert from "node:assert/strict";
import {
    parse,
    indexAt,
    parseRich,
    pickAdvanceOnEndIndex,
    computeSingingProgress,
    computeLyricScrollOffset,
} from "./TimedLyrics.mjs";

test("legacy parse and indexAt stay compatible", () => {
    const lines = parse("[00:01]first\n[00:03]\n[00:05]last");
    assert.equal(lines.length, 3);
    assert.equal(indexAt(lines, 0.5), -1);
    assert.equal(indexAt(lines, 1.5), 0);
    assert.equal(indexAt(lines, 3.0), 1);
    assert.equal(indexAt(lines, 8.0), 2);
});

test("parseRich parses enhanced word-timed LRC and offset", () => {
    const { lines, wordTimed } = parseRich(
        "[offset:200]\n[00:01.00]<00:01.00>A<00:01.50>B\n[00:03.00]Next"
    );
    assert.equal(wordTimed, true);
    assert.equal(lines.length, 2);
    assert.equal(lines[0].startMs, 800);
    assert.equal(lines[0].text, "AB");
    assert.equal(lines[0].words.length, 2);
    assert.equal(lines[0].words[0].startMs, 800);
    assert.equal(lines[0].words[1].startMs, 1300);
    assert.equal(pickAdvanceOnEndIndex(lines, 799), -1);
    assert.equal(pickAdvanceOnEndIndex(lines, 800), 0);
    assert.equal(pickAdvanceOnEndIndex(lines, 2800), 1);
});

test("computeSingingProgress interpolates word-timed and line-timed lines", () => {
    const wordLine = {
        startMs: 1000,
        endMs: 3000,
        text: "ABCD",
        words: [
            { startMs: 1000, endMs: 2000, text: "AB" },
            { startMs: 2000, endMs: 3000, text: "CD" },
        ],
    };
    assert.equal(computeSingingProgress(wordLine, 1000), 0);
    assert.ok(Math.abs(computeSingingProgress(wordLine, 1500) - 0.25) < 0.01);
    assert.ok(Math.abs(computeSingingProgress(wordLine, 2500) - 0.75) < 0.01);
    assert.equal(computeSingingProgress(wordLine, 3500), 1);
});

test("computeLyricScrollOffset holds initial 30% then scrolls smoothly to end", () => {
    const line = { startMs: 0, endMs: 10000, text: "Long lyric line", words: [] };
    assert.equal(computeLyricScrollOffset(line, 1000, 200, 400), 0);
    const mid = computeLyricScrollOffset(line, 5200, 200, 400);
    assert.ok(mid < 0 && mid > -200, `expected mid scroll between -200 and 0, got ${mid}`);
    assert.equal(computeLyricScrollOffset(line, 9500, 200, 400), -200);
    assert.equal(computeLyricScrollOffset(line, 5000, 300, 200), 0);
});
