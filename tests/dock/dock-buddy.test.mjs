import test from "node:test";
import assert from "node:assert/strict";

import {
    normalizeTimerConfig,
    normalizeTimerState,
    createIdleState,
    startFocus,
    startBreak,
    snooze,
    skipBreak,
    pause,
    resume,
    reset,
    tick,
    remainingSeconds,
    computeRemainingRatio,
    roundProgress,
} from "../../widgets/org.nextkde.dock.eyes/BuddyTimerEngine.mjs";

import {
    BUILTIN_PHRASES,
    cloneDefaultPhraseDoc,
    parsePhraseDocument,
    serializePhraseDocument,
    buildActivePool,
    pickNextPhrase,
    decorateWithPersonality,
} from "../../widgets/org.nextkde.dock.eyes/BuddyPhrases.mjs";

import {
    normalizeLinkConfig,
    isQuietHours,
    createTracker,
    evaluateEvents,
} from "../../widgets/org.nextkde.dock.eyes/BuddyEvents.mjs";

test("TimerEngine: focus -> breakDue -> shortBreak -> nextFocus -> longBreak cycle", () => {
    const cfg = normalizeTimerConfig({
        focusMinutes: 25,
        shortBreakSeconds: 30,
        longBreakInterval: 3,
        longBreakMinutes: 10,
        autoStartBreak: false,
        autoLoopFocus: true,
    });
    const t0 = 1_000_000;
    let st = createIdleState(cfg, 0);
    st = startFocus(cfg, st, t0);
    assert.equal(st.phase, "focus");
    assert.equal(st.completedRounds, 0);
    assert.equal(st.nextBreakIsLong, false);

    // Mid-focus countdown ratio decreases strictly from 1.0 -> 0.5 -> 0.0
    assert.equal(computeRemainingRatio(cfg, st, t0), 1);
    const half = t0 + 12.5 * 60_000;
    assert.ok(Math.abs(computeRemainingRatio(cfg, st, half) - 0.5) < 1e-6);
    assert.equal(remainingSeconds(cfg, st, t0 + 25 * 60_000 - 1000), 1);

    // Expire focus #1 -> breakDue (short)
    let res = tick(cfg, st, t0 + 25 * 60_000);
    assert.deepEqual(res.transitions, ["focusEnded"]);
    st = res.state;
    assert.equal(st.phase, "breakDue");
    assert.equal(st.nextBreakIsLong, false);
    assert.equal(computeRemainingRatio(cfg, st, t0 + 25 * 60_000), 1);

    // Start short break #1 -> finishes -> auto-starts focus #2
    const t1 = t0 + 25 * 60_000 + 5000;
    st = startBreak(cfg, st, t1);
    assert.equal(st.phase, "shortBreak");
    res = tick(cfg, st, t1 + 30_000);
    assert.deepEqual(res.transitions, ["shortBreakFinished", "nextFocusStarted"]);
    st = res.state;
    assert.equal(st.phase, "focus");
    assert.equal(st.completedRounds, 1);
    assert.equal(st.nextBreakIsLong, false);

    // Round #2: skip break -> completedRounds = 2 -> next break IS long
    st = tick(cfg, st, st.endMs).state;
    assert.equal(st.phase, "breakDue");
    st = skipBreak(cfg, st, st.endMs + 1000);
    assert.equal(st.phase, "focus");
    assert.equal(st.completedRounds, 2);
    assert.equal(st.nextBreakIsLong, true);
    assert.equal(roundProgress(cfg, st).currentRound, 3);

    // Round #3: focus ends -> breakDue (long) -> startBreak -> longBreak -> finishes -> rounds reset to 0
    st = tick(cfg, st, st.endMs).state;
    assert.equal(st.phase, "breakDue");
    assert.equal(st.nextBreakIsLong, true);
    st = startBreak(cfg, st, st.endMs + 2000);
    assert.equal(st.phase, "longBreak");
    assert.equal(remainingSeconds(cfg, st, st.endMs - 600_000), 600);
    res = tick(cfg, st, st.endMs);
    assert.deepEqual(res.transitions, ["longBreakFinished", "nextFocusStarted"]);
    assert.equal(res.state.completedRounds, 0);
    assert.equal(res.state.nextBreakIsLong, false);
});

test("TimerEngine: autoStartBreak, snooze, pause/resume, and disabled long break", () => {
    const cfg = normalizeTimerConfig({
        focusMinutes: 10,
        shortBreakSeconds: 15,
        longBreakInterval: 0,
        snoozeMinutes: 3,
        autoStartBreak: true,
        autoLoopFocus: false,
    });
    const t0 = 5_000_000;
    let st = startFocus(cfg, createIdleState(cfg), t0);
    assert.equal(st.nextBreakIsLong, false);

    // Pause halfway
    st = pause(cfg, st, t0 + 300_000);
    assert.equal(st.phase, "paused");
    assert.ok(Math.abs(computeRemainingRatio(cfg, st, t0 + 999_000) - 0.5) < 1e-6);

    // Resume and let focus expire -> autoStartBreak enters shortBreak immediately
    st = resume(cfg, st, t0 + 400_000);
    assert.equal(st.phase, "focus");
    let res = tick(cfg, st, st.endMs);
    assert.deepEqual(res.transitions, ["focusEnded", "shortBreakStarted"]);
    assert.equal(res.state.phase, "shortBreak");

    // Snooze test from breakDue
    const manualCfg = normalizeTimerConfig({ snoozeMinutes: 4, autoStartBreak: false });
    let due = { phase: "breakDue", completedRounds: 0, nextBreakIsLong: false, totalMs: 20_000 };
    let snoozed = snooze(manualCfg, due, t0);
    assert.equal(snoozed.phase, "snoozed");
    assert.equal(remainingSeconds(manualCfg, snoozed, t0), 240);
    res = tick(manualCfg, snoozed, t0 + 240_000);
    assert.deepEqual(res.transitions, ["snoozeEnded"]);
    assert.equal(res.state.phase, "breakDue");

    // Reset returns to idle
    assert.equal(reset(cfg).phase, "idle");

    // Break display mode defaults to center and validates callout vs invalid values
    assert.equal(normalizeTimerConfig({}).breakDisplayMode, "center");
    assert.equal(normalizeTimerConfig({ breakDisplayMode: "callout" }).breakDisplayMode, "callout");
    assert.equal(normalizeTimerConfig({ breakDisplayMode: "invalid" }).breakDisplayMode, "center");

    // Legacy v1 migration check
    const migrated = normalizeTimerState({ legacyPhase: "focus", endMs: t0 + 60_000 }, manualCfg);
    assert.equal(migrated.phase, "focus");
});

test("Phrases: built-in categories, JSON parse validation, shuffle-bag, and personality", () => {
    assert.ok(BUILTIN_PHRASES.length >= 40);
    const bad = parsePhraseDocument("{ not valid json");
    assert.equal(bad.ok, false);
    assert.ok(bad.error.length > 0);

    const arrRoot = parsePhraseDocument("[1,2,3]");
    assert.equal(arrRoot.ok, false);

    const customJson = serializePhraseDocument({
        includeBuiltins: { eyecare: false, health: false, exercise: false, casual: false },
        customPhrases: [
            { id: "c1", category: "exercise", text: "Do 10 squats", scene: ["longBreak"], enabled: true },
            { id: "c2", category: "health", text: "Disabled", scene: ["idle"], enabled: false },
        ],
    });
    const parsed = parsePhraseDocument(customJson);
    assert.equal(parsed.ok, true);
    const pool = buildActivePool(parsed.doc, "zh-CN", "longBreak");
    assert.equal(pool.length, 1);
    assert.equal(pool[0].text, "Do 10 squats");

    // Shuffle-bag visits every item before repeating
    const fullDoc = cloneDefaultPhraseDoc();
    const eyePool = buildActivePool(fullDoc, "zh-CN", "shortBreak", "eyecare");
    let used = [];
    const seen = new Set();
    for (let i = 0; i < eyePool.length; ++i) {
        const pick = pickNextPhrase(eyePool, used, () => 0);
        assert.ok(pick.phrase);
        assert.equal(seen.has(pick.phrase.id), false);
        seen.add(pick.phrase.id);
        used = pick.usedIds;
    }
    assert.equal(seen.size, eyePool.length);

    // Personality flavor
    assert.match(decorateWithPersonality("站起来喝水。", "cat", "health", "zh-CN", true), /喵~$/);
    assert.match(decorateWithPersonality("Look away.", "robot", "eyecare", "en", true), /^\[EYE-CARE\]/);
    assert.equal(decorateWithPersonality("Plain text", "cat", "health", "en", false), "Plain text");
});

test("Events: startup baseline, quiet hours, thermal sustain/cooldown, weather, and PIM", () => {
    const cfg = normalizeLinkConfig({
        system: { tempThresholdC: 80, cpuThresholdPct: 85, cpuSustainSeconds: 15, coolDownTempC: 60 },
        weather: { weatherChangeAlert: true, tempExtremeAlert: true, highTempC: 35, lowTempC: 5, dailyBriefing: false },
        clock: { hourlyChime: true, pimReminders: true, pimLeadMinutes: 10, lateNightAlert: false },
        wellness: { quietHoursEnabled: true, quietStartHour: 23, quietEndHour: 7 },
    });
    assert.equal(isQuietHours(cfg.wellness, 23), true);
    assert.equal(isQuietHours(cfg.wellness, 2), true);
    assert.equal(isQuietHours(cfg.wellness, 8), false);

    let tracker = createTracker();
    const baseNow = 10_000_000;
    const baseSnaps = {
        clock: { hours: 10, minutes: 0, isoDate: "2026-12-05" },
        media: { hasPlayer: false, playing: false },
        weather: { available: true, weatherCode: 1, temperature: 22, temperatureText: "22°", conditionText: "Clear" },
        system: { temperatureMilliC: 45000, cpuUsage: 0.2, memoryUsedBytes: 2, memoryTotalBytes: 10, diskUsedBytes: 2, diskTotalBytes: 10 },
        pim: { available: true, todayEvents: [{ id: "ev-1", title: "Standup", startMs: baseNow + 20 * 60_000 }] },
    };

    // First evaluation only seeds baseline
    let res = evaluateEvents(tracker, baseSnaps, cfg, "zh-CN", baseNow);
    tracker = res.tracker;
    assert.equal(res.events.length, 0);

    // High CPU for 5s -> not sustained yet
    const hotSnaps = Object.assign({}, baseSnaps, {
        system: { temperatureMilliC: 84000, cpuUsage: 0.92, memoryUsedBytes: 2, memoryTotalBytes: 10, diskUsedBytes: 2, diskTotalBytes: 10 },
    });
    res = evaluateEvents(tracker, hotSnaps, cfg, "zh-CN", baseNow + 5000);
    tracker = res.tracker;
    assert.equal(res.events.some(e => e.id === "system-thermal"), false);

    // High CPU sustained >= 15s -> triggers Layer 2 thermal alert
    res = evaluateEvents(tracker, hotSnaps, cfg, "zh-CN", baseNow + 21_000);
    tracker = res.tracker;
    const thermalEv = res.events.find(e => e.id === "system-thermal");
    assert.ok(thermalEv);
    assert.equal(thermalEv.layer, 2);

    // Cooldown back to 52°C sustained 10s -> triggers cool down report
    res = evaluateEvents(tracker, baseSnaps, cfg, "zh-CN", baseNow + 25_000);
    tracker = res.tracker;
    res = evaluateEvents(tracker, baseSnaps, cfg, "zh-CN", baseNow + 36_000);
    tracker = res.tracker;
    assert.ok(res.events.some(e => e.id === "system-cooldown"));

    // Weather dry -> rain transition & PIM event within lead window
    const rainAndPimSnaps = Object.assign({}, baseSnaps, {
        weather: { available: true, weatherCode: 61, temperature: 18, temperatureText: "18°", conditionText: "Light Rain" },
    });
    const tPim = baseNow + 12 * 60_000;
    res = evaluateEvents(tracker, rainAndPimSnaps, cfg, "zh-CN", tPim);
    tracker = res.tracker;
    assert.ok(res.events.some(e => e.id === "weather-precip" && e.actions[0].id === "open-weather"));
    assert.ok(res.events.some(e => e.id === "pim-upcoming" && e.actions[0].id === "open-calendar"));

    // Same PIM event does not fire twice
    res = evaluateEvents(tracker, rainAndPimSnaps, cfg, "zh-CN", tPim + 30_000);
    assert.equal(res.events.some(e => e.id === "pim-upcoming"), false);
});
