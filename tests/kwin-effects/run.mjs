import assert from "node:assert/strict";
import { test } from "node:test";
import {
    CONFIRM_DELAY_MS,
    MAX_RETRIES,
    RECOVERY_DELAY_MS,
    RETRY_DELAY_MS,
    createKWinEffectsProbe,
} from "../../shell/desktop/modules/common/KWinEffectsProbe.mjs";

function createHarness() {
    const requests = [];
    const timers = new Map();
    const states = [];
    const warnings = [];
    const notifications = [];
    let nextTimer = 1;
    let connected = true;

    const probe = createKWinEffectsProbe({
        requestStatus(callback) {
            requests.push(callback);
        },
        schedule(callback, delay) {
            const handle = nextTimer++;
            timers.set(handle, { callback, delay });
            return handle;
        },
        cancelSchedule(handle) {
            timers.delete(handle);
        },
        isConnected() {
            return connected;
        },
        onStateChanged(state) {
            states.push(state);
        },
        onWarn() {
            warnings.push(true);
        },
        notify(done) {
            notifications.push(done);
        },
    });

    function reply(index, result, ok = true) {
        assert.ok(requests[index], `expected request ${index}`);
        requests[index]({ ok, result });
    }

    function replyLast(result, ok = true) {
        assert.ok(requests.length > 0, "expected a pending probe request");
        requests.at(-1)({ ok, result });
    }

    function fireTimer(delay) {
        for (const [handle, timer] of timers) {
            if (timer.delay !== delay)
                continue;
            timers.delete(handle);
            timer.callback();
            return true;
        }
        return false;
    }

    function pendingDelays() {
        return [...timers.values()].map(timer => timer.delay);
    }

    function setConnected(value) {
        connected = value;
    }

    return {
        probe,
        requests,
        timers,
        states,
        warnings,
        notifications,
        reply,
        replyLast,
        fireTimer,
        pendingDelays,
        setConnected,
    };
}

const unavailable = { available: false };
const unsupported = { available: true, glassLoaded: false, glassSupported: false };

function confirmFallback(harness) {
    harness.probe.refresh();
    harness.replyLast(unsupported);
    assert.deepEqual(harness.pendingDelays(), [CONFIRM_DELAY_MS],
        "the first unsupported answer must be confirmed");
    assert.equal(harness.fireTimer(CONFIRM_DELAY_MS), true);
    harness.replyLast(unsupported);
}

function runRecoveryCycle(harness) {
    assert.equal(harness.fireTimer(RECOVERY_DELAY_MS), true,
        "an active fallback must schedule a recovery probe");
    harness.replyLast(unsupported);
    assert.equal(harness.fireTimer(CONFIRM_DELAY_MS), true);
    harness.replyLast(unsupported);
}

test("disabled and partially supported states never paint the fallback", () => {
    const cases = [
        [true, true],
        [true, false],
        [false, true],
    ];

    for (const [loaded, supported] of cases) {
        const harness = createHarness();
        harness.probe.refresh();
        harness.replyLast({
            available: true,
            glassLoaded: loaded,
            glassSupported: supported,
        });

        assert.deepEqual(harness.states.at(-1), {
            checked: true,
            glassLoaded: loaded,
            glassSupported: supported,
            glassFallbackActive: false,
        });
        assert.equal(harness.warnings.length, 0,
            "only an unavailable plugin warns");
        assert.equal(harness.notifications.length, 0,
            "only an unavailable plugin notifies");
        assert.equal(harness.timers.size, 0,
            "a healthy or deliberately disabled effect does not poll");
    }
});

test("unsupported glass publishes the fallback only after confirmation", () => {
    const harness = createHarness();
    harness.probe.refresh();
    harness.replyLast(unsupported);

    assert.equal(harness.states.length, 0,
        "a startup race must not repaint every surface immediately");
    assert.deepEqual(harness.pendingDelays(), [CONFIRM_DELAY_MS]);

    harness.fireTimer(CONFIRM_DELAY_MS);
    harness.replyLast(unsupported);

    assert.deepEqual(harness.states.at(-1), {
        checked: true,
        glassLoaded: false,
        glassSupported: false,
        glassFallbackActive: true,
    });
    assert.equal(harness.warnings.length, 1);
    assert.equal(harness.notifications.length, 1);
    assert.deepEqual(harness.pendingDelays(), [RECOVERY_DELAY_MS]);
});

test("malformed status replies never confirm an unavailable effect", () => {
    for (const malformed of [
        { available: true },
        { available: true, glassLoaded: false },
        { available: true, glassLoaded: "false", glassSupported: false },
    ]) {
        const harness = createHarness();
        harness.probe.refresh();
        harness.replyLast(unsupported);
        assert.equal(harness.fireTimer(CONFIRM_DELAY_MS), true);
        harness.replyLast(malformed);

        assert.equal(harness.states.length, 0);
        assert.equal(harness.warnings.length, 0);
        assert.equal(harness.notifications.length, 0);
        assert.deepEqual(harness.pendingDelays(), [RETRY_DELAY_MS]);
    }
});

test("a confirmation that recovers leaves the compositor material active", () => {
    const harness = createHarness();
    harness.probe.refresh();
    harness.replyLast(unsupported);
    assert.equal(harness.fireTimer(CONFIRM_DELAY_MS), true);
    harness.replyLast({
        available: true,
        glassLoaded: true,
        glassSupported: true,
    });

    assert.deepEqual(harness.states.at(-1), {
        checked: true,
        glassLoaded: true,
        glassSupported: true,
        glassFallbackActive: false,
    });
    assert.equal(harness.warnings.length, 0);
    assert.equal(harness.notifications.length, 0);
    assert.equal(harness.timers.size, 0);
});

test("a stale reply cannot overwrite a newer probe result", () => {
    const harness = createHarness();
    harness.probe.refresh();
    harness.probe.refresh();
    assert.equal(harness.requests.length, 2);

    harness.reply(1, {
        available: true,
        glassLoaded: true,
        glassSupported: true,
    });
    harness.reply(0, unsupported);

    assert.equal(harness.states.length, 1);
    assert.equal(harness.states[0].glassFallbackActive, false);
    assert.equal(harness.timers.size, 0);
});

test("disconnect cancels confirmation and ignores an in-flight reply", () => {
    const harness = createHarness();
    harness.probe.refresh();
    harness.reply(0, unsupported);
    assert.equal(harness.timers.size, 1);
    const confirmation = [...harness.timers.values()][0];

    harness.probe.disconnect();
    confirmation.callback();

    assert.equal(harness.timers.size, 0);
    assert.equal(harness.requests.length, 1);
    assert.equal(harness.states.length, 0);

    const inFlight = createHarness();
    inFlight.probe.refresh();
    inFlight.probe.disconnect();
    inFlight.reply(0, unsupported);

    assert.equal(inFlight.states.length, 0);
    assert.equal(inFlight.timers.size, 0);
});

test("an unavailable daemon retries a bounded number of times and stays optimistic", () => {
    const harness = createHarness();
    harness.probe.refresh();

    for (let attempt = 0; attempt <= MAX_RETRIES; ++attempt) {
        harness.replyLast(unavailable);
        if (attempt < MAX_RETRIES)
            assert.equal(harness.fireTimer(RETRY_DELAY_MS), true);
    }

    assert.equal(harness.requests.length, 1 + MAX_RETRIES);
    assert.equal(harness.states.length, 0);
    assert.equal(harness.timers.size, 0);
    assert.deepEqual(harness.probe.snapshot(), {
        checked: false,
        glassLoaded: true,
        glassSupported: true,
        glassFallbackActive: false,
    });
});

test("a pending or successful notification is never duplicated", () => {
    const harness = createHarness();
    confirmFallback(harness);
    assert.equal(harness.notifications.length, 1);

    runRecoveryCycle(harness);
    assert.equal(harness.notifications.length, 1,
        "a pending notification must not be sent twice");

    harness.notifications[0](true);
    runRecoveryCycle(harness);
    assert.equal(harness.notifications.length, 1,
        "a successful notification is final for this Shell session");
    assert.equal(harness.warnings.length, 1);
});

test("a failed notification is retried by a later recovery probe", () => {
    const harness = createHarness();
    confirmFallback(harness);
    harness.notifications[0](false);

    runRecoveryCycle(harness);
    assert.equal(harness.notifications.length, 2);
    assert.equal(harness.warnings.length, 1);

    harness.notifications[1](true);
    runRecoveryCycle(harness);
    assert.equal(harness.notifications.length, 2);
});

test("an active fallback keeps polling after unavailable recovery probes", () => {
    const harness = createHarness();
    confirmFallback(harness);
    assert.equal(harness.fireTimer(RECOVERY_DELAY_MS), true);

    for (let attempt = 0; attempt <= MAX_RETRIES; ++attempt) {
        harness.replyLast(unavailable);
        if (attempt < MAX_RETRIES)
            assert.equal(harness.fireTimer(RETRY_DELAY_MS), true);
    }

    assert.deepEqual(harness.pendingDelays(), [RECOVERY_DELAY_MS]);
    assert.equal(harness.states.at(-1).glassFallbackActive, true);
});

test("the fallback clears when runtime recovery reports glass again", () => {
    const harness = createHarness();
    confirmFallback(harness);
    assert.equal(harness.fireTimer(RECOVERY_DELAY_MS), true);
    harness.replyLast({
        available: true,
        glassLoaded: true,
        glassSupported: true,
    });

    assert.deepEqual(harness.states.at(-1), {
        checked: true,
        glassLoaded: true,
        glassSupported: true,
        glassFallbackActive: false,
    });
    assert.equal(harness.timers.size, 0);
});

test("refresh does nothing while the platform is disconnected", () => {
    const harness = createHarness();
    harness.setConnected(false);
    harness.probe.refresh();

    assert.equal(harness.requests.length, 0);
    assert.equal(harness.states.length, 0);
    assert.equal(harness.timers.size, 0);
});

test("a reconnect probes again after a disconnect", () => {
    const harness = createHarness();
    harness.setConnected(false);
    harness.probe.refresh();
    harness.probe.disconnect();
    assert.equal(harness.requests.length, 0);

    harness.setConnected(true);
    harness.probe.refresh();
    assert.equal(harness.requests.length, 1);
    harness.replyLast({
        available: true,
        glassLoaded: true,
        glassSupported: true,
    });

    assert.deepEqual(harness.states.at(-1), {
        checked: true,
        glassLoaded: true,
        glassSupported: true,
        glassFallbackActive: false,
    });
});

test("a cancelled confirmation timer cannot start a stale probe", () => {
    const harness = createHarness();
    harness.probe.refresh();
    harness.replyLast(unsupported);
    assert.equal(harness.timers.size, 1);
    const stale = [...harness.timers.values()][0].callback;

    harness.probe.refresh();
    assert.equal(harness.timers.size, 0);
    stale();

    assert.equal(harness.requests.length, 2,
        "the cancelled timer must not issue another request");
    assert.equal(harness.timers.size, 0);
});
