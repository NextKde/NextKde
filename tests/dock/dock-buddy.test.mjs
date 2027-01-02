import test from "node:test";
import assert from "node:assert/strict";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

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

test("Events: the temperature limits are Celsius, the reading may be Fahrenheit", () => {
    const alert = (temperature, units, lang = "en") => {
        const snaps = {
            clock: { hours: 12, minutes: 30, isoDate: "2026-07-01" },
            weather: { available: true, weatherCode: 1, temperature, units, temperatureText: temperature + "°" },
        };
        const { tracker } = evaluateEvents(createTracker(), snaps, {}, lang, 1_000);
        return evaluateEvents(tracker, snaps, {}, lang, 2_000).events
            .find(e => e.id === "weather-extreme")?.message ?? "";
    };
    assert.equal(alert(75, "imperial"), "", "24 °C is a mild day");
    assert.equal(alert(45, "imperial"), "");
    assert.match(alert(95, "imperial"), /95°F—stay cool/);
    assert.match(alert(35, "imperial"), /35°F—dress warmly/);
    assert.match(alert(95, "imperial", "zh-CN"), /95°F/);
    assert.match(alert(35, "metric"), /35°C—stay cool/);
    assert.match(alert(5, undefined), /5°C—dress warmly/);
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

    // The calendar gives every date of a repeating event the same id.
    const daily = day => Object.assign({}, baseSnaps, {
        pim: {
            available: true,
            todayEvents: [{ id: "ev-daily", title: "Daily", start: `2026-12-${day}T10:15:00`, allDay: false }],
        },
    });
    const reminders = (snaps, now) => {
        const next = evaluateEvents(tracker, snaps, cfg, "zh-CN", now);
        tracker = next.tracker;
        return next.events.filter(e => e.id === "pim-upcoming").length;
    };
    const day = 24 * 60 * 60_000;
    assert.equal(reminders(daily("05"), tNow), 1);
    assert.equal(reminders(daily("05"), tNow + 60_000), 0, "one reminder per date");
    assert.equal(reminders(daily("06"), tNow + day), 1, "the next day is reminded of as well");
    const moved = daily("06");
    moved.pim.todayEvents[0].start = "2026-12-06T15:00:00";
    assert.equal(reminders(moved, tNow + day + 285 * 60_000), 1, "a moved event is reminded of again");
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
        const channels = buf.readUInt16LE(22);
        const sampleRate = buf.readUInt32LE(24);
        const byteRate = buf.readUInt32LE(28);
        const dataSize = buf.readUInt32LE(40);
        assert.equal(channels, 2, `${fileName} is stereo`);
        assert.equal(sampleRate, 48000, `${fileName} is 48 kHz`);
        assert.ok(dataSize / byteRate >= 1.8, `${fileName} duration is >= 1.8s (includes 0.75s HDMI/DP pre-wake pad)`);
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

test("DockWidgetSettingsWindow reopens cleanly after WM close, Escape close, and minimize", () => {
    const winQml = readFileSync(new URL("../../shell/desktop/modules/dock/DockWidgetSettingsWindow.qml", import.meta.url), "utf8");
    assert.match(winQml, /onClosed:\s*\{[\s\S]*?root\.visible\s*=\s*false[\s\S]*?_destroyLoaded\(\)/);
    assert.match(winQml, /if\s*\(!root\.visible\s*\|\|\s*!root\.backingWindowVisible\)\s*\n\s*root\.visible\s*=\s*false/);
    assert.match(winQml, /if\s*\(root\.minimized\)\s*\n\s*root\.minimized\s*=\s*false/);
    const settingsQml = readFileSync(new URL("../../widgets/org.nextkde.dock.eyes/Settings.qml", import.meta.url), "utf8");
    assert.match(settingsQml, /Keys\.onEscapePressed:[\s\S]*?event\.accepted\s*=\s*true/,
        "StepperRow Escape handler must accept the event so DockWidgetSettingsWindow does not close");
    assert.doesNotMatch(winQml, /requestActivate\s*\(/,
        "DockWidgetSettingsWindow must not call requestActivate() to avoid KWin xdg_activation_v1 StartupFeedback cursor bounce");
    assert.match(winQml, /WindowService\.activateWindow\(/);
    assert.match(winQml, /WindowService\.registerShellWindowPresentation\(/);

    const winSvcQml = readFileSync(new URL("../../shell/desktop/modules/dock/WindowService.qml", import.meta.url), "utf8");
    assert.match(winSvcQml, /function registerShellWindowPresentation\s*\(/);
    assert.match(winSvcQml, /AppIdentityService\.resolve\(shellPres\.iconAppId\)/);
    assert.match(winSvcQml, /identity\s*=\s*Object\.assign\(\{\},\s*identity,\s*\{/);
    assert.doesNotMatch(winSvcQml, /Object\.assign\(\{\},\s*identity,\s*\{[^}]*desktopId:/);

    const repoRoot = fileURLToPath(new URL("../..", import.meta.url));
    const tmpDir = mkdtempSync(join(tmpdir(), "kos-dock-buddy-settings-"));
    try {
        const qsRoot = join(tmpDir, "shell");
        const dockDir = join(qsRoot, "desktop/modules/dock");
        const commonDir = join(qsRoot, "desktop/modules/common");
        const deskcenterDir = join(qsRoot, "desktop/modules/deskcenter");
        const i18nDir = join(qsRoot, "shared/qml/i18n");
        const widgetDir = join(tmpDir, "widgets/org.nextkde.dock.eyes");

        mkdirSync(dockDir, { recursive: true });
        mkdirSync(commonDir, { recursive: true });
        mkdirSync(deskcenterDir, { recursive: true });
        mkdirSync(i18nDir, { recursive: true });
        mkdirSync(join(tmpDir, "widgets"), { recursive: true });

        symlinkSync(join(repoRoot, "shell/desktop/modules/dock/DockWidgetSettingsWindow.qml"),
            join(dockDir, "DockWidgetSettingsWindow.qml"));
        symlinkSync(join(repoRoot, "shell/desktop/modules/deskcenter/WidgetPackageHost.qml"),
            join(deskcenterDir, "WidgetPackageHost.qml"));
        cpSync(join(repoRoot, "widgets/org.nextkde.dock.eyes"), widgetDir, { recursive: true });

        writeFileSync(join(dockDir, "qmldir"), [
            "DockWidgetSettingsWindow 1.0 DockWidgetSettingsWindow.qml",
            "singleton WindowService 1.0 WindowService.qml",
        ].join("\n") + "\n");
        writeFileSync(join(dockDir, "WindowService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property var records: []",
            "    property int revision: 0",
            "    property var activatedIds: []",
            "    property var registeredPresentations: ({})",
            "    function activateWindow(id) {",
            "        activatedIds = activatedIds.concat([id])",
            "        return true",
            "    }",
            "    function registerShellWindowPresentation(title, pres) {",
            "        const key = String(title || '').trim()",
            "        if (!key) return",
            "        const next = Object.assign({}, registeredPresentations)",
            "        if (pres && typeof pres === 'object') next[key] = pres",
            "        else delete next[key]",
            "        registeredPresentations = next",
            "    }",
            "}",
        ].join("\n") + "\n");
        writeFileSync(join(commonDir, "qmldir"), [
            "module qs.desktop.modules.common",
            "singleton AppearanceTokens 1.0 AppearanceTokens.qml",
            "singleton ScreenLifecycle 1.0 ScreenLifecycle.qml",
        ].join("\n") + "\n");
        writeFileSync(join(commonDir, "AppearanceTokens.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    readonly property bool resolvedAppearanceIsDark: true",
            "    readonly property bool isMaterial: false",
            "    readonly property QtObject typography: QtObject { function px(base) { return base } }",
            "    readonly property var colors: ({ surfaceContainer: '#222' })",
            "}",
        ].join("\n") + "\n");
        writeFileSync(join(commonDir, "ScreenLifecycle.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject { property var activeScreen: null }",
        ].join("\n") + "\n");

        writeFileSync(join(deskcenterDir, "qmldir"), [
            "module qs.desktop.modules.deskcenter",
            "WidgetPackageHost 1.0 WidgetPackageHost.qml",
            "singleton WidgetHostService 1.0 WidgetHostService.qml",
            "singleton DeskCenterConfigService 1.0 DeskCenterConfigService.qml",
            "singleton WidgetUserDataService 1.0 WidgetUserDataService.qml",
            "singleton WidgetCrashGuard 1.0 WidgetCrashGuard.qml",
        ].join("\n") + "\n");
        writeFileSync(join(deskcenterDir, "WidgetHostService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    signal dockCalloutActionTriggered(string cardId, string actionId)",
            "    signal dockSettingsRequested(var payload)",
            "    readonly property int sdkVersion: 1",
            "    readonly property int apiRevision: 2",
            "    readonly property string locale: 'zh-CN'",
            "    readonly property bool sessionLocked: false",
            "    readonly property bool systemSoundEnabled: true",
            "    readonly property bool systemDoNotDisturb: false",
            "    readonly property var availableSources: ['clock', 'media', 'weather', 'system', 'activity', 'pim', 'pointer']",
            "    readonly property var widgetAppearance: ({ isDark: true, foreground: '#fff', style: 'macos', locale: 'zh-CN', palette: {} })",
            "    readonly property var clock: ({ hours: 11 })",
            "    readonly property var media: ({ hasPlayer: false, playing: false, title: '' })",
            "    readonly property var weather: ({ weatherCode: 0 })",
            "    readonly property var system: ({ cpuUsage: 0.24, temperatureMilliC: 55000 })",
            "    readonly property var activity: ({ todayUptimeSeconds: 600 })",
            "    readonly property var pim: ({ status: 'idle' })",
            "    readonly property var pointer: ({ available: true, x: 0, y: 0 })",
            "    function hasAction() { return true }",
            "    function invokeAction(a, p) {",
            "        if (a === 'dock.open-settings') dockSettingsRequested(p)",
            "        return { ok: true, code: 'ok' }",
            "    }",
            "}",
        ].join("\n") + "\n");
        writeFileSync(join(deskcenterDir, "DeskCenterConfigService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    signal instanceConfigChanged(string id)",
            "    property var store: ({})",
            "    function instanceConfigFor(id) { return store[id] || ({}) }",
            "    function saveInstanceConfig(id, v) { store[id] = v; instanceConfigChanged(id); return true }",
            "}",
        ].join("\n") + "\n");
        writeFileSync(join(deskcenterDir, "WidgetUserDataService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property int revision: 0",
            "    function filePath(c, n) { return '/tmp/' + n }",
            "    function readText() { return '' }",
            "    function reloadFile() {}",
            "    function writeText() { return true }",
            "}",
        ].join("\n") + "\n");
        writeFileSync(join(deskcenterDir, "WidgetCrashGuard.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property int revision: 0",
            "    function isBlocked() { return false }",
            "    function beginLoad() {}",
            "    function finishLoad() {}",
            "    function clearPending() {}",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(i18nDir, "qmldir"), "singleton I18n 1.0 I18n.qml\n");
        writeFileSync(join(i18nDir, "I18n.qml"), "pragma Singleton\nimport QtQuick\nQtObject { property string language: 'zh-CN' }\n");

        const popupPath = join(widgetDir, "Popup.qml");
        const settingsPath = join(widgetDir, "Settings.qml");
        writeFileSync(join(qsRoot, "shell.qml"), `import QtQuick
import Quickshell
import qs.desktop.modules.dock
import qs.desktop.modules.deskcenter

Scope {
    id: root
    property bool failed: false
    function check(cond, msg) {
        if (!cond) {
            failed = true
            console.info("FAIL: " + msg)
        }
    }

    DockWidgetSettingsWindow {
        id: settingsWin
    }

    Connections {
        target: WidgetHostService
        function onDockSettingsRequested(req) {
            settingsWin.openFor(req)
        }
    }

    FloatingWindow {
        id: hostWin
        visible: true
        implicitWidth: 300
        implicitHeight: 480

        WidgetPackageHost {
            id: popupHost
            width: 300
            height: 480
            useImplicitHeight: true
            packageId: "org.nextkde.dock.eyes.macos"
            cardId: "org.nextkde.dock.eyes"
            packageTitle: "灵动小伴"
            instanceId: "dock:org.nextkde.dock.eyes"
            widgetEntry: ${JSON.stringify(popupPath)}
            settingsEntry: ${JSON.stringify(settingsPath)}
            packageRevision: "1"
            hasSettings: true
            containerType: "dock"
            containerOrientation: "horizontal"
            hostActive: true
            widgetSize: [4, 1]
        }
    }

    function findAllByObjectName(node, name, out) {
        const acc = out || []
        if (!node) return acc
        if (node.objectName === name) acc.push(node)
        const kids = node.children || []
        for (let i = 0; i < kids.length; i++)
            findAllByObjectName(kids[i], name, acc)
        return acc
    }

    property int step: 0
    Timer {
        interval: 150
        repeat: true
        running: true
        onTriggered: {
            root.step++
            const p = popupHost.widgetItem
            if (root.step === 1) {
                root.check(!!p && p.expandedPanel === false, "popup starts compact")
                p.host.openSettings()
            } else if (root.step === 2) {
                root.check(settingsWin.visible && settingsWin.backingWindowVisible && settingsWin._loadedItem !== null,
                    "direct compact gear opens settings")
                const openPres = WindowService.registeredPresentations[settingsWin.title]
                root.check(!!openPres && openPres.iconAppId === "kos-settings"
                    && openPres.iconName === "preferences-system"
                    && openPres.displayName === settingsWin.title
                    && openPres.hasDesktopEntry === false,
                    "open settings registers unified kos-settings icon presentation")
                settingsWin.contentItem.Window.window.close()
            } else if (root.step === 3) {
                root.check(!settingsWin.visible && !settingsWin.backingWindowVisible && settingsWin._loadedItem === null,
                    "WM close clears visible and loaded settings item")
                root.check(WindowService.registeredPresentations[settingsWin.title] === undefined,
                    "WM close unregisters shell window presentation")
                p.expandedPanel = true
                p.host.openSettings()
            } else if (root.step === 4) {
                root.check(settingsWin.visible && settingsWin.backingWindowVisible && settingsWin._loadedItem !== null,
                    "expanded gear reopens settings after WM close")
                settingsWin.contentItem.Window.window.close()
            } else if (root.step === 5) {
                root.check(!settingsWin.visible && !settingsWin.backingWindowVisible && settingsWin._loadedItem === null,
                    "second WM close clears state")
                p.expandedPanel = false
                p.host.openSettings()
            } else if (root.step === 6) {
                root.check(settingsWin.visible && settingsWin.backingWindowVisible && settingsWin._loadedItem !== null,
                    "compact gear still opens settings after expanded/WM close")
                settingsWin.close()
            } else if (root.step === 7) {
                root.check(!settingsWin.visible && !settingsWin.backingWindowVisible && settingsWin._loadedItem === null,
                    "Escape/close() hides window and clears item")
                root.check(WindowService.registeredPresentations[settingsWin.title] === undefined,
                    "Escape/close() unregisters shell window presentation")
                p.host.openSettings()
            } else if (root.step === 8) {
                root.check(settingsWin.visible && settingsWin.backingWindowVisible && settingsWin._loadedItem !== null,
                    "reopens after Escape/close()")
                settingsWin.minimized = true
                WindowService.records = [{
                    windowId: "win-settings-1",
                    resourceClass: "org.quickshell",
                    title: settingsWin.title,
                    toplevel: { activated: false, minimized: true }
                }]
                WindowService.revision++
                p.host.openSettings()
            } else if (root.step === 9) {
                root.check(settingsWin.visible && !settingsWin.minimized && settingsWin._loadedItem !== null,
                    "re-invoking openSettings clears minimized state")
                root.check(WindowService.activatedIds.indexOf("win-settings-1") >= 0,
                    "re-invoking openSettings activates existing window via WindowService")
                const reopenPres = WindowService.registeredPresentations[settingsWin.title]
                root.check(!!reopenPres && reopenPres.iconAppId === "kos-settings"
                    && reopenPres.iconName === "preferences-system"
                    && reopenPres.displayName === settingsWin.title
                    && reopenPres.hasDesktopEntry === false,
                    "reopened settings keeps unified kos-settings icon presentation")
                const inputs = root.findAllByObjectName(settingsWin._loadedItem, "stepperInput")
                root.check(inputs.length >= 2, "stepperInput fields exist in Settings Tab 0")
                const focusInput = inputs[0]
                const shortInput = inputs[1]
                // 1. Typing 27 and pressing Enter (accepted) updates focusMinutes
                focusInput.forceActiveFocus()
                focusInput.text = "27"
                focusInput.accepted()
                root.check(DeskCenterConfigService.instanceConfigFor("dock:org.nextkde.dock.eyes").timerConfig.focusMinutes === 27,
                    "Enter commits exact manual focusMinutes=27")
                // 2. Typing 35 and losing focus (blur commit) updates shortBreakSeconds
                shortInput.forceActiveFocus()
                shortInput.text = "35"
                focusInput.forceActiveFocus()
                root.check(DeskCenterConfigService.instanceConfigFor("dock:org.nextkde.dock.eyes").timerConfig.shortBreakSeconds === 35,
                    "Blur commits exact manual shortBreakSeconds=35")
                // 3. Out-of-range clamping: focusMinutes 999 -> 180, shortBreakSeconds 0 -> 10
                focusInput.forceActiveFocus()
                focusInput.text = "999"
                focusInput.accepted()
                root.check(DeskCenterConfigService.instanceConfigFor("dock:org.nextkde.dock.eyes").timerConfig.focusMinutes === 180,
                    "focusMinutes clamps high input 999 -> 180")
                shortInput.forceActiveFocus()
                shortInput.text = "0"
                shortInput.accepted()
                root.check(DeskCenterConfigService.instanceConfigFor("dock:org.nextkde.dock.eyes").timerConfig.shortBreakSeconds === 10,
                    "shortBreakSeconds clamps low input 0 -> 10")
                // 4. Empty input reverts cleanly without NaN
                focusInput.forceActiveFocus()
                focusInput.text = ""
                focusInput.accepted()
                root.check(DeskCenterConfigService.instanceConfigFor("dock:org.nextkde.dock.eyes").timerConfig.focusMinutes === 180,
                    "empty input preserves previous value without NaN")
                // 5. Cancel input restores text and keeps settings window open
                focusInput.forceActiveFocus()
                focusInput.text = "42"
                focusInput.parent.parent.parent.parent.cancelInput()
                root.check(settingsWin.visible, "Cancel edit keeps settings window open")
                root.check(focusInput.text === "180", "Cancel edit restores text to 180")
                root.check(DeskCenterConfigService.instanceConfigFor("dock:org.nextkde.dock.eyes").timerConfig.focusMinutes === 180,
                    "Cancel edit does not commit 42")
                if (!root.failed)
                    console.info("DOCK_BUDDY_SETTINGS_REOPEN_PASS")
                Qt.quit()
            }
        }
    }
}
`);

        const result = spawnSync("quickshell", ["-p", qsRoot], {
            encoding: "utf8",
            timeout: 15000,
            env: {
                ...process.env,
                QT_QPA_PLATFORM: "offscreen",
                QT_QUICK_BACKEND: "software",
                WAYLAND_DISPLAY: "",
                DISPLAY: "",
                XDG_CONFIG_HOME: join(tmpDir, "config"),
                XDG_STATE_HOME: join(tmpDir, "state"),
                XDG_RUNTIME_DIR: join(tmpDir, "runtime"),
            },
        });
        const output = (result.stdout || "") + (result.stderr || "");
        assert.equal(result.error, undefined, String(result.error));
        assert.equal(result.status, 0, output);
        assert.doesNotMatch(output, /FAIL:|ReferenceError|TypeError|Binding loop|Failed to compile|Failed to instantiate/, output);
        assert.match(output, /DOCK_BUDDY_SETTINGS_REOPEN_PASS/, output);
    } finally {
        rmSync(tmpDir, { recursive: true, force: true });
    }
});

test("DockWidgetCenterOverlay stays non-modal so keyboard and outside-card input pass through", () => {
    const overlayQml = readFileSync(
        new URL("../../shell/desktop/modules/dock/DockWidgetCenterOverlay.qml", import.meta.url),
        "utf8"
    );
    assert.match(overlayQml, /\bmodal:\s*false\b/);
    assert.doesNotMatch(overlayQml, /\bmodal:\s*true\b/);
    assert.doesNotMatch(overlayQml, /\bforceActiveFocus\s*\(/);
    assert.doesNotMatch(overlayQml, /\bfocus:\s*true\b/);
    assert.doesNotMatch(overlayQml, /\bKeys\.onEscapePressed\b/);

    const floatPanelQml = readFileSync(
        new URL("../../shell/desktop/modules/common/KosFloatPanel.qml", import.meta.url),
        "utf8"
    );
    assert.match(
        floatPanelQml,
        /WlrLayershell\.keyboardFocus:\s*root\.modal\s*&&\s*root\.requestedOpen\s*\?\s*WlrKeyboardFocus\.OnDemand\s*:\s*WlrKeyboardFocus\.None/
    );
    assert.match(
        floatPanelQml,
        /mask:\s*!root\.requestedOpen\s*\?\s*emptyInputRegion\s*:\s*\(root\.modal\s*\?\s*null\s*:\s*cardRegion\)/
    );
});

test("Suspend/resume overlay recovery, single-carousel instantiation, and chime dedup guards", () => {
    const overlayQml = readFileSync(
        new URL("../../shell/desktop/modules/dock/DockWidgetCenterOverlay.qml", import.meta.url),
        "utf8"
    );
    assert.match(overlayQml, /if\s*\(!requestedOpen\s*\|\|\s*!visible\)\s*\n\s*open\(\)/);
    assert.match(overlayQml, /property bool _pendingOpenOnOutput:\s*false/);
    assert.match(overlayQml, /property bool _activeSession:\s*false/);
    assert.match(overlayQml, /function _flushPendingOpen\s*\(/);
    assert.match(overlayQml, /target:\s*ScreenLifecycle/);
    assert.match(overlayQml, /function onOutputAvailableChanged\s*\(/);

    const dockContainerQml = readFileSync(
        new URL("../../shell/desktop/modules/dock/DockContainer.qml", import.meta.url),
        "utf8"
    );
    assert.match(dockContainerQml, /function matchesActiveScreen\s*\(/);
    assert.match(dockContainerQml, /cardOrder:\s*container\.vertical\s*\?\s*\[\]\s*:\s*ConfigService\.infoCardOrder/);
    assert.match(dockContainerQml, /cardOrder:\s*container\.vertical\s*\?\s*ConfigService\.infoCardOrder\s*:\s*\[\]/);
    assert.match(dockContainerQml, /targetScreen:\s*ScreenLifecycle\.activeScreen\s*\|\|\s*container\.targetScreen/);

    const widgetQml = readFileSync(
        new URL("../../widgets/org.nextkde.dock.eyes/Widget.qml", import.meta.url),
        "utf8"
    );
    assert.match(widgetQml, /property bool _reopenOverlayAfterUnlock:\s*false/);
    assert.match(widgetQml, /closeEyeCareCenterOverlay\(\)\s*\n\s*_reopenOverlayAfterUnlock\s*=\s*true/);
    assert.match(widgetQml, /Qt\.callLater\(\(\) => \{\s*\n\s*if \(!root\.sessionLocked && root\.liveMode/);

    const hostQml = readFileSync(
        new URL("../../shell/desktop/modules/deskcenter/WidgetHostService.qml", import.meta.url),
        "utf8"
    );
    assert.match(hostQml, /property string _activeSoundPath:\s*""/);
    assert.match(hostQml, /!req\.ignoreDnd && _activeSoundPath === soundPath && \(nowMs - _lastSoundPlayMs\) < 600/);
    assert.match(hostQml, /Qt\.callLater\(\(\) => \{\s*\n\s*if \(!host\._soundProc\.running\)\s*\n\s*host\._launchSoundProcess\(nextPath,\s*nextIgnoreDnd\)/);
});

test("DockWidgetCenterOverlay defers during output loss and reopens on recovery unless dismissed", () => {
    const repoRoot = fileURLToPath(new URL("../..", import.meta.url));
    const tmpDir = mkdtempSync(join(tmpdir(), "kos-dock-overlay-recovery-"));
    try {
        const qsRoot = join(tmpDir, "shell");
        const dockDir = join(qsRoot, "desktop/modules/dock");
        const commonDir = join(qsRoot, "desktop/modules/common");
        const deskcenterDir = join(qsRoot, "desktop/modules/deskcenter");
        const kosUiDir = join(qsRoot, "Kos/Ui");
        const kosUiFoundationDir = join(kosUiDir, "foundation");

        mkdirSync(dockDir, { recursive: true });
        mkdirSync(commonDir, { recursive: true });
        mkdirSync(deskcenterDir, { recursive: true });
        mkdirSync(kosUiFoundationDir, { recursive: true });

        symlinkSync(
            join(repoRoot, "shell/desktop/modules/dock/DockWidgetCenterOverlay.qml"),
            join(dockDir, "DockWidgetCenterOverlay.qml")
        );
        // On a live Wayland session, KosFloatPanel uses PanelWindow; offscreen QML tests map PanelWindow -> Window.
        const patchedFloatPanel = readFileSync(
            join(repoRoot, "shell/desktop/modules/common/KosFloatPanel.qml"),
            "utf8"
        )
            .replace(/^import Quickshell\.Wayland$/m, "import QtQuick.Window")
            .replace(/^\s*screen:\s*[^\n]*\n/gm, "")
            .replace(/^\s*WlrLayershell\.[^\n]*\n(\s*\?\s*[^\n]*\n)?/gm, "")
            .replace(/^\s*exclusionMode:[^\n]*\n/gm, "")
            .replace(/^\s*anchors\s*\{[^\n]*\n/gm, "")
            .replace(/^\s*mask:\s*[^\n]*\n/gm, "")
            .replace(/^\s*Region\s*\{[^\n]*\n/gm, "")
            .replace(/^\s*BackgroundEffect\.blurRegion:[\s\S]*?:\s*null\s*\n/gm, "")
            .replace(/\bPanelWindow\s*\{/, "Window {\n        width: 1280\n        height: 720");
        writeFileSync(join(commonDir, "KosFloatPanel.qml"), patchedFloatPanel);
        symlinkSync(
            join(repoRoot, "shell/desktop/modules/common/PopupMotion.qml"),
            join(commonDir, "PopupMotion.qml")
        );

        writeFileSync(join(dockDir, "qmldir"), [
            "module qs.desktop.modules.dock",
            "DockWidgetCenterOverlay 1.0 DockWidgetCenterOverlay.qml",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "qmldir"), [
            "module qs.desktop.modules.common",
            "KosFloatPanel 1.0 KosFloatPanel.qml",
            "PopupMotion 1.0 PopupMotion.qml",
            "singleton AppearanceConfigService 1.0 AppearanceConfigService.qml",
            "singleton AppearanceTokens 1.0 AppearanceTokens.qml",
            "singleton ScreenLifecycle 1.0 ScreenLifecycle.qml",
            "singleton WallpaperColorSource 1.0 WallpaperColorSource.qml",
            "KosCardShadow 1.0 KosCardShadow.qml",
            "LiquidGlassPanel 1.0 LiquidGlassPanel.qml",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "AppearanceConfigService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject { property bool reduceMotion: false }",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "AppearanceTokens.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    readonly property bool resolvedAppearanceIsDark: true",
            "    readonly property bool isMaterial: false",
            "    readonly property QtObject typography: QtObject { function px(base) { return base } }",
            "    readonly property var shape: ({ cornerExponent: 2.0 })",
            "    readonly property var motion: ({",
            "        popupAnimatesOnShow: true,",
            "        popupStartScale: 0.94,",
            "        popupAnchorOffset: 8,",
            "        popupOpenDuration: 150,",
            "        popupCloseDuration: 120,",
            "        enterCurve: Easing.OutCubic,",
            "        exitCurve: Easing.InCubic,",
            "        base: ({ duration: 150 }),",
            "    })",
            "    readonly property var glass: ({ materialOpacity: 0.9, ambientMultiplier: 1.0 })",
            "    readonly property var colors: ({ surfaceContainer: '#202020' })",
            "    readonly property var surface: QtObject {",
            "        function pick(a, b) { return a }",
            "    }",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "ScreenLifecycle.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property var activeScreen: null",
            "    property bool outputAvailable: false",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "WallpaperColorSource.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    property color primary: '#336699'",
            "    property color secondary: '#224466'",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "KosCardShadow.qml"), [
            "import QtQuick",
            "Item {",
            "    property bool castEnabled: true",
            "    property real cardWidth: 0",
            "    property real cardHeight: 0",
            "    property real cornerRadius: 0",
            "    property real cornerExponent: 2",
            "    property real offsetX: 0",
            "    property real offsetY: 0",
            "    property real softness: 0",
            "    property color shadowColor: 'transparent'",
            "    property real debugMode: 0",
            "    property real margin: 24",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(commonDir, "LiquidGlassPanel.qml"), [
            "import QtQuick",
            "Item {",
            "    property real radius: 0",
            "    property real cornerExponent: 2",
            "    property int materialDepth: 1",
            "    property string material: 'thick'",
            "    property color baseColor: '#202020'",
            "    property real surfaceOpacity: 1",
            "    property real tonalOpacity: 1",
            "    property color ambientPrimary: '#336699'",
            "    property color ambientSecondary: '#224466'",
            "    property real ambientStrength: 0.3",
            "    property bool useKwinEffect: true",
            "    property bool blurOverrideEnabled: false",
            "    property real blurStrength: 0.3",
            "    property bool scrimEnabled: false",
            "    property string scrimLevel: 'custom'",
            "    property real scrimCap: 0.8",
            "    property real scrimDecay: 1.0",
            "    property bool scrimFixed: true",
            "    property bool scrimGraphite: true",
            "    property bool scrimPearl: false",
            "    property int scrimTintOverride: 0",
            "    property var blurRegion: null",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(deskcenterDir, "qmldir"), [
            "module qs.desktop.modules.deskcenter",
            "singleton WidgetHostService 1.0 WidgetHostService.qml",
        ].join("\n") + "\n");

        writeFileSync(join(deskcenterDir, "WidgetHostService.qml"), [
            "pragma Singleton",
            "import QtQuick",
            "QtObject {",
            "    readonly property string locale: 'zh-CN'",
            "    readonly property var widgetAppearance: ({ palette: { primary: '#2563eb' } })",
            "    function triggerCalloutAction(cardId, actionId) {}",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(kosUiDir, "qmldir"), [
            "module Kos.Ui",
            "SpringMotion 1.0 foundation/SpringMotion.qml",
        ].join("\n") + "\n");

        writeFileSync(join(kosUiFoundationDir, "qmldir"), [
            "module Kos.Ui.foundation",
            "SpringMotion 1.0 SpringMotion.qml",
        ].join("\n") + "\n");

        writeFileSync(join(kosUiFoundationDir, "SpringMotion.qml"), [
            "import QtQuick",
            "QtObject {",
            "    property real target: 0",
            "    property real value: 0",
            "    property real response: 0.28",
            "    property bool enabled: true",
            "    function snap() { value = target }",
            "}",
        ].join("\n") + "\n");

        writeFileSync(join(qsRoot, "shell.qml"), `
import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.dock

ShellRoot {
    id: root
    property int step: 0
    property bool failed: false

    function check(cond, msg) {
        if (!cond) {
            failed = true
            console.error("FAIL:", msg)
            Qt.quit()
        }
    }

    DockWidgetCenterOverlay {
        id: overlay
        targetScreen: ScreenLifecycle.activeScreen
    }

    function breakPayload() {
        return {
            cardId: "org.nextkde.dock.eyes",
            phase: "shortBreak",
            isLong: false,
            endMs: Date.now() + 20000,
            totalMs: 20000,
            remainingSec: 20,
            badgeText: "Eye Care",
            title: "Look 20 ft away",
            message: "Relax your eyes.",
            tone: "positive",
            roundCompleted: 0,
            roundTotal: 3,
            showNextTipButton: true,
            actions: []
        }
    }

    Timer {
        id: stepTimer
        interval: 40
        repeat: false
        onTriggered: {
            if (root.step === 0) {
                // 1. showPayload during 300ms settle (outputAvailable = false) defers
                overlay.showPayload(root.breakPayload())
                root.check(overlay.pendingOpen === true, "showPayload defers while outputAvailable is false")
                root.check(overlay.visible === false, "overlay stays hidden while outputAvailable is false")
                stepTimer.interval = 40
                stepTimer.restart()
            } else if (root.step === 1) {
                ScreenLifecycle.activeScreen = Quickshell.screens[0] || ({ name: "DP-2", width: 1280, height: 720 })
                ScreenLifecycle.outputAvailable = true
                root.check(overlay.pendingOpen === false, "pendingOpen clears after output recovery")
                root.check(overlay.visible === true && overlay.requestedOpen === true, "overlay opens on output recovery")
                stepTimer.interval = 40
                stepTimer.restart()
            } else if (root.step === 2) {
                // 2. Hotplug output loss during shortBreak closes and queues reopen on recovery
                ScreenLifecycle.outputAvailable = false
                root.check(overlay.requestedOpen === false, "overlay requestedOpen resets on hotplug loss")
                root.check(overlay.pendingOpen === true, "active break queues reopen on hotplug loss")
                stepTimer.interval = 180
                stepTimer.restart()
            } else if (root.step === 3) {
                root.check(overlay.visible === false, "overlay finishes hiding while output is unavailable")
                ScreenLifecycle.outputAvailable = true
                root.check(overlay.visible === true && overlay.requestedOpen === true, "active break auto-reopens on hotplug recovery")
                root.check(overlay.pendingOpen === false, "pendingOpen clears after hotplug reopen")
                stepTimer.interval = 40
                stepTimer.restart()
            } else if (root.step === 4) {
                // 3. dismissPayload prevents subsequent output loss/recovery from reopening
                overlay.dismissPayload()
                ScreenLifecycle.outputAvailable = false
                root.check(overlay.pendingOpen === false, "dismissPayload clears active session so output loss does not queue reopen")
                stepTimer.interval = 180
                stepTimer.restart()
            } else if (root.step === 5) {
                ScreenLifecycle.outputAvailable = true
                root.check(overlay.visible === false && overlay.requestedOpen === false, "dismissed overlay stays closed on output recovery")
                if (!root.failed)
                    console.info("DOCK_OVERLAY_RECOVERY_PASS")
                Qt.quit()
            }
            root.step++
        }
    }
    Component.onCompleted: stepTimer.start()
}
`);

        const result = spawnSync("quickshell", ["-p", qsRoot], {
            encoding: "utf8",
            timeout: 15000,
            env: {
                ...process.env,
                QT_QPA_PLATFORM: "offscreen",
                QT_QUICK_BACKEND: "software",
                WAYLAND_DISPLAY: "",
                DISPLAY: "",
                XDG_CONFIG_HOME: join(tmpDir, "config"),
                XDG_STATE_HOME: join(tmpDir, "state"),
                XDG_RUNTIME_DIR: join(tmpDir, "runtime"),
            },
        });
        const output = (result.stdout || "") + (result.stderr || "");
        assert.equal(result.error, undefined, String(result.error));
        assert.equal(result.status, 0, output);
        assert.doesNotMatch(output, /FAIL:|ReferenceError|TypeError|Binding loop|Failed to compile|Failed to instantiate/, output);
        assert.match(output, /DOCK_OVERLAY_RECOVERY_PASS/, output);
    } finally {
        rmSync(tmpDir, { recursive: true, force: true });
    }
});
