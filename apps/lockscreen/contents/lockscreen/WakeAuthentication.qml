/*
    SPDX-FileCopyrightText: 2026 KOS
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

// User activity may arrive after the load-time start was refused, or after a
// noninteractive PAM conversation timed out while the password prompt stayed
// alive. Retry only in response to activity; never keep a camera polling.
//
// This also decides when a password may be sent. respond() is forwarded
// whether or not PAM is waiting for an answer, and Plasma 6.8 drops one that
// beats the prompt, so a submitted password is held here until the prompt.
Item {
    id: root

    required property var backend
    property bool blocked: false
    property bool unlocked: false
    property var channels: []

    // "none", "prompt" (PAM is waiting for an answer) or "answered" (PAM is
    // checking one). `backend.state` cannot stand in for this: Plasma 6.8 sets
    // it to Authenticating even when its worker process was not ready and
    // nothing was started.
    property string conversation: "none"
    property string pendingSecret: ""

    // Every monitor has its own view of the one authenticator, so the prompt
    // may have been raised before this view existed.
    function begin() {
        if (backend.state === 1 && !backend.busy && (backend.promptForSecret || backend.prompt))
            conversation = "prompt"
        start()
    }

    // Returns how long PAM's failure delay still has to run, 0 if none. A
    // running conversation is left alone: asked again at the prompt, Plasma
    // 6.8.0 to 6.8.3 queue a second authentication behind the first.
    function start() {
        if (unlocked || blocked || conversation !== "none")
            return 0
        const now = Date.now()
        let wait = 0
        for (const state of channels)
            wait = Math.max(wait, state.retryAfter - now)
        if (wait > 0)
            return wait
        if (backend.state !== 1) {
            for (const state of channels)
                state.failed = false
        }
        backend.startAuthenticating()
        return 0
    }

    function submit(secret) {
        if (unlocked)
            return
        pendingSecret = secret
        if (conversation === "prompt")
            deliver()
        else
            start()
    }

    function deliver() {
        if (conversation !== "prompt" || pendingSecret.length === 0)
            return
        const secret = pendingSecret
        pendingSecret = ""
        conversation = "answered"
        backend.respond(secret)
    }

    function forget() {
        pendingSecret = ""
    }

    function promptRaised(text) {
        // Switching authenticators notifies too, with an empty text while idle.
        if (backend.state !== 1 && text.length === 0)
            return
        conversation = "prompt"
        // Not from inside the signal: Plasma 6.8 registers the call it wants
        // answered only after its handlers have returned.
        Qt.callLater(root.deliver)
    }

    function channelState(channel) {
        for (const state of channels) {
            if (state.channel === channel)
                return state
        }
        const state = {channel: channel, failed: false, retryAfter: 0}
        channels.push(state)
        return state
    }

    function request() {
        if (unlocked || blocked || activityTimer.running)
            return
        // Coalesce key/pointer events from one wake without consuming them.
        activityTimer.interval = 50
        activityTimer.start()
    }

    function authenticate() {
        if (unlocked || blocked)
            return
        const now = Date.now()
        // PamAuthenticators::Authenticating is 1. Starting the whole group in
        // that state is a no-op in Plasma 6.7, even if one channel has failed.
        const groupRunning = backend.state === 1
        let wait = start()
        if (groupRunning) {
            for (const state of channels) {
                const channel = state.channel
                if (!state.failed || !channel || channel.busy)
                    continue
                const remaining = state.retryAfter - now
                if (remaining > 0) {
                    wait = wait > 0 ? Math.min(wait, remaining) : remaining
                    continue
                }
                // Leave the password conversation and its pending secret alone.
                state.failed = false
                channel.tryUnlock()
            }
        }
        if (wait > 0) {
            // Complete this user-requested wake after PAM's own delay. A later
            // failure only records state; it cannot schedule another attempt.
            activityTimer.interval = Math.ceil(wait) + 1
            activityTimer.start()
        }
    }

    Timer {
        id: activityTimer
        onTriggered: root.authenticate()
    }

    // Neither the end of the grace period nor a ready worker is announced to
    // the theme, so ask again -- but only while a password is waiting, which
    // the lock screen's idle timer bounds.
    Timer {
        interval: 100
        repeat: true
        running: root.pendingSecret.length > 0 && root.conversation === "none"
            && !root.blocked && !root.unlocked
        onTriggered: root.start()
    }

    Connections {
        target: root.backend

        function onPromptChanged() {
            root.promptRaised(root.backend.prompt)
        }

        function onPromptForSecretChanged() {
            root.promptRaised(root.backend.promptForSecret)
        }

        function onStateChanged() {
            if (root.backend.state !== 1)
                root.conversation = "none"
        }

        function onFailed(kind, channel) {
            if (kind === 0) {
                // One rejection must not spend a second attempt by itself.
                root.conversation = "none"
                root.forget()
            } else if (channel) {
                root.channelState(channel).failed = true
            }
        }

        function onLoginFailedDelayStarted(kind, channel, usecDelay) {
            root.channelState(channel).retryAfter = Date.now() + Math.ceil(usecDelay / 1000)
        }

        function onSucceeded() {
            root.unlocked = true
            root.forget()
            activityTimer.stop()
            root.channels = []
        }
    }
}
