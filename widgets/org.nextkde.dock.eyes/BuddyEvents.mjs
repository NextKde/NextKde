// Cross-widget event detection for Dock Buddy (clock/PIM, music, weather, system).
// Enforces startup baseline seeding, duration debouncing, per-event cooldowns,
// quiet hours, and priority sorting so alerts stay helpful without spamming.

export const DEFAULT_LINK_CONFIG = {
    clock: {
        enabled: true,
        hourlyChime: true,
        hourlyCallout: false,
        sunEvents: true,
        pimReminders: true,
        pimLeadMinutes: 10,
        lateNightAlert: true,
        lateNightHour: 23,
    },
    music: {
        enabled: true,
        trackChangeCallout: false,
        showLyricsInSlot: true,
        rapidSkipEasterEgg: true,
    },
    weather: {
        enabled: true,
        weatherChangeAlert: true,
        tempExtremeAlert: true,
        highTempC: 34,
        lowTempC: 5,
        dailyBriefing: true,
    },
    system: {
        enabled: true,
        thermalAlert: true,
        tempThresholdC: 80,
        cpuThresholdPct: 85,
        cpuSustainSeconds: 15,
        coolDownReport: true,
        coolDownTempC: 60,
        memThresholdPct: 88,
        diskThresholdPct: 92,
    },
    wellness: {
        idleChatterEnabled: true,
        idleChatterMinutes: 30,
        quietHoursEnabled: false,
        quietStartHour: 23,
        quietEndHour: 8,
    },
};

function clampNum(val, min, max, fallback) {
    const n = Number(val);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, n));
}

export function normalizeLinkConfig(raw) {
    const src = raw && typeof raw === "object" ? raw : {};
    const c = src.clock && typeof src.clock === "object" ? src.clock : {};
    const m = src.music && typeof src.music === "object" ? src.music : {};
    const w = src.weather && typeof src.weather === "object" ? src.weather : {};
    const s = src.system && typeof src.system === "object" ? src.system : {};
    const wl = src.wellness && typeof src.wellness === "object" ? src.wellness : {};

    return {
        clock: {
            enabled: c.enabled !== false,
            hourlyChime: c.hourlyChime !== false,
            hourlyCallout: c.hourlyCallout === true,
            sunEvents: c.sunEvents !== false,
            pimReminders: c.pimReminders !== false,
            pimLeadMinutes: clampNum(c.pimLeadMinutes, 1, 60, DEFAULT_LINK_CONFIG.clock.pimLeadMinutes),
            lateNightAlert: c.lateNightAlert !== false,
            lateNightHour: clampNum(c.lateNightHour, 20, 23, DEFAULT_LINK_CONFIG.clock.lateNightHour),
        },
        music: {
            enabled: m.enabled !== false,
            trackChangeCallout: m.trackChangeCallout === true,
            showLyricsInSlot: m.showLyricsInSlot !== false,
            rapidSkipEasterEgg: m.rapidSkipEasterEgg !== false,
        },
        weather: {
            enabled: w.enabled !== false,
            weatherChangeAlert: w.weatherChangeAlert !== false,
            tempExtremeAlert: w.tempExtremeAlert !== false,
            highTempC: clampNum(w.highTempC, 25, 48, DEFAULT_LINK_CONFIG.weather.highTempC),
            lowTempC: clampNum(w.lowTempC, -30, 15, DEFAULT_LINK_CONFIG.weather.lowTempC),
            dailyBriefing: w.dailyBriefing !== false,
        },
        system: {
            enabled: s.enabled !== false,
            thermalAlert: s.thermalAlert !== false,
            tempThresholdC: clampNum(s.tempThresholdC, 60, 105, DEFAULT_LINK_CONFIG.system.tempThresholdC),
            cpuThresholdPct: clampNum(s.cpuThresholdPct, 50, 99, DEFAULT_LINK_CONFIG.system.cpuThresholdPct),
            cpuSustainSeconds: clampNum(s.cpuSustainSeconds, 3, 120, DEFAULT_LINK_CONFIG.system.cpuSustainSeconds),
            coolDownReport: s.coolDownReport !== false,
            coolDownTempC: clampNum(s.coolDownTempC, 35, 75, DEFAULT_LINK_CONFIG.system.coolDownTempC),
            memThresholdPct: clampNum(s.memThresholdPct, 60, 99, DEFAULT_LINK_CONFIG.system.memThresholdPct),
            diskThresholdPct: clampNum(s.diskThresholdPct, 70, 99, DEFAULT_LINK_CONFIG.system.diskThresholdPct),
        },
        wellness: {
            idleChatterEnabled: wl.idleChatterEnabled !== false,
            idleChatterMinutes: clampNum(wl.idleChatterMinutes, 5, 180, DEFAULT_LINK_CONFIG.wellness.idleChatterMinutes),
            quietHoursEnabled: wl.quietHoursEnabled === true,
            quietStartHour: clampNum(wl.quietStartHour, 0, 23, DEFAULT_LINK_CONFIG.wellness.quietStartHour),
            quietEndHour: clampNum(wl.quietEndHour, 0, 23, DEFAULT_LINK_CONFIG.wellness.quietEndHour),
        },
    };
}

export function isQuietHours(wellnessCfg, hour) {
    if (!wellnessCfg || !wellnessCfg.quietHoursEnabled) return false;
    const h = ((Math.floor(Number(hour)) % 24) + 24) % 24;
    const start = wellnessCfg.quietStartHour;
    const end = wellnessCfg.quietEndHour;
    if (start === end) return false;
    if (start < end) return h >= start && h < end;
    return h >= start || h < end;
}

export function createTracker() {
    return {
        seeded: false,
        lastHourKey: "",
        lastSunriseDate: "",
        lastSunsetDate: "",
        lastLateNightMs: 0,
        seenPimKeys: {},
        lastTrackKey: "",
        trackPendingKey: "",
        trackPendingSinceMs: 0,
        skipTimestamps: [],
        lastRapidSkipMs: 0,
        lastWeatherCode: -1,
        lastWeatherAlertMs: 0,
        lastExtremeDate: "",
        extremeCountToday: 0,
        lastBriefingDate: "",
        highLoadSinceMs: 0,
        lastThermalAlertMs: 0,
        thermalAlertActive: false,
        coolDownSinceMs: 0,
        lastMemAlertMs: 0,
        lastDiskAlertMs: 0,
        mutedThermalUntilMs: 0,
    };
}

function parseHHMMMinutes(str) {
    const m = /^(\d{1,2}):(\d{2})/.exec(String(str ?? "").trim());
    if (!m) return -1;
    const hh = Number(m[1]);
    const mm = Number(m[2]);
    if (hh < 0 || hh > 23 || mm < 0 || mm > 59) return -1;
    return hh * 60 + mm;
}

function parseEventStartMs(ev, nowMs) {
    if (!ev || typeof ev !== "object") return NaN;
    if (ev.allDay === true) return NaN;

    const numStart = Number(ev.startMs ?? ev.startTimestampMs ?? NaN);
    if (Number.isFinite(numStart)) return numStart;

    if (typeof ev.start === "string" && ev.start.trim().length > 0) {
        const s = ev.start.trim();
        const localIso = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(s);
        if (localIso) {
            const d = new Date(
                Number(localIso[1]),
                Number(localIso[2]) - 1,
                Number(localIso[3]),
                Number(localIso[4]),
                Number(localIso[5]),
                Number(localIso[6] ?? 0),
                0
            );
            return d.getTime();
        }
        if (/[T ]\d{1,2}:\d{2}/.test(s)) {
            const parsed = Date.parse(s);
            if (Number.isFinite(parsed)) return parsed;
        }
    }

    const hhmm = typeof ev.time === "string" && ev.time.trim().length > 0
        ? ev.time
        : (typeof ev.startTime === "string" ? ev.startTime : "");
    if (hhmm.length > 0) {
        const m = parseHHMMMinutes(hhmm);
        if (m >= 0) {
            const d = new Date(nowMs);
            d.setHours(Math.floor(m / 60), m % 60, 0, 0);
            return d.getTime();
        }
    }
    return NaN;
}

function isPrecipCode(code) {
    return code >= 51 && code <= 99;
}

function parseNumericTemp(weather) {
    if (!weather) return null;
    if (typeof weather.temperature === "number" && Number.isFinite(weather.temperature))
        return weather.temperature;
    const m = /-?\d+(\.\d+)?/.exec(String(weather.temperatureText ?? ""));
    return m ? Number(m[0]) : null;
}

// Detection returns individual occurrences. The Dock has one callout and one
// short text slot, so group calendar reminders only when choosing what to show.
export function selectAlerts(events, isZh) {
    const reminders = events.filter(ev => ev.id === "pim-upcoming");
    let calendar = reminders[0];
    if (reminders.length > 1) {
        reminders.sort((a, b) => a.startMs - b.startMs);
        const count = reminders.length;
        const title = isZh ? `${count} 项日程即将开始` : `${count} upcoming events`;
        // Leave room for the count and calendar action even with long titles.
        const lines = reminders.slice(0, 3).map(ev => {
            const name = Array.from(ev.eventTitle.replace(/\s+/g, " ").trim());
            return ev.badge + " · " + (name.length > 24 ? name.slice(0, 23).join("") + "…" : name.join(""));
        });
        if (count > lines.length)
            lines.push(isZh ? `另有 ${count - lines.length} 项` : `+${count - lines.length} more`);
        calendar = Object.assign({}, reminders[0], {
            title, badge: "", message: lines.join("\n"),
            slotText: isZh ? `${count} 项日程` : `${count} events`,
        });
    }
    // Events arrive in priority order. If a thermal warning wins the callout,
    // keep the calendar count visible in the slot.
    const first = events.find(ev => ev.layer === 2);
    return { callout: first?.id === "pim-upcoming" ? calendar : first, slot: calendar || events[0] };
}

export function evaluateEvents(tracker, snapshots, rawLinkConfig, lang, nowMs) {
    const t = Object.assign({}, tracker || createTracker());
    // Expire at the occurrence start, even while the snapshot is unavailable.
    const seen = t.seenPimKeys || {};
    t.seenPimKeys = {};
    for (const key of Object.keys(seen)) {
        if (seen[key] > nowMs) t.seenPimKeys[key] = seen[key];
    }
    t.skipTimestamps = Array.isArray(t.skipTimestamps) ? t.skipTimestamps.slice() : [];

    const cfg = normalizeLinkConfig(rawLinkConfig);
    const isZh = String(lang ?? "").toLowerCase().startsWith("zh");
    const clk = snapshots?.clock ?? null;
    const med = snapshots?.media ?? null;
    const wea = snapshots?.weather ?? null;
    const sys = snapshots?.system ?? null;
    const act = snapshots?.activity ?? null;
    const pim = snapshots?.pim ?? null;

    const hour = clk ? Number(clk.hours ?? 12) : 12;
    const minute = clk ? Number(clk.minutes ?? 0) : 0;
    const isoDate = clk ? String(clk.isoDate ?? "") : "";
    const curMins = hour * 60 + minute;

    const trackKey = (med && med.hasPlayer && med.playing)
        ? (String(med.title ?? "") + "::" + String(med.artist ?? ""))
        : "";
    const weatherReady = Boolean(wea && wea.available);
    const weatherCode = weatherReady ? Number(wea.weatherCode ?? -1) : -1;

    // Seed baseline on first tick so startup does not replay stale transitions.
    if (!t.seeded) {
        t.seeded = true;
        if (isoDate.length > 0) t.lastHourKey = isoDate + " " + hour;
        t.lastTrackKey = trackKey;
        t.lastWeatherCode = weatherCode;
        return { tracker: t, events: [] };
    }

    const quiet = isQuietHours(cfg.wellness, hour);
    const events = [];

    // ── 1. Clock / Sun / PIM / Late-night ───────────────────────────────────
    if (cfg.clock.enabled && clk) {
        const hourKey = isoDate + " " + hour;
        if (cfg.clock.hourlyChime && !quiet && minute <= 1 && isoDate.length > 0 && t.lastHourKey !== hourKey) {
            t.lastHourKey = hourKey;
            const hhStr = (hour < 10 ? "0" : "") + hour + ":00";
            events.push({
                id: "clock-hourly",
                source: "clock",
                priority: 30,
                layer: cfg.clock.hourlyCallout ? 2 : 1,
                tone: "accent",
                badge: hhStr,
                title: isZh ? ("整点报时 · " + hhStr) : ("Top of the hour · " + hhStr),
                message: isZh
                    ? ("现在是 " + hhStr + "，保持节奏、喝口水放松一下。")
                    : ("It is " + hhStr + ". Take a breath and stay hydrated."),
                slotText: isZh ? (hhStr + " 报时") : (hhStr + " chime"),
                actions: [],
            });
        } else if (minute > 1 && isoDate.length > 0 && t.lastHourKey !== hourKey) {
            t.lastHourKey = hourKey;
        }

        if (cfg.clock.sunEvents && !quiet && weatherReady && isoDate.length > 0) {
            const srMin = parseHHMMMinutes(wea.sunriseTime);
            if (srMin >= 0 && curMins >= srMin && curMins <= srMin + 2 && t.lastSunriseDate !== isoDate) {
                t.lastSunriseDate = isoDate;
                events.push({
                    id: "clock-sunrise",
                    source: "clock",
                    priority: 28,
                    layer: 1,
                    tone: "positive",
                    badge: isZh ? "日出" : "Sunrise",
                    title: isZh ? "太阳升起来啦" : "Sunrise time",
                    message: isZh ? "新的一天开始，早安！" : "Good morning—the sun is up!",
                    slotText: isZh ? "日出啦 ☀" : "Sunrise ☀",
                    actions: [],
                });
            }
            const ssMin = parseHHMMMinutes(wea.sunsetTime);
            if (ssMin >= 0 && curMins >= ssMin && curMins <= ssMin + 2 && t.lastSunsetDate !== isoDate) {
                t.lastSunsetDate = isoDate;
                events.push({
                    id: "clock-sunset",
                    source: "clock",
                    priority: 28,
                    layer: 1,
                    tone: "accent",
                    badge: isZh ? "日落" : "Sunset",
                    title: isZh ? "日落黄昏" : "Sunset time",
                    message: isZh ? "天色渐晚，注意开启室内柔和照明。" : "Sun is setting—turn on cozy ambient lighting.",
                    slotText: isZh ? "日落啦 🌇" : "Sunset",
                    actions: [],
                });
            }
        }

        if (cfg.clock.pimReminders && pim && pim.available && Array.isArray(pim.todayEvents)) {
            const leadMs = cfg.clock.pimLeadMinutes * 60 * 1000;
            for (let i = 0; i < pim.todayEvents.length; ++i) {
                const ev = pim.todayEvents[i];
                if (!ev || typeof ev !== "object") continue;
                const startMs = parseEventStartMs(ev, nowMs);
                const diff = startMs - nowMs;
                if (diff > 0 && diff <= leadMs) {
                    // A recurring series shares its ID across dates and reschedules.
                    const evKey = String(ev.id ?? ev.uid ?? ev.title ?? ev.summary ?? "") + "@" + startMs;
                    if (t.seenPimKeys[evKey]) continue;
                    t.seenPimKeys[evKey] = startMs;
                    const minsLeft = Math.ceil(diff / 60000);
                    const evTitle = String(ev.title || ev.summary || (isZh ? "日程提醒" : "Upcoming event"));
                    events.push({
                        id: "pim-upcoming",
                        eventTitle: evTitle,
                        startMs,
                        source: "clock",
                        priority: 80,
                        layer: 2,
                        tone: "accent",
                        badge: isZh ? (minsLeft + "m 后") : ("In " + minsLeft + "m"),
                        title: isZh ? "临近日程提醒" : "Upcoming Event",
                        message: isZh
                            ? ("「" + evTitle + "」将在 " + minsLeft + " 分钟后开始。")
                            : (evTitle + " starts in " + minsLeft + " min."),
                        slotText: isZh ? ("日程: " + evTitle) : ("Soon: " + evTitle),
                        actions: [
                            { id: "open-calendar", label: isZh ? "打开日历" : "Open Calendar", tone: "accent" },
                            { id: "dismiss", label: isZh ? "知道了" : "Got it", tone: "neutral" },
                        ],
                    });
                }
            }
        }

        const uptimeSec = act ? Number(act.todayUptimeSeconds ?? 0) : 0;
        const isLate = hour >= cfg.clock.lateNightHour || hour < 5;
        if (cfg.clock.lateNightAlert && (isLate || uptimeSec >= 10800)
                && (nowMs - t.lastLateNightMs >= 60 * 60 * 1000)) {
            t.lastLateNightMs = nowMs;
            events.push({
                id: "clock-latenight",
                source: "clock",
                priority: 50,
                layer: isLate ? 2 : 1,
                tone: "warning",
                badge: isZh ? (isLate ? "夜深了" : "久坐") : (isLate ? "Late" : "Uptime"),
                title: isZh ? (isLate ? "夜深了，早点休息哦" : "亮屏时间有点长啦") : (isLate ? "It's getting late" : "Long session"),
                message: isZh
                    ? (isLate ? "已经很晚了，收尾后让眼睛和身体好好睡一觉。" : "今天已连续使用电脑较久，记得起身伸展休息。")
                    : (isLate ? "Consider wrapping up soon so your eyes can rest." : "You've been active a while—stretch and hydrate!"),
                slotText: isZh ? (isLate ? "早点睡 zZ" : "记得休息") : (isLate ? "Sleepy zZ" : "Take a break"),
                actions: isLate ? [{ id: "dismiss", label: isZh ? "再肝一会儿" : "Dismiss", tone: "neutral" }] : [],
            });
        }
    }

    // ── 2. Music (MPRIS) ────────────────────────────────────────────────────
    if (cfg.music.enabled && med && med.hasPlayer && med.playing && trackKey.length > 0) {
        if (trackKey !== t.lastTrackKey) {
            if (t.trackPendingKey !== trackKey) {
                t.trackPendingKey = trackKey;
                t.trackPendingSinceMs = nowMs;
            } else if (nowMs - t.trackPendingSinceMs >= 1500) {
                t.lastTrackKey = trackKey;
                t.trackPendingKey = "";
                const title = String(med.title || (isZh ? "未知曲目" : "Unknown Track"));
                const artist = String(med.artist || "");
                t.skipTimestamps.push(nowMs);
                t.skipTimestamps = t.skipTimestamps.filter(ts => nowMs - ts <= 25000);

                if (cfg.music.rapidSkipEasterEgg && t.skipTimestamps.length >= 5
                        && (nowMs - t.lastRapidSkipMs >= 10 * 60 * 1000)) {
                    t.lastRapidSkipMs = nowMs;
                    t.skipTimestamps = [];
                    events.push({
                        id: "music-rapid-skip",
                        source: "music",
                        priority: 35,
                        layer: 1,
                        tone: "neutral",
                        badge: "♫",
                        title: isZh ? "挑花眼啦？" : "Track hunting?",
                        message: isZh ? "连切好几首啦，祝你找到最合拍的那一首~" : "Lots of skips—hope you land on the right vibe!",
                        slotText: isZh ? "挑歌中 ♪" : "Searching ♪",
                        actions: [],
                    });
                } else {
                    events.push({
                        id: "music-track",
                        source: "music",
                        priority: 25,
                        layer: (!quiet && cfg.music.trackChangeCallout) ? 2 : 1,
                        tone: "accent",
                        badge: "♫",
                        title: isZh ? "正在播放" : "Now Playing",
                        message: artist.length > 0 ? (title + " — " + artist) : title,
                        slotText: "♫ " + title,
                        durationMs: 3500,
                        actions: cfg.music.trackChangeCallout ? [
                            { id: "toggle-music", label: isZh ? "暂停" : "Pause", tone: "neutral" },
                            { id: "next-track", label: isZh ? "下一首" : "Next", tone: "accent", keepOpen: true },
                        ] : [],
                    });
                }
            }
        } else {
            t.trackPendingKey = "";
        }
    } else {
        t.trackPendingKey = "";
        if (!med || !med.playing) t.lastTrackKey = "";
    }

    // ── 3. Weather ──────────────────────────────────────────────────────────
    if (cfg.weather.enabled && weatherReady) {
        if (cfg.weather.weatherChangeAlert && weatherCode >= 0 && t.lastWeatherCode >= 0
                && !isPrecipCode(t.lastWeatherCode) && isPrecipCode(weatherCode)
                && (nowMs - t.lastWeatherAlertMs >= 2 * 60 * 60 * 1000)) {
            t.lastWeatherAlertMs = nowMs;
            const cond = String(wea.conditionText || (isZh ? "有降水" : "Precipitation"));
            events.push({
                id: "weather-precip",
                source: "weather",
                priority: 72,
                layer: 2,
                tone: "accent",
                badge: isZh ? "变天" : "Weather",
                title: isZh ? ("开始「" + cond + "」啦") : ("Weather shifted: " + cond),
                message: isZh ? "出门别忘了带伞，注意防滑保暖哦。" : "Looks wet outside—grab an umbrella if heading out.",
                slotText: isZh ? ("下雨撑伞: " + cond) : cond,
                actions: [
                    { id: "open-weather", label: isZh ? "打开天气" : "Open Weather", tone: "accent" },
                    { id: "dismiss", label: isZh ? "知道了" : "Got it", tone: "neutral" },
                ],
            });
        }
        t.lastWeatherCode = weatherCode;

        const tempNum = parseNumericTemp(wea);
        // The limits are in Celsius. Tell the reading in the user's unit.
        const fahrenheit = wea.units === "imperial";
        const tempC = fahrenheit && tempNum !== null ? (tempNum - 32) * 5 / 9 : tempNum;
        if (cfg.weather.tempExtremeAlert && tempNum !== null && isoDate.length > 0) {
            if (t.lastExtremeDate !== isoDate) {
                t.lastExtremeDate = isoDate;
                t.extremeCountToday = 0;
            }
            const isHot = tempC >= cfg.weather.highTempC;
            const isCold = tempC <= cfg.weather.lowTempC;
            const reading = Math.round(tempNum) + (fahrenheit ? "°F" : "°C");
            if ((isHot || isCold) && t.extremeCountToday === 0) {
                t.extremeCountToday = 1;
                events.push({
                    id: "weather-extreme",
                    source: "weather",
                    priority: 64,
                    layer: 2,
                    tone: "warning",
                    badge: String(wea.temperatureText || (Math.round(tempNum) + "°")),
                    title: isZh ? (isHot ? "户外高温提醒" : "户外低温提醒") : (isHot ? "High Heat Alert" : "Cold Weather Alert"),
                    message: isZh
                        ? (isHot ? ("室外已达 " + reading + "，外出注意防晒补水。") : ("室外仅 " + reading + "，注意添衣防寒。"))
                        : (isHot ? ("Outside temperature is " + reading + "—stay cool and hydrated.") : ("Outside temperature is " + reading + "—dress warmly.")),
                    slotText: isZh ? (isHot ? "外面好热" : "注意保暖") : (isHot ? "Hot outside" : "Chilly outside"),
                    actions: [{ id: "open-weather", label: isZh ? "查看天气" : "Weather", tone: "accent" }],
                });
            }
        }

        if (cfg.weather.dailyBriefing && !quiet && isoDate.length > 0 && t.lastBriefingDate !== isoDate) {
            t.lastBriefingDate = isoDate;
            const city = String(wea.locationName || "");
            const summary = (city.length > 0 ? city + " " : "")
                + String(wea.conditionText || "") + " " + String(wea.temperatureText || "");
            events.push({
                id: "weather-briefing",
                source: "weather",
                priority: 22,
                layer: 1,
                tone: "neutral",
                badge: String(wea.conditionSymbol || "☀"),
                title: isZh ? "今日天气简报" : "Today's Weather",
                message: summary.trim(),
                slotText: summary.trim(),
                actions: [],
            });
        }
    }

    // ── 4. System Monitor ───────────────────────────────────────────────────
    if (cfg.system.enabled && sys) {
        const tempC = Number(sys.temperatureMilliC ?? -1) >= 0
            ? Math.round(Number(sys.temperatureMilliC) / 1000) : -1;
        const cpuPct = Math.round(Math.max(0, Math.min(1, Number(sys.cpuUsage ?? 0))) * 100);
        const memPct = Number(sys.memoryTotalBytes ?? 0) > 0
            ? Math.round(Math.max(0, Math.min(1, Number(sys.memoryUsedBytes) / Number(sys.memoryTotalBytes))) * 100) : 0;
        const diskPct = Number(sys.diskTotalBytes ?? 0) > 0
            ? Math.round(Math.max(0, Math.min(1, Number(sys.diskUsedBytes) / Number(sys.diskTotalBytes))) * 100) : 0;

        const isHot = (tempC >= cfg.system.tempThresholdC) || (cpuPct >= cfg.system.cpuThresholdPct);
        if (cfg.system.thermalAlert && nowMs >= t.mutedThermalUntilMs) {
            if (isHot) {
                t.coolDownSinceMs = 0;
                if (t.highLoadSinceMs === 0) t.highLoadSinceMs = nowMs;
                const sustainedMs = cfg.system.cpuSustainSeconds * 1000;
                if ((nowMs - t.highLoadSinceMs >= sustainedMs)
                        && (nowMs - t.lastThermalAlertMs >= 10 * 60 * 1000)) {
                    t.lastThermalAlertMs = nowMs;
                    t.thermalAlertActive = true;
                    events.push({
                        id: "system-thermal",
                        source: "system",
                        priority: 85,
                        layer: 2,
                        tone: "warning",
                        badge: tempC >= 0 ? (tempC + "°C") : ("CPU " + cpuPct + "%"),
                        title: isZh ? "主机有点发烫啦" : "System Running Hot",
                        message: isZh
                            ? ("CPU " + cpuPct + "%" + (tempC >= 0 ? (" · 温度 " + tempC + "°C") : "") + "，小伴正在擦汗，看看是否有后台高占用进程。")
                            : ("CPU " + cpuPct + "%" + (tempC >= 0 ? (" · " + tempC + "°C") : "") + ". Sustained heavy load detected."),
                        slotText: isZh ? "主机发烫!" : "Running hot!",
                        actions: [
                            { id: "mute-thermal-30m", label: isZh ? "30 分钟不再提示" : "Mute 30m", tone: "neutral" },
                            { id: "dismiss", label: isZh ? "知道了" : "OK", tone: "warning" },
                        ],
                    });
                }
            } else {
                t.highLoadSinceMs = 0;
                if (t.thermalAlertActive && cfg.system.coolDownReport
                        && (tempC < 0 || tempC <= cfg.system.coolDownTempC) && cpuPct < 55) {
                    if (t.coolDownSinceMs === 0) t.coolDownSinceMs = nowMs;
                    else if (nowMs - t.coolDownSinceMs >= 10000) {
                        t.thermalAlertActive = false;
                        t.coolDownSinceMs = 0;
                        events.push({
                            id: "system-cooldown",
                            source: "system",
                            priority: 26,
                            layer: 1,
                            tone: "positive",
                            badge: tempC >= 0 ? (tempC + "°C") : "Cool",
                            title: isZh ? "凉快下来啦" : "Cooled Down",
                            message: isZh ? "系统负载与温度已经回落到舒适区。" : "System temperature and CPU load are back to normal.",
                            slotText: isZh ? "凉快啦~" : "Cooled down",
                            actions: [],
                        });
                    }
                } else {
                    t.coolDownSinceMs = 0;
                }
            }
        }

        if (memPct >= cfg.system.memThresholdPct && (nowMs - t.lastMemAlertMs >= 60 * 60 * 1000)) {
            t.lastMemAlertMs = nowMs;
            events.push({
                id: "system-memory",
                source: "system",
                priority: 75,
                layer: 2,
                tone: "warning",
                badge: "RAM " + memPct + "%",
                title: isZh ? "内存占用偏高" : "High Memory Usage",
                message: isZh
                    ? ("当前内存占用已达 " + memPct + "%，注意保存工作防止卡顿。")
                    : ("Memory usage reached " + memPct + "%. Consider closing unused tabs."),
                slotText: "RAM " + memPct + "%",
                actions: [{ id: "dismiss", label: isZh ? "知道了" : "Got it", tone: "neutral" }],
            });
        }

        if (diskPct >= cfg.system.diskThresholdPct && (nowMs - t.lastDiskAlertMs >= 60 * 60 * 1000)) {
            t.lastDiskAlertMs = nowMs;
            events.push({
                id: "system-disk",
                source: "system",
                priority: 76,
                layer: 2,
                tone: "warning",
                badge: "Disk " + diskPct + "%",
                title: isZh ? "磁盘空间告急" : "Low Disk Space",
                message: isZh
                    ? ("系统磁盘使用率已达 " + diskPct + "%，建议清理缓存或临时文件。")
                    : ("Disk usage is at " + diskPct + "%. Consider freeing some space."),
                slotText: "Disk " + diskPct + "%",
                actions: [{ id: "dismiss", label: isZh ? "知道了" : "Got it", tone: "neutral" }],
            });
        }
    }

    events.sort((a, b) => b.priority - a.priority);
    return { tracker: t, events };
}
