/*
    SPDX-FileCopyrightText: 2026 KOS
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtTest
import "../../contents/lockscreen" as LockScreen

Item {
    id: scene
    width: 1200
    height: 800

    property AuthenticatorStub authenticator: AuthenticatorStub {}
    property QtObject config: QtObject {}
    property var wallpaper: null

    Component {
        id: controllerComponent
        LockScreen.WakeAuthentication { backend: scene.authenticator }
    }

    Component {
        id: channelComponent
        QtObject {
            property bool busy: false
            property int starts: 0
            function tryUnlock() {
                starts++
                busy = true
            }
        }
    }

    Loader {
        id: screen
        anchors.fill: parent
        active: false
        source: "../../contents/lockscreen/LockScreen.qml"
    }

    TestCase {
        name: "LockScreenWake"
        when: windowShown

        property var controller
        property var channel

        function init() {
            authenticator.reset()
            controller = createTemporaryObject(controllerComponent, scene)
            channel = createTemporaryObject(channelComponent, scene)
        }

        function cleanup() {
            screen.active = false
            wait(0)
        }

        function plasmaVersions() {
            return [{tag: "Plasma 6.7", minor: 7}, {tag: "Plasma 6.8", minor: 8}]
        }

        function loadScreen() {
            screen.active = true
            tryCompare(screen, "status", Loader.Ready)
            verify(authenticator.refusedStartCount > 0)
            authenticator.graceLocked = false
            const field = focusField()
            tryCompare(screen.item, "reveal", 1)
            waitForRendering(field)
            return field
        }

        function focusField() {
            const field = findChild(screen.item, "passwordField")
            verify(field !== null)
            field.forceActiveFocus()
            tryCompare(field, "activeFocus", true)
            return field
        }

        function test_keyStartsWithoutPasswordSubmission() {
            loadScreen()
            keyClick(Qt.Key_Shift)
            tryCompare(authenticator, "startCount", 1)
            compare(screen.item.entry, "")
            compare(authenticator.lastResponded, "")
            compare(authenticator.droppedRespondCount, 0)
        }

        function test_clickOnPasswordFieldStartsAuthentication() {
            const field = loadScreen()
            mouseClick(field, field.width / 2, field.height / 2)
            tryCompare(authenticator, "startCount", 1)
            compare(authenticator.lastResponded, "")
        }

        function test_typingAndSubmitPreservePassword() {
            loadScreen()
            keyClick(Qt.Key_A)
            keyClick(Qt.Key_B)
            keyClick(Qt.Key_C)
            compare(screen.item.entry, "abc")
            tryCompare(authenticator, "startCount", 1)
            keyClick(Qt.Key_Return)
            tryCompare(authenticator, "lastResponded", "abc")
            compare(authenticator.droppedRespondCount, 0)
            compare(screen.item.entry, "")
            wait(100)
            compare(authenticator.startCount, 1)
        }

        // Enter can beat the prompt, and Plasma 6.8 drops an answer it has not
        // asked for. The user then had to type the password twice (#521).
        function test_submitBeforePromptIsDelivered_data() { return plasmaVersions() }
        function test_submitBeforePromptIsDelivered(data) {
            authenticator.plasmaMinor = data.minor
            loadScreen()
            screen.item.entry = "abc"
            keyClick(Qt.Key_Return)
            compare(screen.item.entry, "")
            tryCompare(authenticator, "lastResponded", "abc")
            wait(150)
            compare(authenticator.respondCount, 1)
            compare(authenticator.droppedRespondCount, 0)
            compare(authenticator.startCount, 1)
            compare(authenticator.duplicateStartCount, 0)
        }

        // 6.8 reports Authenticating although its worker was not up yet and
        // nothing was started, so `state` alone must not stop the next request.
        function test_submitOutlastsWorkerStartup() {
            authenticator.graceLocked = false
            authenticator.workerReady = false
            screen.active = true
            tryCompare(screen, "status", Loader.Ready)
            focusField()
            compare(authenticator.state, authenticator.authenticating)
            compare(authenticator.startCount, 0)
            screen.item.entry = "abc"
            keyClick(Qt.Key_Return)
            wait(250)
            compare(authenticator.lastResponded, "")
            authenticator.workerReady = true
            tryCompare(authenticator, "lastResponded", "abc")
            compare(authenticator.respondCount, 1)
            compare(authenticator.droppedRespondCount, 0)
        }

        function test_keyStartsAfterWorkerMissedTheFirstRequest() {
            authenticator.graceLocked = false
            authenticator.workerReady = false
            screen.active = true
            tryCompare(screen, "status", Loader.Ready)
            focusField()
            authenticator.workerReady = true
            keyClick(Qt.Key_Shift)
            tryCompare(authenticator, "startCount", 1)
            tryCompare(authenticator, "awaitingResponse", true)
            compare(authenticator.respondCount, 0)
        }

        function test_submitDuringGracePeriodIsDelivered_data() { return plasmaVersions() }
        function test_submitDuringGracePeriodIsDelivered(data) {
            authenticator.plasmaMinor = data.minor
            screen.active = true
            tryCompare(screen, "status", Loader.Ready)
            focusField()
            screen.item.entry = "abc"
            keyClick(Qt.Key_Return)
            wait(150)
            compare(authenticator.startCount, 0)
            authenticator.graceLocked = false
            tryCompare(authenticator, "lastResponded", "abc")
            compare(authenticator.droppedRespondCount, 0)
        }

        // Asking again while a conversation runs queues a second one in 6.8.0
        // to 6.8.3, both at the prompt and while PAM checks the answer.
        function test_activityLeavesRunningConversationAlone() {
            loadScreen()
            keyClick(Qt.Key_Shift)
            tryCompare(authenticator, "awaitingResponse", true)
            keyClick(Qt.Key_Shift)
            wait(150)
            compare(authenticator.duplicateStartCount, 0)
            screen.item.entry = "abc"
            keyClick(Qt.Key_Return)
            tryCompare(authenticator, "lastResponded", "abc")
            keyClick(Qt.Key_Shift)
            wait(150)
            compare(authenticator.startCount, 1)
            compare(authenticator.duplicateStartCount, 0)
        }

        // One theme instance per monitor shares the authenticator, so a view
        // can load after the prompt was raised and never hear about it.
        function test_lateViewAnswersPromptRaisedBeforeIt() {
            authenticator.graceLocked = false
            authenticator.raisePrompt()
            screen.active = true
            tryCompare(screen, "status", Loader.Ready)
            focusField()
            compare(authenticator.duplicateStartCount, 0)
            screen.item.entry = "abc"
            keyClick(Qt.Key_Return)
            tryCompare(authenticator, "lastResponded", "abc")
            compare(authenticator.duplicateStartCount, 0)
            compare(authenticator.droppedRespondCount, 0)
        }

        function test_escapeForgetsPasswordWaitingForPrompt() {
            loadScreen()
            authenticator.workerReady = false
            screen.item.entry = "abc"
            keyClick(Qt.Key_Return)
            wait(100)
            keyClick(Qt.Key_Escape)
            authenticator.workerReady = true
            keyClick(Qt.Key_Shift)
            tryCompare(authenticator, "awaitingResponse", true)
            wait(100)
            compare(authenticator.respondCount, 0)
        }

        // A second password submitted while the first is being checked must not
        // turn one rejection into two attempts.
        function test_rejectionForgetsPasswordWaitingForPrompt() {
            authenticator.graceLocked = false
            controller.submit("first")
            tryCompare(authenticator, "lastResponded", "first")
            controller.submit("second")
            authenticator.failed(0, null)
            controller.request()
            tryCompare(authenticator, "awaitingResponse", true)
            wait(150)
            compare(authenticator.respondCount, 1)
            compare(authenticator.lastResponded, "first")
        }

        function test_escapeDoesNotStartAuthentication() {
            loadScreen()
            screen.item.entry = "partial"
            keyClick(Qt.Key_Escape)
            compare(screen.item.entry, "")
            wait(100)
            compare(authenticator.startCount, 0)
        }

        function test_keyRetriesTimedOutChannelWithoutResettingPassword() {
            loadScreen()
            authenticator.raisePrompt()
            screen.item.entry = "partial password"
            authenticator.failed(2, channel)
            keyClick(Qt.Key_Shift)
            tryCompare(channel, "starts", 1)
            compare(authenticator.startCount, 0)
            compare(screen.item.entry, "partial password")
            keyClick(Qt.Key_Shift)
            wait(100)
            compare(channel.starts, 1)
        }

        function test_retryHonorsPamDelayAndDoesNotPoll() {
            authenticator.state = authenticator.authenticating
            authenticator.loginFailedDelayStarted(2, channel, 350000)
            authenticator.failed(2, channel)
            for (let i = 0; i < 20; ++i)
                controller.request()
            wait(150)
            compare(channel.starts, 0)
            tryCompare(channel, "starts", 1)
            channel.busy = false
            authenticator.failed(2, channel)
            wait(150)
            compare(channel.starts, 1)
            controller.request()
            tryCompare(channel, "starts", 2)
        }

        function test_typingAfterRejectionSurvivesTheRestart() {
            loadScreen()
            keyClick(Qt.Key_X)
            keyClick(Qt.Key_Return)
            tryCompare(authenticator, "lastResponded", "x")
            compare(authenticator.startCount, 1)
            authenticator.failed(0, null)
            compare(screen.item.entry, "")
            keyClick(Qt.Key_A)
            keyClick(Qt.Key_B)
            // Allow the 50 ms activity timer to fire during the rejection delay.
            wait(150)
            compare(authenticator.startCount, 1)
            compare(screen.item.entry, "ab")
            // The conversation for the next attempt starts three seconds later.
            tryCompare(authenticator, "startCount", 2)
            compare(screen.item.entry, "ab")
            keyClick(Qt.Key_C)
            keyClick(Qt.Key_Return)
            tryCompare(authenticator, "lastResponded", "abc")
        }

        function test_idleGroupHonorsPamDelay() {
            authenticator.graceLocked = false
            authenticator.loginFailedDelayStarted(0, null, 350000)
            controller.request()
            wait(150)
            compare(authenticator.startCount, 0)
            tryCompare(authenticator, "startCount", 1)
        }

        function test_runningChannelIsNotRetried() {
            authenticator.state = authenticator.authenticating
            channel.busy = true
            authenticator.failed(2, channel)
            controller.request()
            wait(100)
            compare(channel.starts, 0)
        }

        function test_passwordRejectionDelayBlocksActivity() {
            authenticator.graceLocked = false
            controller.blocked = true
            controller.request()
            wait(100)
            compare(authenticator.startCount, 0)
        }

        function test_submitDuringRejectionDelayWaits() {
            authenticator.graceLocked = false
            controller.blocked = true
            controller.submit("abc")
            wait(150)
            compare(authenticator.startCount, 0)
            controller.blocked = false
            tryCompare(authenticator, "lastResponded", "abc")
            compare(authenticator.respondCount, 1)
        }

        function test_successCancelsPendingWake() {
            authenticator.graceLocked = false
            controller.request()
            authenticator.succeeded()
            wait(100)
            controller.request()
            wait(100)
            compare(authenticator.startCount, 0)
        }
    }
}
