// Pure eye-care & rest rhythm state machine for Dock Buddy.
// Supports configurable focus duration, short break, long break intervals,
// snooze, skip, pause/resume, and countdown ratio computation (1.0 -> 0.0).

export const DEFAULT_TIMER_CONFIG = {
    focusMinutes: 20,
    shortBreakSeconds: 20,
    longBreakInterval: 3,
    longBreakMinutes: 5,
    snoozeMinutes: 5,
    autoStartBreak: false,
    autoLoopFocus: true,
    pauseOnSessionLock: true,
    breakDisplayMode: "center",
};

function clampInt(val, min, max, fallback) {
    const n = Number(val);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, Math.round(n)));
}

export function normalizeTimerConfig(raw) {
    const src = raw && typeof raw === "object" ? raw : {};
    return {
        focusMinutes: clampInt(src.focusMinutes, 1, 180, DEFAULT_TIMER_CONFIG.focusMinutes),
        shortBreakSeconds: clampInt(src.shortBreakSeconds, 10, 600, DEFAULT_TIMER_CONFIG.shortBreakSeconds),
        longBreakInterval: clampInt(src.longBreakInterval, 0, 12, DEFAULT_TIMER_CONFIG.longBreakInterval),
        longBreakMinutes: clampInt(src.longBreakMinutes, 1, 60, DEFAULT_TIMER_CONFIG.longBreakMinutes),
        snoozeMinutes: clampInt(src.snoozeMinutes, 1, 30, DEFAULT_TIMER_CONFIG.snoozeMinutes),
        autoStartBreak: src.autoStartBreak === true,
        autoLoopFocus: src.autoLoopFocus !== false,
        pauseOnSessionLock: src.pauseOnSessionLock !== false,
        breakDisplayMode: src.breakDisplayMode === "callout" ? "callout" : "center",
    };
}

export function isNextBreakLong(config, completedRounds) {
    const cfg = normalizeTimerConfig(config);
    if (cfg.longBreakInterval <= 0) return false;
    return (Math.max(0, Math.floor(Number(completedRounds) || 0)) + 1) >= cfg.longBreakInterval;
}

export function normalizeTimerState(raw, config) {
    const cfg = normalizeTimerConfig(config);
    const src = raw && typeof raw === "object" ? raw : {};
    const validPhases = ["idle", "focus", "breakDue", "shortBreak", "longBreak", "snoozed", "paused"];
    let phase = validPhases.indexOf(String(src.phase ?? "")) >= 0 ? String(src.phase) : "idle";

    // Backward-compatibility migration from v1 settings (`eyeCarePhase`, `eyeCareEndMs`)
    if (phase === "idle" && typeof src.legacyPhase === "string") {
        if (src.legacyPhase === "focus") phase = "focus";
        else if (src.legacyPhase === "break") phase = "shortBreak";
    }

    const completedRounds = clampInt(src.completedRounds, 0, 100, 0);
    const endMs = Number.isFinite(Number(src.endMs)) ? Number(src.endMs) : 0;
    const totalMs = Number.isFinite(Number(src.totalMs)) && Number(src.totalMs) > 0
        ? Number(src.totalMs)
        : (phase === "shortBreak" ? cfg.shortBreakSeconds * 1000
            : phase === "longBreak" ? cfg.longBreakMinutes * 60000
            : phase === "snoozed" ? cfg.snoozeMinutes * 60000
            : cfg.focusMinutes * 60000);
    const remainingMs = Number.isFinite(Number(src.remainingMs)) ? Math.max(0, Number(src.remainingMs)) : 0;
    const pausedFromPhase = typeof src.pausedFromPhase === "string" ? src.pausedFromPhase : "focus";
    const nextBreakIsLong = src.nextBreakIsLong !== undefined
        ? Boolean(src.nextBreakIsLong)
        : isNextBreakLong(cfg, completedRounds);

    return {
        phase,
        endMs,
        totalMs,
        remainingMs,
        pausedFromPhase,
        completedRounds,
        nextBreakIsLong,
    };
}

export function createIdleState(config, completedRounds = 0) {
    const cfg = normalizeTimerConfig(config);
    const rounds = clampInt(completedRounds, 0, 100, 0);
    return {
        phase: "idle",
        endMs: 0,
        totalMs: cfg.focusMinutes * 60000,
        remainingMs: 0,
        pausedFromPhase: "focus",
        completedRounds: rounds,
        nextBreakIsLong: isNextBreakLong(cfg, rounds),
    };
}

export function startFocus(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    const totalMs = cfg.focusMinutes * 60000;
    const rounds = st.phase === "idle" ? 0 : st.completedRounds;
    return {
        phase: "focus",
        endMs: nowMs + totalMs,
        totalMs,
        remainingMs: 0,
        pausedFromPhase: "focus",
        completedRounds: rounds,
        nextBreakIsLong: isNextBreakLong(cfg, rounds),
    };
}

export function startBreak(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    const isLong = isNextBreakLong(cfg, st.completedRounds);
    const totalMs = isLong ? cfg.longBreakMinutes * 60000 : cfg.shortBreakSeconds * 1000;
    return {
        phase: isLong ? "longBreak" : "shortBreak",
        endMs: nowMs + totalMs,
        totalMs,
        remainingMs: 0,
        pausedFromPhase: "focus",
        completedRounds: st.completedRounds,
        nextBreakIsLong: isLong,
    };
}

export function snooze(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    const totalMs = cfg.snoozeMinutes * 60000;
    return {
        phase: "snoozed",
        endMs: nowMs + totalMs,
        totalMs,
        remainingMs: 0,
        pausedFromPhase: "focus",
        completedRounds: st.completedRounds,
        nextBreakIsLong: st.nextBreakIsLong,
    };
}

export function skipBreak(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    const wasLong = st.phase === "longBreak" || (st.phase === "breakDue" && st.nextBreakIsLong);
    const nextRounds = wasLong ? 0 : (st.completedRounds + 1);
    if (cfg.autoLoopFocus) {
        return startFocus(cfg, {
            phase: "focus",
            completedRounds: nextRounds,
        }, nowMs);
    }
    return createIdleState(cfg, nextRounds);
}

export function pause(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    if (st.phase !== "focus" && st.phase !== "shortBreak" && st.phase !== "longBreak" && st.phase !== "snoozed")
        return st;
    return {
        phase: "paused",
        endMs: 0,
        totalMs: st.totalMs,
        remainingMs: Math.max(1000, st.endMs - nowMs),
        pausedFromPhase: st.phase,
        completedRounds: st.completedRounds,
        nextBreakIsLong: st.nextBreakIsLong,
    };
}

export function resume(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    if (st.phase !== "paused") return st;
    const restoredPhase = ["focus", "shortBreak", "longBreak", "snoozed"].indexOf(st.pausedFromPhase) >= 0
        ? st.pausedFromPhase : "focus";
    const rem = Math.max(1000, st.remainingMs);
    return {
        phase: restoredPhase,
        endMs: nowMs + rem,
        totalMs: Math.max(rem, st.totalMs),
        remainingMs: 0,
        pausedFromPhase: "focus",
        completedRounds: st.completedRounds,
        nextBreakIsLong: st.nextBreakIsLong,
    };
}

export function reset(config) {
    return createIdleState(config, 0);
}

export function tick(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    const transitions = [];

    if (st.phase === "focus" || st.phase === "snoozed") {
        if (st.endMs > 0 && nowMs >= st.endMs) {
            const wasSnoozed = st.phase === "snoozed";
            transitions.push(wasSnoozed ? "snoozeEnded" : "focusEnded");
            const isLong = isNextBreakLong(cfg, st.completedRounds);
            if (cfg.autoStartBreak) {
                const next = startBreak(cfg, st, nowMs);
                transitions.push(isLong ? "longBreakStarted" : "shortBreakStarted");
                return { state: next, transitions };
            }
            return {
                state: {
                    phase: "breakDue",
                    endMs: 0,
                    totalMs: isLong ? cfg.longBreakMinutes * 60000 : cfg.shortBreakSeconds * 1000,
                    remainingMs: 0,
                    pausedFromPhase: "focus",
                    completedRounds: st.completedRounds,
                    nextBreakIsLong: isLong,
                },
                transitions,
            };
        }
        return { state: st, transitions };
    }

    if (st.phase === "shortBreak" || st.phase === "longBreak") {
        if (st.endMs > 0 && nowMs >= st.endMs) {
            const wasLong = st.phase === "longBreak";
            transitions.push(wasLong ? "longBreakFinished" : "shortBreakFinished");
            const nextRounds = wasLong ? 0 : (st.completedRounds + 1);
            if (cfg.autoLoopFocus) {
                const next = startFocus(cfg, { phase: "focus", completedRounds: nextRounds }, nowMs);
                transitions.push("nextFocusStarted");
                return { state: next, transitions };
            }
            return { state: createIdleState(cfg, nextRounds), transitions };
        }
        return { state: st, transitions };
    }

    return { state: st, transitions };
}

export function remainingSeconds(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    if (st.phase === "focus" || st.phase === "shortBreak" || st.phase === "longBreak" || st.phase === "snoozed") {
        return Math.max(0, Math.ceil((st.endMs - nowMs) / 1000));
    }
    if (st.phase === "paused") {
        return Math.max(0, Math.ceil(st.remainingMs / 1000));
    }
    if (st.phase === "breakDue") {
        return st.nextBreakIsLong ? cfg.longBreakMinutes * 60 : cfg.shortBreakSeconds;
    }
    return cfg.focusMinutes * 60;
}

// Returns remaining proportion in [0, 1] strictly counting DOWN from 1.0 to 0.0
// so the countdown ring starts full and shrinks counter-clockwise back to 12 o'clock.
export function computeRemainingRatio(config, state, nowMs) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    if (st.phase === "breakDue") return 1.0;
    if (st.phase === "idle") return 0.0;
    const total = Math.max(1000, st.totalMs);
    if (st.phase === "paused") {
        return Math.max(0, Math.min(1, st.remainingMs / total));
    }
    const remMs = Math.max(0, st.endMs - nowMs);
    return Math.max(0, Math.min(1, remMs / total));
}

export function roundProgress(config, state) {
    const cfg = normalizeTimerConfig(config);
    const st = normalizeTimerState(state, cfg);
    const total = cfg.longBreakInterval;
    if (total <= 0) {
        return { completed: st.completedRounds, total: 0, currentRound: st.completedRounds + 1, nextIsLong: false };
    }
    const completed = Math.min(total, st.completedRounds);
    const isBreakActive = st.phase === "breakDue" || st.phase === "shortBreak" || st.phase === "longBreak";
    const currentRound = isBreakActive
        ? Math.min(total, completed + 1)
        : Math.min(total, completed + 1);
    return {
        completed,
        total,
        currentRound,
        nextIsLong: st.nextBreakIsLong,
    };
}
