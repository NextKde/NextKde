import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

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

import {
    PERSONA_LINES,
    cloneDefaultChatterDoc,
    parseChatterDocument,
    serializeChatterDocument,
    createState as createChatterState,
    pickPetDialogue,
} from "../../widgets/org.nextkde.dock.eyes/BuddyChatter.mjs";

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

    // Snooze directly from an auto-started shortBreak preserves round progress and re-enters shortBreak on expiry
    const autoSnoozed = snooze(cfg, res.state, res.state.endMs - 5000);
    assert.equal(autoSnoozed.phase, "snoozed");
    assert.equal(autoSnoozed.completedRounds, res.state.completedRounds);
    assert.equal(autoSnoozed.nextBreakIsLong, res.state.nextBreakIsLong);
    const afterSnooze = tick(cfg, autoSnoozed, autoSnoozed.endMs);
    assert.deepEqual(afterSnooze.transitions, ["snoozeEnded", "shortBreakStarted"]);
    assert.equal(afterSnooze.state.phase, "shortBreak");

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

    // autoStartBreak defaults to true and respects explicit false
    assert.equal(normalizeTimerConfig({}).autoStartBreak, true);
    assert.equal(normalizeTimerConfig({ autoStartBreak: false }).autoStartBreak, false);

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

test("Events: real PimWidgetService ISO start/time/allDay schemas & exposed linkConfig keys", () => {
    const cfg = normalizeLinkConfig({
        clock: { pimReminders: true, pimLeadMinutes: 10, lateNightHour: 22 },
        music: { showLyricsInSlot: false },
        weather: { dailyBriefing: false },
        system: { cpuSustainSeconds: 9, coolDownTempC: 55 },
    });
    assert.equal(cfg.clock.lateNightHour, 22);
    assert.equal(cfg.music.showLyricsInSlot, false);
    assert.equal(cfg.weather.dailyBriefing, false);
    assert.equal(cfg.system.cpuSustainSeconds, 9);
    assert.equal(cfg.system.coolDownTempC, 55);

    const tNow = new Date(2026, 11, 5, 10, 10, 0, 0).getTime();
    let tracker = createTracker();
    const baseSnaps = {
        clock: { hours: 10, minutes: 10, isoDate: "2026-12-05" },
        media: { hasPlayer: false, playing: false },
        weather: { available: false },
        system: { temperatureMilliC: 45000, cpuUsage: 0.2 },
        pim: { available: true, todayEvents: [] },
    };
    tracker = evaluateEvents(tracker, baseSnaps, cfg, "zh-CN", tNow).tracker;

    const realSnaps = Object.assign({}, baseSnaps, {
        pim: {
            available: true,
            todayEvents: [
                { id: "ev-allday", title: "Holiday", start: "2026-12-05", allDay: true },
                { id: "ev-iso", title: "Design Review", start: "2026-12-05T10:18:00", time: "10:18", allDay: false },
                { id: "ev-time", title: "Standup", time: "10:15", allDay: false },
            ],
        },
    });
    const res = evaluateEvents(tracker, realSnaps, cfg, "zh-CN", tNow);
    const pimEvents = res.events.filter(e => e.id === "pim-upcoming");
    assert.equal(pimEvents.length, 2);
    assert.ok(pimEvents.some(e => e.message.includes("Design Review") && e.message.includes("8 分钟")));
    assert.ok(pimEvents.some(e => e.message.includes("Standup") && e.message.includes("5 分钟")));
    assert.equal(pimEvents.some(e => e.message.includes("Holiday")), false);
});

test("Chatter: independent pet dialogue JSON, persona isolation, combos, magic time & easter eggs", () => {
    const bad = parseChatterDocument("[]");
    assert.equal(bad.ok, false);

    const serialized = serializeChatterDocument({
        enablePersonaLines: false,
        enableContextLines: false,
        enableEasterEggs: false,
        customLines: [
            { id: "c-cat", skin: "cat", text: "给我小鱼干！", enabled: true },
            { id: "c-bot", skin: "robot", text: "Beep boop", enabled: true },
        ],
    });
    const parsed = parseChatterDocument(serialized);
    assert.equal(parsed.ok, true);
    const customPick = pickPetDialogue(parsed.doc, { skin: "cat", lang: "zh-CN", trigger: "doubleClick" }, createChatterState(), () => 0);
    assert.equal(customPick.text, "给我小鱼干！");
    assert.equal(customPick.isEasterEgg, false);

    // Persona pools exist for all 4 skins and are distinct from health phrases
    for (const skin of ["cat", "robot", "glasses", "ghost"]) {
        assert.ok(PERSONA_LINES[skin].length >= 10);
    }

    // Combo escalation at 3, 5, 7 clicks
    const defaultDoc = cloneDefaultChatterDoc();
    let st = createChatterState();
    const baseT = 1_000_000;
    for (let i = 1; i <= 7; ++i) {
        const res = pickPetDialogue(defaultDoc, {
            skin: "cat",
            lang: "zh-CN",
            hour: 15,
            minute: 10,
            month: 5,
            day: 6,
            weekday: 3,
            trigger: "doubleClick",
            nowMs: baseT + i * 1000,
        }, st, () => 0.99);
        st = res.state;
        if (i === 3 || i === 5 || i === 7)
            assert.equal(res.isEasterEgg, true);
        else
            assert.equal(res.isEasterEgg, false);
    }
    assert.equal(st.comboCount, 0);

    // Right-zone single clicks (idleClick) also advance combo easter eggs
    let idleSt = createChatterState();
    for (let i = 1; i <= 3; ++i) {
        const res = pickPetDialogue(defaultDoc, {
            skin: "cat",
            lang: "zh-CN",
            hour: 15,
            minute: 10,
            month: 5,
            day: 6,
            weekday: 3,
            trigger: "idleClick",
            nowMs: baseT + i * 1000,
        }, idleSt, () => 0.99);
        idleSt = res.state;
        assert.equal(res.isEasterEgg, i === 3);
    }

    // Magic clock time 10:24 triggers once per minute
    const magic1 = pickPetDialogue(defaultDoc, {
        skin: "robot",
        lang: "zh-CN",
        hour: 10,
        minute: 24,
        month: 5,
        day: 6,
        trigger: "idleClick",
        nowMs: baseT,
    }, createChatterState(), () => 0.99);
    assert.equal(magic1.isEasterEgg, true);
    assert.match(magic1.text, /10:24/);

    // petAfterGrumpy & dizzy easter eggs
    const grumpyPet = pickPetDialogue(defaultDoc, { skin: "cat", lang: "zh-CN", trigger: "petAfterGrumpy" }, createChatterState(), () => 0);
    assert.equal(grumpyPet.isEasterEgg, true);
    const dizzyEgg = pickPetDialogue(defaultDoc, { skin: "ghost", lang: "zh-CN", trigger: "dizzy" }, createChatterState(), () => 0);
    assert.equal(dizzyEgg.isEasterEgg, true);

    // Normal pet, grumpy, feed (all 4 skins), and middle-click SSR egg triggers
    const petNormal = pickPetDialogue(defaultDoc, { skin: "cat", lang: "zh-CN", trigger: "pet" }, createChatterState(), () => 0);
    assert.equal(petNormal.tag, "pet");
    assert.equal(petNormal.isEasterEgg, false);

    const grumpyRes = pickPetDialogue(defaultDoc, { skin: "cat", lang: "zh-CN", trigger: "grumpy" }, createChatterState(), () => 0);
    assert.equal(grumpyRes.isEasterEgg, true);
    assert.equal(grumpyRes.slotReaction, "💢");

    for (const skin of ["cat", "robot", "glasses", "ghost"]) {
        const fedRes = pickPetDialogue(defaultDoc, { skin, lang: "zh-CN", trigger: "feed" }, createChatterState(), () => 0);
        assert.equal(fedRes.isEasterEgg, true);
        assert.ok(fedRes.text.length > 0);
    }

    const middleRes = pickPetDialogue(defaultDoc, { skin: "robot", lang: "zh-CN", trigger: "middleEgg" }, createChatterState(), () => 0.1);
    assert.equal(middleRes.isEasterEgg, true);
    assert.ok(middleRes.text.length > 0);
});

test("Break-end sound chime replaces post-break popup and decouples from notification sound gate", () => {
    for (const fileName of ["break-end.wav", "alert.wav"]) {
        const buf = readFileSync(new URL(`../../shell/desktop/modules/deskcenter/sounds/${fileName}`, import.meta.url));
        assert.equal(buf.toString("ascii", 0, 4), "RIFF", `${fileName} has RIFF header`);
        assert.equal(buf.toString("ascii", 8, 12), "WAVE", `${fileName} has WAVE header`);
        const sampleRate = buf.readUInt32LE(24);
        const byteRate = buf.readUInt32LE(28);
        const dataSize = buf.readUInt32LE(40);
        assert.equal(sampleRate, 48000, `${fileName} is 48 kHz`);
        assert.ok(dataSize / byteRate >= 1.0, `${fileName} duration is >= 1.0s`);
        let peak = 0;
        for (let off = 44; off + 1 < buf.length; off += 2) {
            const amp = Math.abs(buf.readInt16LE(off));
            if (amp > peak) peak = amp;
        }
        assert.ok(peak > 15000, `${fileName} has audible non-clipped PCM peak (${peak})`);
    }

    const widgetQml = readFileSync(new URL("../../widgets/org.nextkde.dock.eyes/Widget.qml", import.meta.url), "utf8");
    const doneIdx = widgetQml.indexOf('tr === "shortBreakFinished" || tr === "longBreakFinished"');
    assert.ok(doneIdx >= 0, "Widget handles break finished transitions");
    const doneSlice = widgetQml.slice(doneIdx, doneIdx + 800);
    assert.match(doneSlice, /closeEyeCareCenterOverlay\(\)/);
    assert.match(doneSlice, /host\.invokeAction\("dock\.dismiss-callout"/);
    assert.match(doneSlice, /playChimeIfAllowed\("break-end"\)/);
    assert.doesNotMatch(widgetQml, /openEyeCareCenterOverlay\("done"/);
    assert.doesNotMatch(doneSlice, /dock\.show-callout/);

    const hostQml = readFileSync(new URL("../../shell/desktop/modules/deskcenter/WidgetHostService.qml", import.meta.url), "utf8");
    const playIdx = hostQml.indexOf('case "shell.play-sound":');
    assert.ok(playIdx >= 0, "WidgetHostService handles shell.play-sound");
    const playSlice = hostQml.slice(playIdx, playIdx + 1200);
    assert.match(hostQml, /sounds\/break-end\.wav/);
    assert.match(hostQml, /sounds\/alert\.wav/);
    assert.match(hostQml, /pw-play/);
    assert.doesNotMatch(playSlice, /NotificationSoundService/);
    assert.doesNotMatch(playSlice, /NotificationPolicyService\.soundEnabled/);
});
