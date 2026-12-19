// State machine behind KWinEffectsService.
//
// An inactive effect can still be supported (for example, when disabled).
// Only a confirmed inactive and unsupported effect needs the readable QML
// fallback. The status flags do not identify why the effect is unsupported.
// Confirm the first answer before repainting, since KWin may be starting up.

export const CONFIRM_DELAY_MS = 1200;
export const RETRY_DELAY_MS = 3000;
export const MAX_RETRIES = 3;
export const RECOVERY_DELAY_MS = 30000;

export function createKWinEffectsProbe({
    requestStatus,
    schedule,
    cancelSchedule,
    isConnected,
    onStateChanged = () => {},
    onWarn = () => {},
    notify = null,
}) {
    let generation = 0;
    let timerSerial = 0;
    let timerHandle = null;
    let retries = 0;

    let checked = false;
    let glassLoaded = true;
    let glassSupported = true;
    let glassFallbackActive = false;

    let warned = false;
    let notifySerial = 0;
    let notifyPending = false;
    let notified = false;

    function state() {
        return {
            checked,
            glassLoaded,
            glassSupported,
            glassFallbackActive,
        };
    }

    function publish() {
        onStateChanged(state());
    }

    function cancelTimer() {
        if (timerHandle === null)
            return;
        const handle = timerHandle;
        timerHandle = null;
        timerSerial += 1;
        cancelSchedule(handle);
    }

    function arm(callback, delay) {
        cancelTimer();
        const serial = ++timerSerial;
        timerHandle = schedule(() => {
            if (serial !== timerSerial)
                return;
            timerHandle = null;
            callback();
        }, delay);
    }

    function scheduleRecovery() {
        if (!glassFallbackActive || !checked || !isConnected())
            return;
        arm(refresh, RECOVERY_DELAY_MS);
    }

    function reportFallback() {
        if (!warned) {
            warned = true;
            onWarn();
        }
        if (notified || notifyPending || typeof notify !== "function")
            return;

        notifyPending = true;
        const serial = ++notifySerial;
        notify(function(ok) {
            if (serial !== notifySerial || !notifyPending)
                return;
            notifyPending = false;
            if (ok === true)
                notified = true;
        });
    }

    function probe(probeGeneration, confirmation) {
        requestStatus(function(reply) {
            if (probeGeneration !== generation)
                return;

            const result = reply?.result;
            if (!reply?.ok || result?.available !== true
                    || typeof result.glassLoaded !== "boolean"
                    || typeof result.glassSupported !== "boolean") {
                // KWin may still be settling when the Shell appears. Retry a
                // bounded number of times without changing the optimistic
                // state; an older daemon without this operation exhausts the
                // same budget and then stops.
                retries += 1;
                if (retries <= MAX_RETRIES) {
                    arm(() => probe(probeGeneration, confirmation), RETRY_DELAY_MS);
                    return;
                }
                if (glassFallbackActive)
                    scheduleRecovery();
                return;
            }

            retries = 0;
            const loadedNow = result.glassLoaded === true;
            const supportedNow = result.glassSupported === true;

            // The startup probe can race KWin's plugin load. Confirm an
            // unsupported answer once before repainting every surface.
            if (!loadedNow && !supportedNow && !confirmation) {
                arm(() => probe(probeGeneration, true), CONFIRM_DELAY_MS);
                return;
            }

            checked = true;
            glassLoaded = loadedNow;
            glassSupported = supportedNow;
            glassFallbackActive = !loadedNow && !supportedNow;
            publish();

            if (glassFallbackActive) {
                reportFallback();
                scheduleRecovery();
            }
        });
    }

    function refresh() {
        generation += 1;
        cancelTimer();
        retries = 0;
        if (!isConnected())
            return;
        probe(generation, false);
    }

    function disconnect() {
        generation += 1;
        cancelTimer();
        retries = 0;
    }

    return {
        refresh,
        disconnect,
        snapshot: state,
    };
}
