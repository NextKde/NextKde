import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Notifications
import QtQuick
import QtQuick.Effects
import Qt5Compat.GraphicalEffects
import "../../../shared/qml/i18n"
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.notifications
import "../../../Kos/Ui"

// Top-right notification popup. One card per app group (newest on top).
//
// The window anchors top+right+bottom with a fixed bottom margin, so its
// surface size is constant -- it never resizes when cards enter/leave. That
// matters because a Wayland surface resize during the entrance x-slide showed
// up as a visible mid-animation hitch (the compositor's synchronous resize
// landed inside the 200ms slide). A constant surface eliminates it.
//
// The ListModel carries only primitive roles; live Notification objects are
// fetched from groupService by groupKey (see NotificationGroupService --
// ListModel cannot store object arrays).
PanelWindow {
    id: root

    // The transparent notification surface is not an application window.
    WlrLayershell.namespace: "notification"

    required property var groupService
    property int exitDuration: AppearanceTokens.motion.slow.duration
    // Fading in place when a click opens the app is quicker than the slide-out
    // used for expiry, so the card never lingers over the window it raised.
    property int handoffDuration: AppearanceTokens.motion.base.duration

    // Global ceiling on popup auto-expire, in ms. Apps may request longer
    // (Fcitx requests 60000 for its "Wayland 诊断" notice), but no popup is
    // allowed to linger past this. Change this single number to retune.
    readonly property int maxAutoExpireMs: 6000

    // Critical alerts get a doubled slot before retiring into history like
    // everything else (they used to stay until dismissed; the dock badge and
    // the history list own persistence now, so nothing is lost when the
    // banner goes). Criticals also ignore DND and queue-jump to the slot --
    // see NotificationGroupService._applyGroups.
    readonly property int criticalExpireMs: 12000

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    // Fixed surface: top-anchored, enough vertical room for a stack of cards
    // growing downward. The mask keeps empty space click-through.
    anchors { top: true; right: true; bottom: true }
    margins { top: 48; right: 18; bottom: 48 }

    implicitWidth: 350

    readonly property var visibleCards: notificationList.contentItem.children.filter(child =>
        child.notificationBlurRegion !== undefined && child.visible)

    Region {
        id: notificationBlur
        regions: root.visibleCards.map(card => card.notificationBlurRegion)
    }

    BackgroundEffect.blurRegion: (root.visible && root.visibleCards.length > 0
        && AppearanceTokens.surface.usesKwinBlur) ? notificationBlur : null

    // Input geometry is its own declaration. The panel's blurRegion is legacy
    // transport and is null whenever v8 owns the surface (or KWin blur is off),
    // so deriving the mask from it leaves the whole popup click-through.
    Region {
        id: notificationInput
        regions: root.visibleCards.filter(card => !card.removing)
            .map(card => card.notificationInputRegion)
    }

    mask: notificationInput

    ListView {
        id: notificationList
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        model: root.groupService.groupsModel
        spacing: 10
        interactive: false
        clip: true

        // Entrance: opacity + x-slide. Surface size is constant, so no resize
        // lands mid-slide -- the slide stays smooth.
        // motion-exception: retain the existing accelerating entrance; changing its shape is a redesign.
        add: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: AppearanceTokens.motion.slow.duration; easing.type: Easing.InCubic }
                NumberAnimation { property: "x"; from: 120; to: 0; duration: AppearanceTokens.motion.slow.duration; easing.type: Easing.InCubic }
            }
        }
        displaced: Transition {
            NumberAnimation { property: "y"; duration: AppearanceTokens.motion.slow.duration; easing.type: AppearanceTokens.motion.settleCurve }
        }
        removeDisplaced: Transition {
            NumberAnimation { property: "y"; duration: AppearanceTokens.motion.slow.duration; easing.type: AppearanceTokens.motion.settleCurve }
        }

        delegate: Rectangle {
            id: card
            required property var modelData
            required property int index
            readonly property var notificationBlurRegion: panel.blurRegion
            // Clickable outline, independent of the blur transport above.
            readonly property var notificationInputRegion: cardInputUnion
            property bool removing: false
            // True when the card is leaving because its app is being raised:
            // the exit fades in place instead of sliding out.
            property bool handoff: false
            // Side the card leaves through: +1 right (expiry, the close
            // button, a swipe right), -1 left (a swipe left).
            property int exitDirection: 1
            // A horizontal drag on the card body is in progress.
            property bool swiping: false
            enabled: !removing
            ListView.onRemove: {
                removing = true
                ListView.delayRemove = true
                card.startExit()
            }

            Timer {
                id: removingSafetyTimer
                interval: root.exitDuration + 300
                running: card.removing && !card.exiting
                onTriggered: card.startExit()
            }

            // Expiry slides the card out. `to` and `duration` are set by
            // startExit: a swiped card leaves from wherever the finger let
            // go, toward the side it was thrown.
            NumberAnimation {
                id: slideAnimation
                target: card
                property: "x"
                to: notificationList.width + 44
                duration: root.exitDuration
                easing.type: AppearanceTokens.motion.exitCurve
                onFinished: card.ListView.delayRemove = false
            }
            // A swipe released short of the threshold returns to rest.
            NumberAnimation {
                id: settleAnimation
                target: card
                property: "x"
                to: 0
                duration: AppearanceTokens.motion.base.duration
                easing.type: AppearanceTokens.motion.settleCurve
            }
            // Opening the app fades the card away in place and lifts it a touch,
            // so the click reads as handing the notification over to the window
            // that is arriving. Separate from the slide: binding an animation's
            // `property` is not evaluated reliably before start, and a property-
            // less animation finishes immediately and drops the delegate.
            ParallelAnimation {
                id: handoffAnimation
                NumberAnimation {
                    target: card
                    property: "opacity"
                    to: 0
                    duration: root.handoffDuration
                    easing.type: AppearanceTokens.motion.enterCurve
                }
                NumberAnimation {
                    target: card
                    property: "scale"
                    to: 1.04
                    duration: root.handoffDuration
                    easing.type: AppearanceTokens.motion.enterCurve
                }
                onFinished: card.ListView.delayRemove = false
            }
            readonly property bool exiting: slideAnimation.running || handoffAnimation.running
            function startExit() {
                settleAnimation.stop()
                if (card.handoff) {
                    handoffAnimation.start()
                    return
                }
                // The rest of the way out, at the pace of a full exit: a
                // card already dragged most of the way off leaves quickly.
                const distance = notificationList.width + 44
                slideAnimation.to = distance * card.exitDirection
                slideAnimation.duration = Math.max(AppearanceTokens.motion.fast.duration,
                    Math.round(root.exitDuration
                        * Math.min(1, Math.abs(slideAnimation.to - card.x) / distance)))
                slideAnimation.start()
            }

            // ---- swipe to dismiss ----
            // Dragging the card body sideways closes it like the close button
            // does: past a third of the card, or thrown, it leaves toward the
            // side it was dragged; otherwise it settles back. Presses on the
            // close button, the action chips, the reply field and the group
            // header belong to those controls and never start a swipe.
            readonly property real swipeDistanceThreshold: width * 0.35
            function swipeAway(direction) {
                card.swiping = false
                card.exitDirection = direction < 0 ? -1 : 1
                card.close(false)
            }
            function settleBack() {
                card.swiping = false
                if (!card.removing && card.x !== 0)
                    settleAnimation.start()
            }

            readonly property string groupKey: modelData.groupKey
            readonly property int groupCount: modelData.count
            onGroupCountChanged: opener.cancel()
            readonly property bool groupCollapsed: modelData.collapsed
            // Live newest Notification for this group. Depends on
            // sidecarRevision so it re-evaluates when the service rebuilds.
            readonly property var notification: {
                void root.groupService.sidecarRevision
                return root.groupService.latestForKey(card.groupKey)
            }
            // Snapshot of the last visible notification's display fields.
            // When the group is dying (count hits 0 during a dismiss), the
            // live notification is null but the card is still mid-exit-slide.
            // Without this snapshot the card's text collapses to empty and
            // you see a blank shell sliding away. We keep the last good
            // summary/body/appName/icon so the exiting card looks intact.
            property string _lastSummary: ""
            property string _lastBody: ""
            property string _lastAppName: ""
            // Keep raw identity/content, not a resolved old-theme URL.
            property var _lastIcon: ({image: "", appIcon: "", desktopEntry: ""})
            property int _lastUrgency: 1
            onModelDataChanged: card.removing = false
            onNotificationChanged: {
                if (card.notification) {
                    card._lastSummary = card.notification.summary || ""
                    card._lastBody = card.notification.body || ""
                    card._lastAppName = card.notification.appName || ""
                    card._lastUrgency = card.notification.urgency
                    card.removing = false
                }
                // The delegate is reused when a group's newest notification is
                // replaced by a newer one. Without this reset the fresh notice
                // would inherit the previous one's already-elapsed time and
                // vanish almost immediately.
                card._elapsedMs = 0
                card._lastTickAt = 0
            }
            // An update in place keeps the same notification object.
            Connections {
                target: NotificationHistoryService
                function onRenewed(notification) {
                    if (notification !== card.notification) return
                    card._elapsedMs = 0
                    card._lastTickAt = 0
                }
            }
            // Display fields: use live notification, fall back to snapshot
            // when the group is dying (notification null but card visible).
            readonly property string displaySummary: !NotificationPolicyService.showPreview ? I18n.tr("Notification received") : card.notification
                ? (card.notification.summary.length > 0
                    ? card.notification.summary : card.notification.appName)
                : card._lastSummary
            readonly property string displayBody: !NotificationPolicyService.showPreview ? "" : card.notification
                ? card.notification.body : card._lastBody
            readonly property string displayAppName: card.notification
                ? card.notification.appName : card._lastAppName
            readonly property var displayIcon: card.notification
                ? ({image: card.notification.image || "", appIcon: card.notification.appIcon || "",
                    desktopEntry: card.notification.desktopEntry || ""})
                : card._lastIcon
            // Also retain in-place replacements of the live notification's
            // icon fields before that object is dismissed/destroyed.
            onDisplayIconChanged: {
                if (card.notification) card._lastIcon = card.displayIcon
            }
            readonly property bool isCritical: (card.notification
                ? card.notification.urgency : card._lastUrgency) === NotificationUrgency.Critical
            readonly property bool isLow: (card.notification
                ? card.notification.urgency : card._lastUrgency) === NotificationUrgency.Low
            readonly property bool expanded: !card.groupCollapsed && card.groupCount > 1
            readonly property color foregroundColor: AppearanceTokens.content.glassInk()

            // Hover state for pause-on-hover. A HoverHandler (not a MouseArea)
            // so it never steals clicks from the buttons inside the card.
            property bool hovered: false
            HoverHandler {
                onHoveredChanged: {
                    card.hovered = hovered
                    // The expanded action list is a hover-driven interaction:
                    // leaving the card collapses it, so the countdown resumes
                    // instead of waiting for a click nobody promised.
                    if (!hovered)
                        actionRow.expanded = false
                }
            }

            // Auto-expire duration for this card, in ms. Critical
            // notifications get a doubled slot and then retire into history
            // (the dock badge carries the persistence from there); normal
            // cards are capped by root.maxAutoExpireMs.
            readonly property int expireMs: {
                if (card.isCritical)
                    return root.criticalExpireMs
                const n = card.notification
                const requested = (n && n.expireTimeout > 0) ? n.expireTimeout : 7000
                return Math.min(root.maxAutoExpireMs, Math.max(1000, requested))
            }

            width: notificationList.width
            height: Math.floor(content.implicitHeight + 28)
            Behavior on height {
                NumberAnimation { duration: AppearanceTokens.motion.slow.duration; easing.type: AppearanceTokens.motion.settleCurve }
            }
            radius: 28
            color: "transparent"

            // Continuous (superelliptical) corners are the panel's job now: it
            // owns the corner field, the mask and the outline, and publishes the
            // same radius and exponent to the compositor as this surface's
            // shape. The hand-rolled mask this card used to carry is gone with
            // it, along with the child-radius plumbing it needed -- two masks
            // would round the card twice, and the plumbing only existed because
            // a Rectangle could not switch its own circular paint off.

            // Input geometry for this card. It must not come from the glass
            // panel's blurRegion: that is legacy transport and goes null once
            // v8 declares the surface itself, which would leave the popup with
            // an empty mask and no pointer input at all.
            RoundedBlurRegion {
                id: cardInput
                item: card
                radius: card.radius
            }
            // The close button sits inside the top-right corner's curve, and
            // the upper part of its hit area falls outside the rounded
            // outline: a press there went through to the window below. Its
            // whole hit area joins the input region.
            RoundedBlurRegion {
                id: closeInput
                item: closeArea
                radius: 0
            }
            Region {
                id: cardInputUnion
                regions: [cardInput, closeInput]
            }

            // Clicking the card opens the app that sent it; dragging it
            // sideways swipes it away. Declared before the card's visual
            // children so the action buttons, inline reply, close button and
            // group header keep their own presses.
            MouseArea {
                id: openArea
                objectName: "notification-open-area"
                anchors.fill: parent
                cursorShape: card.swiping ? Qt.ClosedHandCursor
                    : opener.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
                preventStealing: true
                // Scene coordinates: the area travels with the card it drags,
                // so its own coordinates would feed the motion back into itself.
                property real pressX: 0
                property real pressY: 0
                property real lastX: 0
                property real lastTime: 0
                // Smoothed horizontal speed, px/ms, for telling a throw from a drag.
                property real velocity: 0
                property bool swipeArmed: false
                // Travelled past the drag threshold in any direction: the
                // release is then a gesture, never a click.
                property bool moved: false
                onPressed: mouse => {
                    const scene = mapToItem(null, mouse.x, mouse.y)
                    pressX = lastX = scene.x
                    pressY = scene.y
                    lastTime = Date.now()
                    velocity = 0
                    moved = false
                    // A card still sliding in (or settling back) is not at
                    // rest; the drag would fight that animation.
                    swipeArmed = Math.abs(card.x) < 0.5 && !card.removing
                }
                onPositionChanged: mouse => {
                    const scene = mapToItem(null, mouse.x, mouse.y)
                    const dx = scene.x - pressX
                    const dy = scene.y - pressY
                    const threshold = Qt.styleHints.startDragDistance
                    if (Math.abs(dx) >= threshold || Math.abs(dy) >= threshold)
                        moved = true
                    if (!swipeArmed || card.removing)
                        return
                    if (!card.swiping) {
                        // Mostly-horizontal travel past the drag threshold
                        // starts the swipe.
                        if (Math.abs(dx) < threshold || Math.abs(dx) < Math.abs(dy))
                            return
                        settleAnimation.stop()
                        card.swiping = true
                    }
                    const now = Date.now()
                    const step = (scene.x - lastX) / Math.max(1, now - lastTime)
                    velocity = velocity * 0.6 + step * 0.4
                    lastX = scene.x
                    lastTime = now
                    card.x = dx
                }
                onReleased: {
                    if (!card.swiping)
                        return
                    const travelled = Math.abs(card.x)
                    const thrown = Math.abs(velocity) > 0.6
                        && Math.sign(velocity) === Math.sign(card.x) && travelled > 24
                    if (travelled > card.swipeDistanceThreshold || thrown)
                        card.swipeAway(card.x)
                    else
                        card.settleBack()
                }
                onCanceled: {
                    if (card.swiping)
                        card.settleBack()
                }
                onClicked: {
                    if (!moved && !opener.busy)
                        opener.open()
                }
            }

            // ---- backgrounds ----
            // Frosted liquid glass backdrop adapting to theme. The urgency
            // tints and the edge accents sit inside it so that the corner mask
            // shapes them too instead of letting their own circular radius
            // disagree with the silhouette.
            LiquidGlassPanel {
                id: panel
                anchors.fill: parent
                radius: card.radius
                cornerExponent: AppearanceTokens.shape.cornerExponent
                blurAnchor: card
                // Text sits directly on this card, so it carries a readable scrim over
                // whatever backdrop it ends up on.
                scrimEnabled: AppearanceTokens.surface.usesBackdrop
                scrimLevel: "balanced"
                baseColor: ThemeService.isDark
                    ? Qt.rgba(0.08, 0.09, 0.12, 0.38)
                    : Qt.rgba(0.95, 0.95, 0.98, 0.55)
                ambientPrimary: WallpaperColorSource.primary
                ambientSecondary: WallpaperColorSource.secondary
                ambientStrength: 0.35 * AppearanceTokens.glass.ambientMultiplier

                Rectangle {
                    anchors.fill: parent
                    radius: panel.contentRadius
                    visible: card.isCritical
                    color: Qt.rgba(0.55, 0.10, 0.08, 0.22)
                }
                Rectangle {
                    anchors.fill: parent
                    radius: panel.contentRadius
                    visible: card.isLow
                    color: ThemeService.isDark
                        ? Qt.rgba(0.04, 0.05, 0.08, 0.12)
                        : Qt.rgba(0, 0, 0, 0.04)
                }
                Rectangle {
                    visible: card.isCritical
                    x: 4; y: panel.contentRadius * 0.5
                    width: 3; height: panel.height - panel.contentRadius
                    radius: 1.5
                    color: Qt.rgba(1.0, 0.27, 0.23, 0.95)
                }
                Rectangle {
                    x: Math.min(panel.width / 2, panel.contentRadius + 2)
                    y: 0.6
                    width: Math.max(0, panel.width - x * 2)
                    height: 1
                    color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06)
                }
            }

            // ---- close + auto-expire ----

            // Close the whole group at once (× button or auto-expire), not
            // just the latest notification -- otherwise a stacked group of N
            // needs N clicks. Single notifications are a group of 1, so this
            // covers both cases. Uses groupKey (stable across rebuilds) rather
            // than card.index (which can drift during a rebuild).
            function close(expired) {
                if (removing)
                    return
                opener.cancel()
                removing = true
                if (expired)
                    root.groupService.expireGroupByKey(card.groupKey)
                else
                    root.groupService.dismissGroupByKey(card.groupKey)
            }

            NotificationOpenController {
                id: opener
                notification: card.notification
                windowService: WindowService
                launcher: DockModelService
                lookupEntry: function(hint) { return AppPresentationService.entryFor(hint) }
                onFinished: function(source, success) {
                    if (source !== card.notification || card.removing)
                        return
                    // Give failures a fresh countdown so the notice remains
                    // available for another action instead of expiring at once.
                    card._elapsedMs = 0
                    card._lastTickAt = 0
                    if (success) {
                        card.handoff = true
                        // A resident notification stays with its sender after
                        // being acted on (that is what resident means), so its
                        // banner retires into history instead of closing it.
                        card.close(source?.resident ?? false)
                    }
                }
                // Nothing to open: the click is the user putting the notice
                // away. It retires into history like an expired banner, so
                // nothing is lost -- a background service's notice used to
                // stay on screen instead, with a fresh countdown, no matter
                // how often it was clicked.
                onNothingToOpen: function(source) {
                    if (source === card.notification && !card.removing)
                        card.close(true)
                }
            }

            // ---- countdown bar ----
            // Drawn as the bottom sliver of the card, above the glass panel so
            // it stays visible. Shown whenever the card has a countdown --
            // criticals included (their doubled drain) -- and hidden once the
            // group is dying.
            Rectangle {
                id: countdownTrack
                visible: card.expireMs > 0
                anchors {
                    left: parent.left; right: parent.right; bottom: parent.bottom
                    leftMargin: card.radius * 0.5
                    rightMargin: card.radius * 0.5
                    bottomMargin: 6
                }
                height: 2
                radius: 1
                color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08)

                Rectangle {
                    radius: parent.radius
                    height: parent.height
                    // Drains left-to-right: the remaining sliver shrinks toward
                    // the left edge as time runs out. Updated every 50ms by the
                    // ticker, so no Behavior is needed -- adding one would lag
                    // the bar behind the real remaining time.
                    width: Math.round(parent.width * card._remainingFraction)
                    anchors.left: parent.left
                    color: ThemeService.isDark
                        ? Qt.rgba(1, 1, 1, 0.55)
                        : Qt.rgba(0, 0, 0, 0.35)
                }
            }

            // ---- auto-expire ----

            // QML's Timer has no `paused` property, and changing any of its
            // properties while running RESETS the elapsed time (documented).
            // So a Timer cannot be paused on hover -- `running: !hovered` would
            // restart the countdown every time the pointer crossed the card.
            //
            // Instead we run a fixed-step ticker and accumulate elapsed time
            // ourselves, using Date.now() so the accumulated value does not
            // drift with frame jitter. Hover simply stops accumulating.
            property real _elapsedMs: 0
            property real _lastTickAt: 0

            readonly property real _remainingMs: Math.max(0, card.expireMs - card._elapsedMs)
            // 1 -> 0, for the bar.
            readonly property real _remainingFraction: card.expireMs > 0
                ? Math.max(0, Math.min(1, card._remainingMs / card.expireMs))
                : 0

            // Ticker only runs while the card is alive AND not hovered. It is
            // deliberately NOT restarted on hover-out with a fresh baseline:
            // _lastTickAt is re-seeded at the top of each onTriggered, so the
            // gap spent hovered is never counted.
            Timer {
                id: expireTicker
                interval: 50
                repeat: true
                running: card.notification !== null && card.expireMs > 0
                    && !card.hovered && !opener.busy && !actionRow.expanded
                    && !card.swiping
                onTriggered: {
                    const now = Date.now()
                    if (card._lastTickAt > 0)
                        card._elapsedMs += now - card._lastTickAt
                    card._lastTickAt = now
                    if (card._remainingMs <= 0)
                        card.close(true)
                }
                // Any stop invalidates the elapsed baseline: a paused gap
                // (hover, opener, an expanded action list) must never be
                // retro-counted when the ticker resumes. onTriggered re-seeds
                // each tick, so this one line covers every stop reason.
                onRunningChanged: if (!running) card._lastTickAt = 0
            }

            // ---- header ----

            Item {
                id: appMark
                width: 34; height: width
                anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 14 }

                GlassText {
                    anchors.centerIn: parent
                    visible: !iconMask.visible
                    text: card.displayAppName.length > 0
                        ? card.displayAppName.slice(0, 1).toUpperCase()
                        : "•"
                    color: card.foregroundColor
                    font { pixelSize: AppearanceTokens.typography.px(16); bold: true }
                }
                Rectangle {
                    id: iconMask
                    anchors.centerIn: parent
                    width: 30; height: width
                    radius: width * 0.30
                    visible: !notificationIcon.usesFallback
                    color: "transparent"
                    // Rectangle.clip doesn't round-corner child Images reliably.
                    // The MultiEffect below crops the mark to the rounded
                    // rectangle; its hidden source is only texture input.
                    NotificationIcon {
                        id: notificationIcon
                        objectName: "notification-popup-icon"
                        anchors.fill: parent
                        image: card.displayIcon.image
                        appIcon: card.displayIcon.appIcon
                        desktopEntry: card.displayIcon.desktopEntry
                        ink: card.foregroundColor
                        visible: false
                    }
                }
                // Rounded app mark without a per-card Qt5 compat layer: the old
                // layer + OpacityMask pair made one card cost 70-160 ms, while
                // MultiEffect shares a single shader. The mask source needs a
                // texture, so the tiny 30 px rectangle keeps its own layer.
                Rectangle {
                    id: iconMaskSource
                    width: iconMask.width
                    height: iconMask.height
                    radius: iconMask.radius
                    color: "white"
                    layer.enabled: true
                    visible: false
                }
                MultiEffect {
                    anchors.fill: iconMask
                    source: notificationIcon
                    maskEnabled: true
                    maskSource: iconMaskSource
                    visible: iconMask.visible
                }
            }

            Rectangle {
                id: countBadge
                visible: card.groupCount > 1
                width: badgeText.implicitWidth + 12
                height: 18 + AppearanceTokens.typography.extra(11); radius: height / 2
                anchors { right: closeButton.left; rightMargin: 8; top: parent.top; topMargin: 15 }
                color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.08)
                GlassText {
                    id: badgeText
                    anchors.centerIn: parent
                    text: card.groupCount
                    color: card.foregroundColor
                    font { pixelSize: AppearanceTokens.typography.px(11); bold: true }
                }
            }

            MouseArea {
                anchors {
                    left: parent.left; top: parent.top
                    right: countBadge.visible ? countBadge.left : closeButton.left
                    bottom: appMark.bottom
                }
                visible: card.groupCount > 1
                cursorShape: Qt.PointingHandCursor
                onClicked: root.groupService.toggleCollapsed(card.index)
            }

            // ---- content ----

            Column {
                id: content
                anchors {
                    left: appMark.right; leftMargin: 10
                    right: closeButton.left; rightMargin: 8
                    top: parent.top; topMargin: 14
                    bottom: parent.bottom; bottomMargin: 14
                }
                spacing: 4

                GlassText {
                    width: parent.width
                    text: card.expanded
                        ? (modelData.appName.length > 0 ? modelData.appName : "Notifications")
                        : card.displaySummary
                    color: card.foregroundColor
                    font { pixelSize: AppearanceTokens.typography.px(14); bold: true }
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                GlassText {
                    width: parent.width
                    visible: !card.expanded && text.length > 0
                    text: card.displayBody
                    color: card.foregroundColor
                    opacity: 1
                    font.pixelSize: AppearanceTokens.typography.px(13)
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                // Expanded: one row per notification, newest first.
                Repeater {
                    model: {
                        void root.groupService.sidecarRevision
                        return card.expanded
                            ? root.groupService.notificationsForKey(card.groupKey).slice().reverse()
                            : []
                    }
                    Item {
                        width: content.width
                        height: Math.max(notifRowText.implicitHeight, 20)
                        visible: card.expanded
                        GlassText {
                            id: notifRowText
                            anchors {
                                left: parent.left
                                right: notifRowClose.left
                                rightMargin: 6
                                verticalCenter: parent.verticalCenter
                            }
                            text: !NotificationPolicyService.showPreview ? I18n.tr("Notification received") : modelData.summary.length > 0
                                ? modelData.summary
                                : (modelData.appName || "")
                            color: card.foregroundColor
                            font { pixelSize: AppearanceTokens.typography.px(13); bold: true }
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                        BundledIcon {
                            id: notifRowClose
                            name: "notification.dismiss"
                            color: card.foregroundColor
                            opacity: notifRowCloseArea.containsMouse ? 0.9 : 0.45
                            size: 14
                            width: 16; height: 16
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            MouseArea {
                                id: notifRowCloseArea
                                anchors.fill: parent
                                anchors.margins: -6
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.groupService.dismissNotification(modelData)
                            }
                        }
                    }
                }

                // Action buttons (collapsed: latest notification). One row: as
                // many buttons as fit beside a "More" chip; the rest expand
                // as full-width rows inside this card -- the iOS long-press
                // pattern, never a floating surface and never a wrapped
                // double-decker row.
                Item {
                    id: actionRow
                    objectName: "notification-actions"
                    width: parent.width
                    // Taller while expanded: the overflow rows stack below
                    // the chip row, and the card's height Behavior grows the
                    // glass with them. 28 chip row + 6 gap + n rows of 32
                    // with 6 between = 28 + 38n.
                    height: 28 + (expanded && split.overflow.length > 0
                        ? 38 * split.overflow.length : 0)
                    visible: !card.expanded
                        && card.notification && card.notification.actions
                        && card.notification.actions.length > 0
                    // The expansion freezes only this card (see the ticker
                    // gate); neighbours keep living their countdowns.
                    property bool expanded: false
                    onSplitChanged: expanded = false
                    onVisibleChanged: if (!visible) expanded = false

                    // Which buttons fit is decided on measured label widths,
                    // so it does not depend on which delegates happen to be
                    // instantiated. TextMetrics shares the chip font.
                    // Recomputed imperatively, never from a binding: setting
                    // labelMetrics.text while a binding reads its
                    // advanceWidth is a self-triggering dependency -- the
                    // binding loop Qt warned about on every banner lifecycle.
                    property var split: ({ shown: [], overflow: [], more: 0 })
                    function recomputeSplit() {
                        const list = card.notification && card.notification.actions
                            ? card.notification.actions : []
                        const available = content.width
                        const next = actionRow._partition(list, available)
                        // Assign only on a real change: a fresh object per
                        // call would reset `expanded` via onSplitChanged on
                        // every recompute.
                        if (JSON.stringify(next) !== JSON.stringify(split))
                            split = next
                    }
                    function _partition(list, available) {
                        if (list.length === 0)
                            return { shown: [], overflow: [], more: 0 }
                        const spacing = 8
                        const chipWidth = label => {
                            labelMetrics.text = label
                            return Math.min(labelMetrics.advanceWidth + 24, available)
                        }
                        const labelOf = a => {
                            const raw = a.text || a.identifier || ""
                            // Some apps send lowercase or alternate-case
                            // action labels; tr() maps the common ones and
                            // falls back to the raw label otherwise.
                            return I18n.tr(raw) || raw
                        }
                        const widths = list.map(a => chipWidth(labelOf(a)))
                        // Measure the wider of the two chip labels so the
                        // chip does not resize when "More" flips to "Collapse".
                        const more = Math.max(chipWidth(I18n.tr("More")),
                            chipWidth(I18n.tr("Collapse")))
                        const natural = widths.reduce((sum, w) => sum + w, 0)
                            + spacing * Math.max(0, widths.length - 1)
                        if (natural <= available)
                            return { shown: list, overflow: [], more: 0 }
                        let used = more, k = 0
                        for (; k < list.length; ++k) {
                            if (used + widths[k] > available)
                                break
                            used += widths[k] + spacing
                        }
                        k = Math.max(1, k)
                        return { shown: list.slice(0, k), overflow: list.slice(k), more: more }
                    }
                    // width follows content (parent.width), so a width change
                    // is the available-space change.
                    onWidthChanged: recomputeSplit()
                    Connections {
                        target: card
                        function onNotificationChanged() { actionRow.recomputeSplit() }
                    }
                    Component.onCompleted: recomputeSplit()

                    TextMetrics {
                        id: labelMetrics
                        font.pixelSize: AppearanceTokens.typography.px(12)
                    }

                    Row {
                        spacing: 8
                        anchors { left: parent.left; top: parent.top }
                        Repeater {
                            model: actionRow.split.shown
                            Rectangle {
                                id: actionBtn
                                height: 28
                                // A single label longer than the card elides
                                // instead of widening its button past the edge.
                                width: Math.min(actionLabel.implicitWidth + 24, content.width)
                                radius: 14
                                color: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                                    ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.04))
                                    : (actionMouse.containsMouse
                                        ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.10))
                                        : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.05)))

                                SelectionHighlight {
                                    objectName: "notification-action-highlight"
                                    anchors.fill: parent
                                    cornerRadius: actionBtn.radius
                                    enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                                    hovered: actionMouse.containsMouse
                                    pressed: actionMouse.pressed
                                    dark: ThemeService.isDark
                                    fillStrength: 0.85
                                }
                                GlassText {
                                    id: actionLabel
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, actionBtn.width - 24)
                                    text: {
                                        const raw = modelData.text || modelData.identifier || ""
                                        return I18n.tr(raw) || raw
                                    }
                                    color: card.foregroundColor
                                    font.pixelSize: AppearanceTokens.typography.px(12)
                                    elide: Text.ElideRight
                                }
                                MouseArea {
                                    id: actionMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        actionRow.expanded = false
                                        opener.cancel()
                                        const resident = card.notification?.resident ?? false
                                        modelData.invoke()
                                        // Acted on: the banner goes. A resident
                                        // notice retires into history (its sender
                                        // keeps it), any other closes.
                                        card.close(resident)
                                    }
                                }
                            }
                        }
                        Rectangle {
                            id: moreBtn
                            visible: actionRow.split.overflow.length > 0
                            height: 28
                            width: actionRow.split.more
                            radius: 14
                            color: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                                ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.04))
                                : (moreMouse.containsMouse
                                    ? (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.10))
                                    : (ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.05)))

                            SelectionHighlight {
                                anchors.fill: parent
                                cornerRadius: moreBtn.radius
                                enabled: AppearanceTokens.surface.selectionHighlightStyle === "glass"
                                hovered: moreMouse.containsMouse
                                pressed: moreMouse.pressed
                                dark: ThemeService.isDark
                                fillStrength: 0.85
                            }
                            GlassText {
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, moreBtn.width - 24)
                                text: actionRow.expanded
                                    ? I18n.tr("Collapse")
                                    : I18n.tr("More")
                                color: card.foregroundColor
                                font.pixelSize: AppearanceTokens.typography.px(12)
                                elide: Text.ElideRight
                            }
                            MouseArea {
                                id: moreMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: actionRow.expanded = !actionRow.expanded
                            }
                        }
                    }

                    // The overflow actions, stacked full-width under the
                    // chip row while expanded: children of the action row
                    // item, never of the chip Row positioner, where anchors
                    // are illegal and the width would never resolve. Rows
                    // are the shared NotificationActionRow (the same visual
                    // the history cards use); this card answers activated
                    // with its own invoke-then-close flow.
                    Column {
                        visible: actionRow.expanded
                        anchors {
                            left: parent.left; right: parent.right
                            top: parent.top; topMargin: 34
                        }
                        spacing: 6
                        Repeater {
                            model: actionRow.split.overflow
                            NotificationActionRow {
                                label: {
                                    const raw = modelData.text || modelData.identifier || ""
                                    return I18n.tr(raw) || raw
                                }
                                textColor: card.foregroundColor
                                onActivated: {
                                    actionRow.expanded = false
                                    opener.cancel()
                                    const resident = card.notification?.resident ?? false
                                    modelData.invoke()
                                    card.close(resident)
                                }
                            }
                        }
                    }
                }

                // Inline reply (collapsed: latest notification).
                Rectangle {
                    width: parent.width
                    height: 34 + AppearanceTokens.typography.extra(13)
                    radius: 8
                    visible: !card.expanded
                        && card.notification && card.notification.hasInlineReply
                    color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.05)
                    TextInput {
                        id: replyInput
                        anchors { fill: parent; margins: 6 }
                        verticalAlignment: Text.AlignVCenter
                        color: card.foregroundColor
                        font.pixelSize: AppearanceTokens.typography.px(13)
                        text: ""
                        GlassText {
                            visible: !replyInput.text && !replyInput.activeFocus
                            text: card.notification
                                ? (card.notification.inlineReplyPlaceholder || "Reply…")
                                : "Reply…"
                            color: ThemeService.isDark ? Qt.rgba(1, 1, 1, 0.40) : Qt.rgba(0, 0, 0, 0.40)
                            font.pixelSize: AppearanceTokens.typography.px(13)
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }
                        onAccepted: {
                            if (text.length > 0 && card.notification) {
                                const resident = card.notification.resident
                                opener.cancel()
                                card.notification.sendInlineReply(text)
                                text = ""
                                // Answered: a resident conversation (KDE Connect
                                // keeps the phone's thread) retires into history.
                                card.close(resident)
                            }
                        }
                    }
                }
            }

            // ---- close button ----

            BundledIcon {
                id: closeButton
                name: "notification.dismiss"
                color: card.foregroundColor
                opacity: closeArea.pressed ? 1 : closeArea.containsMouse ? 0.9 : 0.55
                size: 14
                width: 22; height: 22
                anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 9 }
                MouseArea {
                    id: closeArea
                    objectName: "notification-close-area"
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    // Released, not clicked: a card that is still sliding in, or
                    // moving up after the one above it closed, carries the button
                    // away from a stationary pointer between press and release,
                    // and clicked would silently drop that dismissal. A release
                    // anywhere on the card still counts; dragging off cancels.
                    onReleased: mouse => {
                        const point = mapToItem(card, mouse.x, mouse.y)
                        if (card.contains(point))
                            card.close(false)
                    }
                }
            }
        }
    }
}
