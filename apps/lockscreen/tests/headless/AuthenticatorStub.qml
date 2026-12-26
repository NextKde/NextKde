// Stands in for the object kscreenlocker_greet injects as `authenticator`.
// Verification only.
//
// It reproduces the parts of PamAuthenticators that decide whether a password
// can reach PAM at all, because that is where this theme can fail with no
// visible symptom:
//
//   - startAuthenticating() is refused outright while the greeter's grace
//     period holds, so a theme that only asks once, at load time, is asking at
//     the one moment it will be turned down;
//   - a conversation is not a prompt. The start request returns first and the
//     prompt arrives later, from a PAM thread (6.7) or a PAM process (6.8);
//   - respond() is forwarded unconditionally by the real object, so an answer
//     nobody is waiting for disappears. The real one cannot report that; the
//     stub counts it instead, which is what turns "the correct password does
//     nothing" into a failing assertion.
//
// Plasma 6.7 and 6.8 disagree about what a start request means, so the stub
// can be either (`plasmaMinor`):
//
//   - 6.7 returns early while `state` is Authenticating, and an answer that
//     beats the prompt waits for it in the PAM thread's event queue;
//   - 6.8 drops such an answer. It also always sets `state` to Authenticating, even
//     if the worker process was not ready and nothing was started, and expects
//     to be asked again. Asked while a prompt is waiting, 6.8.0 to 6.8.3 queue
//     a second authentication.
import QtQml

QtObject {
    id: stub

    signal failed(int kind, var channel)
    signal succeeded()
    signal loginFailedDelayStarted(int kind, var channel, int usecDelay)

    property int plasmaMinor: 8

    property string infoMessage: ""
    property string errorMessage: ""
    property string prompt: ""
    property string promptForSecret: ""
    property bool hadPrompt: false
    property bool busy: false

    // Mirrors PamAuthenticators::AuthenticatorsState.
    readonly property int idle: 0
    readonly property int authenticating: 1

    property int state: 0

    // Raised while the greeter is settling the lock; start requests are
    // refused for as long as it holds.
    property bool graceLocked: true

    // 6.8 only: whether the PAM worker process has reported in yet.
    property bool workerReady: true
    property int promptDelay: 20

    property int startCount: 0
    property int refusedStartCount: 0
    // Starts that reached a conversation which was already running.
    property int duplicateStartCount: 0

    // Only a conversation waiting at its prompt fills this in.
    property string lastResponded: ""
    property int respondCount: 0
    property int droppedRespondCount: 0

    property bool inConversation: false
    property bool awaitingResponse: false
    // 6.7 only: the answer waiting in the PAM thread's event queue.
    property var queuedResponse: null

    property Timer promptTimer: Timer {
        interval: stub.promptDelay
        onTriggered: stub.raisePrompt()
    }

    function reset() {
        promptTimer.stop()
        plasmaMinor = 8
        promptForSecret = ""
        hadPrompt = false
        busy = false
        state = idle
        graceLocked = true
        workerReady = true
        startCount = 0
        refusedStartCount = 0
        duplicateStartCount = 0
        lastResponded = ""
        respondCount = 0
        droppedRespondCount = 0
        inConversation = false
        awaitingResponse = false
        queuedResponse = null
    }

    // A conversation ends with the attempt that ran it, and the real object
    // returns to Idle there -- that is what lets the *next* start request be
    // answered instead of being refused by the state check above.
    onFailed: (kind, channel) => {
        if (kind !== 0)
            return
        promptTimer.stop()
        inConversation = false
        awaitingResponse = false
        queuedResponse = null
        busy = false
        state = idle
    }

    function startAuthenticating() {
        if (graceLocked || (plasmaMinor < 8 && state === authenticating)) {
            refusedStartCount++
            return
        }
        state = authenticating
        if (plasmaMinor >= 8 && (busy || !workerReady))
            return
        if (inConversation) {
            duplicateStartCount++
            return
        }
        startCount++
        inConversation = true
        busy = plasmaMinor >= 8
        promptTimer.restart()
    }

    function raisePrompt() {
        state = authenticating
        inConversation = true
        busy = false
        hadPrompt = true
        // The real object notifies for every prompt, repeated text included.
        if (promptForSecret === "Password: ")
            promptForSecretChanged()
        else
            promptForSecret = "Password: "
        // After the notification, not before: 6.8 registers the call it has to
        // answer only once the signal has returned, so an answer given from
        // inside the handler finds no pending prompt.
        awaitingResponse = true
        if (queuedResponse !== null) {
            const secret = queuedResponse
            queuedResponse = null
            respond(secret)
        }
    }

    function respond(secret) {
        if (!awaitingResponse) {
            if (plasmaMinor < 8 && promptTimer.running) {
                queuedResponse = secret
                return
            }
            droppedRespondCount++
            return
        }
        awaitingResponse = false
        busy = plasmaMinor < 8
        respondCount++
        lastResponded = secret
    }
}
