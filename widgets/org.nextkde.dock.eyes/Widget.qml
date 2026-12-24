import QtQuick
import QtQuick.Window
import "BuddyTimerEngine.mjs" as TimerEngine
import "BuddyPhrases.mjs" as Phrases
import "BuddyChatter.mjs" as Chatter
import "BuddyEvents.mjs" as Events

// Peeking Dock companion ("Dock Buddy"): atmospheric mini backdrop scene +
// 4 reactive characters with contextual props (headphones, umbrella, teacup,
// petting hearts), counter-clockwise eye-care countdown ring with long-break
// cycles, custom phrase library, and layered 4-widget event broadcasting.
Item {
    id: root

    property var snapshot: null
    required property var widgetSize
    required property var appearance
    property var host: null
    property var lastActionResult: null

    readonly property int popupOpenDelayMs: 380
    readonly property bool vertical: host ? host.orientation === "vertical" : false
    readonly property bool liveMode: Boolean(host && !host.isPreview)
    readonly property bool hostActive: host ? Boolean(host.active) : true
    readonly property bool dockRevealed: host && host.dockRevealed !== undefined ? Boolean(host.dockRevealed) : true
    readonly property bool sessionLocked: (liveMode && host && host.sessionLocked !== undefined) ? Boolean(host.sessionLocked) : false
    property bool _autoPausedByLock: false
    property bool _reopenOverlayAfterUnlock: false
    readonly property bool _activeVisible: root.visible && (!Window.window || Window.window.visible)
    readonly property bool material: appearance ? appearance.style === "material" : false
    readonly property bool isZh: String(appearance && appearance.locale ? appearance.locale : "").toLowerCase().startsWith("zh")
    readonly property string langCode: isZh ? "zh-CN" : "en"
    readonly property bool isDark: Boolean(appearance && appearance.isDark)
    readonly property var pal: material && appearance && appearance.palette ? appearance.palette : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? "#1e293b")
        : (appearance && appearance.foreground ? appearance.foreground : "white")
    readonly property color subInk: material
        ? (pal.onSurfaceVariant ?? "#64748b")
        : Qt.rgba(ink.r, ink.g, ink.b, 0.75)
    readonly property color accentCol: material
        ? (pal.primary ?? "#2563eb")
        : "#0a84ff"
    readonly property color chipBg: material
        ? (pal.surfaceContainerHigh ?? Qt.rgba(ink.r, ink.g, ink.b, 0.10))
        : Qt.rgba(0, 0, 0, isDark ? 0.34 : 0.20)

    // ── Reactive host settings & live telemetry (avoid ?. on var host) ───
    readonly property var hostSettings: (host && host.settings) ? host.settings : ({})
    readonly property string skin: String(
        hostSettings.skin !== undefined && hostSettings.skin !== null
            ? hostSettings.skin
            : (snapshot && snapshot.skin ? snapshot.skin : "cat")
    )
    readonly property bool personalityEnabled: hostSettings.personalityEnabled !== false
    readonly property string doubleClickAction: {
        const raw = String(hostSettings.doubleClickAction ?? "")
        if (raw === "toggleTimer" || raw === "healthTip") return raw
        return "chatter"
    }
    readonly property bool muted: hostSettings.muted === true
    readonly property bool soundEnabled: hostSettings.soundEnabled !== false
    readonly property bool systemNotifyFallback: hostSettings.systemNotifyFallback !== false
    readonly property int tipTriggerSeq: Number(hostSettings.tipTriggerSeq ?? 0)
    readonly property int tipSilentSeq: Number(hostSettings.tipSilentSeq ?? 0)
    readonly property int chatterTriggerSeq: Number(hostSettings.chatterTriggerSeq ?? 0)
    readonly property int chatterSilentSeq: Number(hostSettings.chatterSilentSeq ?? 0)
    readonly property int previewOverlaySeq: Number(hostSettings.previewOverlaySeq ?? 0)
    readonly property int reopenOverlaySeq: Number(hostSettings.reopenOverlaySeq ?? 0)
    readonly property int feedTriggerSeq: Number(hostSettings.feedTriggerSeq ?? 0)

    readonly property var timerConfig: TimerEngine.normalizeTimerConfig(hostSettings.timerConfig)
    readonly property var timerState: {
        const raw = hostSettings.timerState
        if (raw && typeof raw === "object")
            return TimerEngine.normalizeTimerState(raw, timerConfig)
        if (hostSettings.eyeCarePhase && hostSettings.eyeCarePhase !== "idle") {
            return TimerEngine.normalizeTimerState({
                legacyPhase: String(hostSettings.eyeCarePhase),
                endMs: Number(hostSettings.eyeCareEndMs ?? 0)
            }, timerConfig)
        }
        return TimerEngine.createIdleState(timerConfig, 0)
    }
    readonly property string timerPhase: timerState.phase
    readonly property var linkConfig: Events.normalizeLinkConfig(hostSettings.linkConfig)

    // ── Custom phrase JSON file hot-reload ────────────────────────────────
    readonly property int dataFileRev: (liveMode && host && host.dataFileRevision !== undefined)
        ? Number(host.dataFileRevision) : 0
    property var phraseDoc: Phrases.cloneDefaultPhraseDoc()
    property var chatterDoc: Chatter.cloneDefaultChatterDoc()

    function reloadDataDocs() {
        if (liveMode && host && typeof host.readDataFile === "function") {
            const rawPhrases = host.readDataFile("phrases.json")
            if (rawPhrases && rawPhrases.trim().length > 0) {
                const parsed = Phrases.parsePhraseDocument(rawPhrases)
                if (parsed.ok && parsed.doc)
                    root.phraseDoc = parsed.doc
            } else {
                root.phraseDoc = Phrases.cloneDefaultPhraseDoc()
            }
            const rawChatter = host.readDataFile("pet-chatter.json")
            if (rawChatter && rawChatter.trim().length > 0) {
                const parsedChat = Chatter.parseChatterDocument(rawChatter)
                if (parsedChat.ok && parsedChat.doc)
                    root.chatterDoc = parsedChat.doc
            } else {
                root.chatterDoc = Chatter.cloneDefaultChatterDoc()
            }
            return
        }
        root.phraseDoc = Phrases.cloneDefaultPhraseDoc()
        root.chatterDoc = Chatter.cloneDefaultChatterDoc()
    }
    onDataFileRevChanged: reloadDataDocs()
    Component.onCompleted: reloadDataDocs()

    readonly property var sys: (liveMode && host) ? host.system : null
    readonly property var med: (liveMode && host) ? host.media : null
    readonly property var wea: (liveMode && host) ? host.weather : null
    readonly property var act: (liveMode && host) ? host.activity : null
    readonly property var clk: (liveMode && host) ? host.clock : null
    readonly property var pim: (liveMode && host) ? host.pim : null
    readonly property var livePointer: (liveMode && host) ? host.pointer : null

    readonly property real tempC: sys && Number(sys.temperatureMilliC ?? -1) >= 0
        ? Math.round(Number(sys.temperatureMilliC) / 1000) : Number(snapshot ? (snapshot.tempC ?? -1) : -1)
    readonly property real cpuUsage: sys ? Math.max(0, Math.min(1, Number(sys.cpuUsage ?? 0))) : 0.24
    readonly property int cpuPct: Math.round(cpuUsage * 100)
    readonly property var cpuHist: (sys && Array.isArray(sys.cpuHistory) && sys.cpuHistory.length > 1)
        ? sys.cpuHistory : (snapshot && snapshot.cpuHistory ? snapshot.cpuHistory : [0.22, 0.28, 0.25, 0.34, 0.27, 0.24])
    readonly property bool hotState: (tempC >= linkConfig.system.tempThresholdC) || (cpuPct >= linkConfig.system.cpuThresholdPct)
    readonly property bool playingMusic: Boolean(med && med.hasPlayer && med.playing)
    readonly property color musicColor: (playingMusic && med && med.artworkColors && med.artworkColors.ready)
        ? Qt.color(String(med.artworkColors.primary)) : accentCol
    readonly property int weatherCode: wea ? Number(wea.weatherCode ?? -1) : Number(snapshot ? (snapshot.weatherCode ?? -1) : -1)
    readonly property bool rainyState: weatherCode >= 51 && weatherCode <= 99
    readonly property int uptimeSec: act ? Number(act.todayUptimeSeconds ?? 0) : Number(snapshot ? (snapshot.uptimeSeconds ?? 0) : 0)
    readonly property int currentHour: clk ? Number(clk.hours ?? 12) : 12
    readonly property bool isNight: currentHour >= 20 || currentHour < 6
    readonly property bool isSunset: currentHour >= 17 && currentHour < 20
    readonly property bool sleepyState: uptimeSec >= 7200 || currentHour >= linkConfig.clock.lateNightHour || currentHour < 5
    readonly property bool isQuietNow: muted || Events.isQuietHours(linkConfig.wellness, currentHour)

    // ── Timer calculations ────────────────────────────────────────────────
    property real nowMs: Date.now()
    readonly property bool breakDue: timerPhase === "breakDue"
    readonly property bool breakActive: timerPhase === "shortBreak" || timerPhase === "longBreak"
    readonly property bool isLongBreakVisual: timerPhase === "longBreak" || (breakDue && timerState.nextBreakIsLong)
    readonly property int remainingSec: TimerEngine.remainingSeconds(timerConfig, timerState, nowMs)
    readonly property real remainingRatio: TimerEngine.computeRemainingRatio(timerConfig, timerState, nowMs)
    readonly property var roundInfo: TimerEngine.roundProgress(timerConfig, timerState)

    readonly property color phaseColor: {
        if (timerPhase === "longBreak" || (breakDue && timerState.nextBreakIsLong)) return "#f59e0b"
        if (timerPhase === "shortBreak" || breakDue) return "#10b981"
        if (timerPhase === "snoozed" || timerPhase === "paused") return "#8b5cf6"
        return accentCol
    }

    // ── Interactive & transient states ────────────────────────────────────
    property real pokedUntilMs: 0
    property int pokeCount: 0
    property real lastPokeMs: 0
    readonly property bool isPoked: nowMs < pokedUntilMs

    property real grumpyUntilMs: 0
    readonly property bool isGrumpy: nowMs < grumpyUntilMs

    property real dizzyUntilMs: 0
    readonly property bool isDizzy: nowMs < dizzyUntilMs

    property real happyUntilMs: 0
    readonly property bool isHappy: nowMs < happyUntilMs

    property real fedUntilMs: 0
    property real feedProgress: 0.0
    readonly property bool isFed: feedTimelineAnim.running
    readonly property real feedMs: feedProgress * 3600.0
    readonly property string feedStage: !isFed ? ""
        : (feedMs < 1050 ? "fly" : (feedMs < 2400 ? "chew" : "happy"))
    readonly property string snackAssetPath: skin === "robot"
        ? Qt.resolvedUrl("assets/snack-battery.svg")
        : (skin === "glasses"
            ? Qt.resolvedUrl("assets/snack-coffee.svg")
            : (skin === "ghost"
                ? Qt.resolvedUrl("assets/snack-candy.svg")
                : Qt.resolvedUrl("assets/snack-fish.svg")))

    NumberAnimation {
        id: feedTimelineAnim
        target: root
        property: "feedProgress"
        from: 0.0
        to: 1.0
        duration: 3600
        easing.type: Easing.Linear
        onStopped: root.fedUntilMs = 0
    }

    property bool isHoldCharging: false
    property bool isPettingDrag: false
    property bool _petPressStartedInHead: false
    property real _petStartX: 0
    property real _petStartY: 0
    property int _petStrokeDir: 0
    property real _petStrokeOriginX: 0
    property real _petStrokePeakX: 0
    property int _petStrokeCount: 0
    property bool _petTriggeredThisPress: false
    property real _lastPetBubbleMs: 0
    property int _tapBurstCount: 0
    property string _tapBurstZone: ""
    property real _tapBurstX: 0
    property real _pressOriginX: 0
    property real _pressOriginY: 0
    property bool _consumedPressAndHold: false

    property string flashText: ""
    property real flashUntilMs: 0
    readonly property bool hasFlash: flashText.length > 0 && nowMs < flashUntilMs

    property bool showLyricInMusic: false
    property var _usedPhraseIds: []
    property var _chatterState: Chatter.createState()
    property var _eventTracker: Events.createTracker()
    property real _lastIdleChatterMs: Date.now()
    property int _lastHandledCalloutSeq: 0
    property int _lastSeenTipSeq: -1
    property int _lastSeenTipSilentSeq: -1
    property int _lastSeenChatterSeq: -1
    property int _lastSeenChatterSilentSeq: -1
    property int _lastSeenPreviewSeq: -1
    property int _lastSeenReopenSeq: -1
    property int _lastSeenFeedSeq: -1
    property var _pendingSettingsPatch: ({})
    property bool _patchFlushScheduled: false

    function deferPatchSettings(partial) {
        if (!liveMode || !host || typeof host.patchSettings !== "function" || !partial) return
        _pendingSettingsPatch = Object.assign({}, _pendingSettingsPatch, partial)
        if (_patchFlushScheduled) return
        _patchFlushScheduled = true
        Qt.callLater(() => {
            _patchFlushScheduled = false
            const payload = _pendingSettingsPatch
            _pendingSettingsPatch = ({})
            if (liveMode && host && typeof host.patchSettings === "function" && Object.keys(payload).length > 0)
                host.patchSettings(payload)
        })
    }
    property bool _overlayOpen: false
    property string _overlayPhase: ""
    property bool _overlayIsLong: false
    property string _overlayTip: ""
    property string _prevTimerPhase: timerPhase

    property real dizzyPhase: 0
    property real animPhase: 0
    property real scenePhase: 0
    property real blinkAmount: 0
    property real duckAmount: isPoked ? 1.0 : (isHoldCharging ? 0.45 : (isPettingDrag ? 0.22 : 0.0))
    property real idleLookX: 0.22
    property real idleLookY: -0.06
    property real targetGazeX: 0.22
    property real targetGazeY: -0.06
    property bool crossEyed: false
    property real pupilScale: 1.0

    property real smoothGazeX: targetGazeX
    property real smoothGazeY: targetGazeY
    Behavior on smoothGazeX { NumberAnimation { duration: 70; easing.type: Easing.OutCubic } }
    Behavior on smoothGazeY { NumberAnimation { duration: 70; easing.type: Easing.OutCubic } }
    Behavior on blinkAmount { NumberAnimation { duration: 75; easing.type: Easing.InOutQuad } }
    Behavior on duckAmount { NumberAnimation { duration: 110; easing.type: Easing.OutBack } }
    Behavior on pupilScale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    onSmoothGazeXChanged: buddyCanvas.requestPaint()
    onSmoothGazeYChanged: buddyCanvas.requestPaint()
    onBlinkAmountChanged: buddyCanvas.requestPaint()
    onDuckAmountChanged: buddyCanvas.requestPaint()
    onPupilScaleChanged: buddyCanvas.requestPaint()
    onCrossEyedChanged: buddyCanvas.requestPaint()
    onSkinChanged: buddyCanvas.requestPaint()
    onMoodChanged: { buddyCanvas.requestPaint(); sceneCanvas.requestPaint() }
    onInkChanged: { buddyCanvas.requestPaint(); sceneCanvas.requestPaint() }
    onIsNightChanged: sceneCanvas.requestPaint()
    onIsSunsetChanged: sceneCanvas.requestPaint()
    onRainyStateChanged: { buddyCanvas.requestPaint(); sceneCanvas.requestPaint() }
    onPlayingMusicChanged: buddyCanvas.requestPaint()
    onScenePhaseChanged: sceneCanvas.requestPaint()
    onIsHoldChargingChanged: buddyCanvas.requestPaint()
    onIsPettingDragChanged: buddyCanvas.requestPaint()
    onFeedProgressChanged: buddyCanvas.requestPaint()
    onFeedStageChanged: buddyCanvas.requestPaint()
    onAnimPhaseChanged: {
        if (mood === "music" || mood === "hot" || mood === "happy"
                || mood === "fed" || mood === "grumpy"
                || mood === "breakDue" || breakActive
                || skin === "robot" || skin === "ghost" || rainyState)
            buddyCanvas.requestPaint()
        if (rightMode === "music")
            eqCanvas.requestPaint()
        if (breakDue) {
            ringCanvas.requestPaint()
            if (root.vertical) miniRingCanvas.requestPaint()
        }
    }
    onDizzyPhaseChanged: if (isDizzy) buddyCanvas.requestPaint()
    onRemainingSecChanged: {
        if (rightMode === "eyecare") ringCanvas.requestPaint()
        if (root.vertical && timerPhase !== "idle") miniRingCanvas.requestPaint()
    }
    onRemainingRatioChanged: {
        if (rightMode === "eyecare") ringCanvas.requestPaint()
        if (root.vertical && timerPhase !== "idle") miniRingCanvas.requestPaint()
    }
    onCpuHistChanged: if (rightMode === "hot") pulseCanvas.requestPaint()

    onLinkConfigChanged: {
        if (!linkConfig.music.showLyricsInSlot && showLyricInMusic)
            showLyricInMusic = false
    }

    onSessionLockedChanged: {
        if (!liveMode || !host) return
        const t = Date.now()
        if (sessionLocked) {
            if (_overlayOpen && (timerPhase === "shortBreak" || timerPhase === "longBreak" || timerPhase === "breakDue")) {
                closeEyeCareCenterOverlay()
                _reopenOverlayAfterUnlock = true
            }
            if (timerConfig.pauseOnSessionLock && typeof host.patchSettings === "function"
                    && (timerPhase === "focus" || timerPhase === "shortBreak" || timerPhase === "longBreak" || timerPhase === "snoozed")) {
                _autoPausedByLock = true
                deferPatchSettings({ timerState: TimerEngine.pause(timerConfig, timerState, t) })
            }
        } else {
            const shouldReopen = _reopenOverlayAfterUnlock
            _reopenOverlayAfterUnlock = false
            let activeState = timerState
            if (timerConfig.pauseOnSessionLock && typeof host.patchSettings === "function"
                    && _autoPausedByLock && timerPhase === "paused") {
                _autoPausedByLock = false
                activeState = TimerEngine.resume(timerConfig, timerState, t)
                deferPatchSettings({ timerState: activeState })
            }
            if (shouldReopen && timerConfig.breakDisplayMode === "center" && host.hasAction("dock.show-overlay")
                    && (activeState.phase === "shortBreak" || activeState.phase === "longBreak" || activeState.phase === "breakDue")) {
                const reopenState = activeState
                const isLong = reopenState.phase === "longBreak" || (reopenState.phase === "breakDue" && reopenState.nextBreakIsLong)
                const tip = _overlayTip || pickDecoratedPhrase(isLong ? "longBreak" : "shortBreak", isLong ? "exercise" : "eyecare")
                Qt.callLater(() => {
                    if (!root.sessionLocked && root.liveMode
                            && root.timerConfig.breakDisplayMode === "center"
                            && (root.timerPhase === "shortBreak" || root.timerPhase === "longBreak" || root.timerPhase === "breakDue")) {
                        root.openEyeCareCenterOverlay(reopenState.phase, isLong, reopenState, tip, 0)
                    }
                })
            }
        }
    }

    onTimerPhaseChanged: {
        const prev = _prevTimerPhase
        _prevTimerPhase = timerPhase
        if (!sessionLocked && timerPhase !== "paused")
            _autoPausedByLock = false

        if (liveMode && timerConfig.breakDisplayMode === "center") {
            if ((timerPhase === "shortBreak" || timerPhase === "longBreak")
                    && ((_overlayOpen && _overlayPhase !== timerPhase) || prev === "breakDue")) {
                const isLong = timerPhase === "longBreak"
                const fallbackTip = _overlayTip || pickDecoratedPhrase(isLong ? "longBreak" : "shortBreak", isLong ? "exercise" : "eyecare")
                openEyeCareCenterOverlay(timerPhase, isLong, timerState, fallbackTip, 0)
            } else if (_overlayOpen
                    && (timerPhase === "idle" || timerPhase === "snoozed" || timerPhase === "focus")) {
                closeEyeCareCenterOverlay()
            }
        }
    }

    onTipTriggerSeqChanged: {
        if (_lastSeenTipSeq < 0) {
            _lastSeenTipSeq = tipTriggerSeq
            return
        }
        if (tipTriggerSeq !== _lastSeenTipSeq) {
            _lastSeenTipSeq = tipTriggerSeq
            Qt.callLater(() => speakWellnessTip("idle", null, true, true))
        }
    }

    onTipSilentSeqChanged: {
        if (_lastSeenTipSilentSeq < 0) {
            _lastSeenTipSilentSeq = tipSilentSeq
            return
        }
        if (tipSilentSeq !== _lastSeenTipSilentSeq) {
            _lastSeenTipSilentSeq = tipSilentSeq
            Qt.callLater(() => speakWellnessTip("idle", null, false, false))
        }
    }

    onChatterTriggerSeqChanged: {
        if (_lastSeenChatterSeq < 0) {
            _lastSeenChatterSeq = chatterTriggerSeq
            return
        }
        if (chatterTriggerSeq !== _lastSeenChatterSeq) {
            _lastSeenChatterSeq = chatterTriggerSeq
            Qt.callLater(() => speakPetChatter("test", true, true))
        }
    }

    onChatterSilentSeqChanged: {
        if (_lastSeenChatterSilentSeq < 0) {
            _lastSeenChatterSilentSeq = chatterSilentSeq
            return
        }
        if (chatterSilentSeq !== _lastSeenChatterSilentSeq) {
            _lastSeenChatterSilentSeq = chatterSilentSeq
            Qt.callLater(() => speakPetChatter("hoverNext", false, false))
        }
    }

    onPreviewOverlaySeqChanged: {
        if (_lastSeenPreviewSeq < 0) {
            _lastSeenPreviewSeq = previewOverlaySeq
            return
        }
        if (previewOverlaySeq !== _lastSeenPreviewSeq) {
            _lastSeenPreviewSeq = previewOverlaySeq
            if (liveMode) {
                Qt.callLater(() => {
                    const tip = pickDecoratedPhrase("shortBreak", "eyecare")
                        || (isZh ? "向 6 米外远眺 20 秒，让睫状肌彻底松口气。" : "Look 20 ft away for 20 seconds to relax your eyes.")
                    openEyeCareCenterOverlay("preview", false, timerState, tip, 0)
                })
            }
        }
    }

    onReopenOverlaySeqChanged: {
        if (_lastSeenReopenSeq < 0) {
            _lastSeenReopenSeq = reopenOverlaySeq
            return
        }
        if (reopenOverlaySeq !== _lastSeenReopenSeq) {
            _lastSeenReopenSeq = reopenOverlaySeq
            if (liveMode && (breakDue || breakActive)) {
                Qt.callLater(() => {
                    const isLong = timerPhase === "longBreak" || (breakDue && timerState.nextBreakIsLong)
                    const tip = _overlayTip || pickDecoratedPhrase(isLong ? "longBreak" : "shortBreak", isLong ? "exercise" : "eyecare")
                    openEyeCareCenterOverlay(timerPhase, isLong, timerState, tip, 0)
                })
            }
        }
    }

    function startFeedingSequence() {
        const now = Date.now()
        root.nowMs = now
        clickBurstTimer.stop()
        holdChargeTimer.stop()
        root._tapBurstCount = 0
        root._tapBurstZone = ""
        root.isHoldCharging = false
        root.isPettingDrag = false
        root._petPressStartedInHead = false
        root.grumpyUntilMs = 0
        root.pokedUntilMs = 0
        root.dizzyUntilMs = 0
        root.happyUntilMs = 0
        root.pokeCount = 0
        feedTimelineAnim.stop()
        root.feedProgress = 0.0
        root.fedUntilMs = now + 3600
        feedTimelineAnim.start()
        const snackLabel = root.skin === "robot"
            ? (root.isZh ? "⚡ 快充能量!" : "⚡ Charging!")
            : (root.skin === "glasses"
                ? (root.isZh ? "☕ 续命美式!" : "☕ Iced Coffee!")
                : (root.skin === "ghost"
                    ? (root.isZh ? "🍬 月光棉花糖!" : "🍬 Moon Candy!")
                    : (root.isZh ? "🐟 炫小鱼干!" : "🐟 Crispy Fish!")))
        showSlotFlash(snackLabel, 2400)
        buddyCanvas.requestPaint()
        if (root.liveMode)
            Qt.callLater(() => root.speakPetChatter("feed", true, true))
    }

    onFeedTriggerSeqChanged: {
        if (_lastSeenFeedSeq < 0) {
            _lastSeenFeedSeq = feedTriggerSeq
            return
        }
        if (feedTriggerSeq !== _lastSeenFeedSeq) {
            _lastSeenFeedSeq = feedTriggerSeq
            Qt.callLater(() => root.startFeedingSequence())
        }
    }

    // Handle Callout & Center Overlay action button clicks dispatched back from host
    readonly property var calloutEvent: (liveMode && host && host.calloutEvent) ? host.calloutEvent : null
    onCalloutEventChanged: {
        if (!calloutEvent || Number(calloutEvent.seq ?? 0) <= _lastHandledCalloutSeq) return
        _lastHandledCalloutSeq = Number(calloutEvent.seq ?? 0)
        const actId = String(calloutEvent.actionId ?? "")
        const t = Date.now()
        root.nowMs = t
        if (!host || typeof host.patchSettings !== "function") return

        if (actId === "start-break") {
            const next = TimerEngine.startBreak(timerConfig, timerState, t)
            deferPatchSettings({ timerState: next })
            showSlotFlash(next.phase === "longBreak" ? (isZh ? "大休息开始!" : "Long break!") : (isZh ? "远眺 20s!" : "Look away!"), 5000)
            if (timerConfig.breakDisplayMode === "center" && host.hasAction("dock.show-overlay")) {
                openEyeCareCenterOverlay(next.phase, next.phase === "longBreak", next, _overlayTip, 0)
            }
        } else if (actId === "snooze") {
            closeEyeCareCenterOverlay()
            deferPatchSettings({ timerState: TimerEngine.snooze(timerConfig, timerState, t) })
            showSlotFlash(isZh ? ("已延后 " + timerConfig.snoozeMinutes + "m") : ("Snoozed " + timerConfig.snoozeMinutes + "m"), 4000)
        } else if (actId === "skip") {
            closeEyeCareCenterOverlay()
            deferPatchSettings({ timerState: TimerEngine.skipBreak(timerConfig, timerState, t) })
            showSlotFlash(isZh ? "已跳过本轮" : "Skipped", 3500)
        } else if (actId === "hide-overlay") {
            _overlayOpen = false
            _reopenOverlayAfterUnlock = false
        } else if (actId === "next-tip") {
            if (_overlayOpen) {
                const scene = _overlayIsLong ? "longBreak" : "shortBreak"
                const nextTip = pickDecoratedPhrase(scene, _overlayIsLong ? "exercise" : "eyecare")
                if (nextTip.length > 0)
                    openEyeCareCenterOverlay(_overlayPhase || "breakDue", _overlayIsLong, timerState, nextTip, 0)
            } else {
                speakWellnessTip("idle", null, true, true)
            }
        } else if (actId === "open-weather") {
            host.invokeAction("app.open-weather", {})
        } else if (actId === "open-calendar") {
            host.invokeAction("app.open-calendar", { view: "today" })
        } else if (actId === "toggle-music") {
            host.invokeAction("media.toggle-play-pause", {})
        } else if (actId === "next-track") {
            host.invokeAction("media.next", {})
        } else if (actId === "mute-thermal-30m") {
            _eventTracker.mutedThermalUntilMs = t + 30 * 60 * 1000
        }
    }

    readonly property string mood: {
        if (isGrumpy) return "grumpy"
        if (isFed) return "fed"
        if (isHappy) return "happy"
        if (isPoked) return "poked"
        if (isDizzy) return "dizzy"
        if (breakDue || breakActive) return "breakDue"
        if (hotState) return "hot"
        if (playingMusic) return "music"
        if (rainyState) return "rain"
        if (sleepyState) return "sleepy"
        return "normal"
    }

    readonly property string rightMode: {
        if (breakDue || breakActive) return "eyecare"
        if (hasFlash) return "bubble"
        if (timerPhase !== "idle") return "eyecare"
        if (playingMusic) return "music"
        if (hotState) return "hot"
        return "bubble"
    }

    readonly property string bubbleText: {
        if (hasFlash) return flashText
        if (mood === "grumpy") return isZh ? "哼! 生气啦" : "Hmph!"
        if (mood === "fed") return isZh ? "真香 ★" : "Yum ★"
        if (mood === "poked") return isZh ? "哎呀!" : "Oop!"
        if (mood === "dizzy") return isZh ? "好晕 @.@" : "Dizzy!"
        if (mood === "happy") return isZh ? "好舒服~" : "Purr~"
        if (crossEyed) return isZh ? "好近!" : "Whoa!"
        if (mood === "rain") return isZh ? "下雨啦 ☂" : "Rainy ☂"
        if (mood === "sleepy") return isZh ? "困了 zZ" : "Sleepy"
        if (livePointer && livePointer.available) {
            if (Math.abs(smoothGazeX) > 0.6)
                return smoothGazeX < 0 ? (isZh ? "看左边" : "Peek <") : (isZh ? "看右边" : "> Peek")
            return isZh ? "盯~" : "Peek~"
        }
        return isZh ? "摸鱼中" : "Chillin"
    }

    // Rich macOS time-of-day / mood gradient backdrop
    readonly property var backgroundSpec: {
        if (isLongBreakVisual && (breakDue || breakActive)) {
            return {
                startColor: Qt.rgba(0.62, 0.36, 0.08, 0.72),
                endColor: Qt.rgba(0.92, 0.60, 0.16, 0.50),
                orientation: "horizontal"
            }
        }
        if (breakDue || breakActive) {
            return {
                startColor: Qt.rgba(0.08, 0.48, 0.36, 0.72),
                endColor: Qt.rgba(0.16, 0.68, 0.50, 0.50),
                orientation: "horizontal"
            }
        }
        if (hotState) {
            return {
                startColor: Qt.rgba(0.66, 0.20, 0.16, 0.70),
                endColor: Qt.rgba(0.92, 0.46, 0.18, 0.48),
                orientation: "horizontal"
            }
        }
        if (playingMusic && med && med.artworkColors && med.artworkColors.ready) {
            const p = Qt.color(String(med.artworkColors.primary))
            const s = Qt.color(String(med.artworkColors.secondary))
            return {
                startColor: Qt.alpha(p, 0.64),
                endColor: Qt.alpha(s, 0.44),
                orientation: "horizontal"
            }
        }
        if (rainyState) {
            return {
                startColor: Qt.rgba(0.18, 0.28, 0.42, 0.66),
                endColor: Qt.rgba(0.28, 0.40, 0.56, 0.46),
                orientation: "vertical"
            }
        }
        if (isNight) {
            return {
                startColor: Qt.rgba(0.10, 0.14, 0.32, 0.74),
                endColor: Qt.rgba(0.22, 0.24, 0.48, 0.52),
                orientation: "vertical"
            }
        }
        if (isSunset) {
            return {
                startColor: Qt.rgba(0.38, 0.24, 0.48, 0.66),
                endColor: Qt.rgba(0.86, 0.46, 0.32, 0.52),
                orientation: "vertical"
            }
        }
        return {
            startColor: Qt.rgba(0.16, 0.44, 0.74, 0.60),
            endColor: Qt.rgba(0.32, 0.64, 0.88, 0.42),
            orientation: "vertical"
        }
    }

    // ── Phrase & Broadcast helpers ────────────────────────────────────────
    function showSlotFlash(text, durationMs) {
        root.flashText = String(text ?? "")
        root.flashUntilMs = Date.now() + (durationMs || 5500)
    }

    function pickPhraseEntry(scene, categoryFilter) {
        const pool = Phrases.buildActivePool(root.phraseDoc, root.langCode, scene, categoryFilter)
        const picked = Phrases.pickNextPhrase(pool, root._usedPhraseIds)
        root._usedPhraseIds = picked.usedIds
        if (!picked.phrase) return null
        return {
            rawText: picked.phrase.text,
            category: picked.phrase.category,
            decorated: Phrases.decorateWithPersonality(
                picked.phrase.text, root.skin, picked.phrase.category, root.langCode, root.personalityEnabled)
        }
    }

    function pickDecoratedPhrase(scene, categoryFilter) {
        const entry = pickPhraseEntry(scene, categoryFilter)
        return entry ? entry.decorated : ""
    }

    function speakPetChatter(trigger, showSpeechBubble, forceShow) {
        const d = new Date()
        const ctx = {
            skin: root.skin,
            lang: root.langCode,
            hour: d.getHours(),
            minute: d.getMinutes(),
            month: d.getMonth() + 1,
            day: d.getDate(),
            weekday: d.getDay(),
            playingMusic: root.playingMusic,
            trackTitle: (root.med && root.med.title) ? String(root.med.title) : "",
            rainyState: root.rainyState,
            hotState: root.hotState,
            cpuPct: root.cpuPct,
            tempC: root.tempC,
            trigger: trigger || "doubleClick",
            nowMs: d.getTime()
        }
        const res = Chatter.pickPetDialogue(root.chatterDoc, ctx, root._chatterState, Math.random)
        root._chatterState = res.state
        const ttlMs = res.isEasterEgg ? 15000 : (trigger === "hoverNext" ? 60000 : 45000)
        deferPatchSettings({
            lastChatterText: res.text,
            lastChatterTag: res.tag,
            lastChatterEaster: Boolean(res.isEasterEgg),
            lastChatterExpiresAt: Date.now() + ttlMs
        })
        if (showSpeechBubble) {
            if (root.timerPhase === "idle" && res.slotReaction)
                showSlotFlash(res.slotReaction, 1600)
            if (liveMode && host && typeof host.invokeAction === "function" && host.hasAction("dock.show-callout")) {
                host.invokeAction("dock.show-callout", {
                    cardId: host.cardId,
                    style: "speech",
                    message: res.text,
                    tone: res.isEasterEgg ? "easter" : "neutral",
                    tailRatio: 0.24,
                    durationMs: res.isEasterEgg ? 6200 : 4800,
                    forceShow: Boolean(forceShow),
                    actions: []
                })
            }
        }
    }

    function speakWellnessTip(scene, categoryFilter, showCallout, forceShow) {
        const entry = pickPhraseEntry(scene || "idle", categoryFilter)
        if (!entry) return
        const msg = entry.decorated
        showSlotFlash(msg, showCallout ? 6500 : 5000)
        deferPatchSettings({
            lastTipRawText: entry.rawText,
            lastTipCategory: entry.category,
            lastTipText: msg
        })
        if (showCallout && liveMode && host && typeof host.invokeAction === "function" && host.hasAction("dock.show-callout")) {
            host.invokeAction("dock.show-callout", {
                cardId: host.cardId,
                style: "speech",
                tailRatio: 0.24,
                badgeText: isZh ? "小伴贴士" : "Tip",
                title: isZh ? "健康与护眼小贴士" : "Wellness Tip",
                message: msg,
                category: entry.category || "wellness",
                tone: "positive",
                durationMs: 6500,
                forceShow: Boolean(forceShow),
                actions: [
                    { id: "next-tip", label: isZh ? "换一句" : "Another", tone: "accent", keepOpen: true },
                    { id: "dismiss", label: isZh ? "知道了" : "Got it", tone: "neutral" }
                ]
            })
        }
    }

    function playChimeIfAllowed(tone) {
        if (!liveMode || !host || root.isQuietNow || !root.soundEnabled) return
        if (host.hasAction("shell.play-sound"))
            host.invokeAction("shell.play-sound", { tone: String(tone || "alert") })
    }

    function sendSystemNotifyFallback(title, body, urgency, category) {
        if (!liveMode || !host || root.isQuietNow || !root.systemNotifyFallback) return
        if (host.hasAction("shell.notify")) {
            host.invokeAction("shell.notify", {
                appName: isZh ? "灵动小伴" : "Dock Buddy",
                title: title,
                body: body,
                urgency: urgency || "normal",
                category: category || ""
            })
        }
    }

    function openEyeCareCenterOverlay(phase, isLong, stateObj, tipText, autoCloseMs) {
        if (!liveMode || !host || !host.hasAction("dock.show-overlay")) return
        if (host.hasAction("dock.dismiss-callout"))
            host.invokeAction("dock.dismiss-callout", { cardId: host.cardId })

        const st = stateObj || timerState
        const rInfo = TimerEngine.roundProgress(timerConfig, st)
        const remSec = phase === "preview"
            ? timerConfig.shortBreakSeconds
            : TimerEngine.remainingSeconds(timerConfig, st, Date.now())
        const totMs = phase === "preview"
            ? timerConfig.shortBreakSeconds * 1000
            : Math.max(1000, Number(st.totalMs || (isLong ? timerConfig.longBreakMinutes * 60000 : timerConfig.shortBreakSeconds * 1000)))

        const cleanTip = String(tipText ?? "").trim()
        root._overlayPhase = phase
        root._overlayIsLong = Boolean(isLong)
        root._overlayTip = cleanTip
        root._overlayOpen = true

        let badge = isLong ? (isZh ? "大休息" : "Long Break") : (isZh ? "护眼休息" : "Eye Care")
        let title = ""
        let tone = isLong ? "warning" : "positive"
        let actions = []

        if (phase === "preview") {
            badge = isZh ? "样式预览" : "Preview"
            title = isZh ? ("护眼小休息（" + timerConfig.shortBreakSeconds + " 秒）") : ("Eye Break (" + timerConfig.shortBreakSeconds + "s)")
            actions = [{ id: "hide-overlay", label: isZh ? "关闭预览" : "Close Preview", tone: "accent" }]
        } else if (phase === "shortBreak" || phase === "longBreak") {
            title = isLong
                ? (isZh ? ("起身大休息 · 放松 " + timerConfig.longBreakMinutes + " 分钟") : ("Long Break · Stretch for " + timerConfig.longBreakMinutes + "m"))
                : (isZh ? ("请向 6 米外远眺 " + timerConfig.shortBreakSeconds + " 秒") : ("Look 20 ft away for " + timerConfig.shortBreakSeconds + "s"))
            actions = [
                { id: "snooze", label: isZh ? ("延后 " + timerConfig.snoozeMinutes + " 分钟") : ("Snooze " + timerConfig.snoozeMinutes + "m"), tone: "neutral" },
                { id: "skip", label: isZh ? "提前结束" : "Skip Break", tone: "neutral" },
                { id: "hide-overlay", label: isZh ? "最小化到 Dock" : "Minimize", tone: "neutral" }
            ]
        } else {
            title = isLong
                ? (isZh ? ("大休息时间到（" + timerConfig.longBreakMinutes + " 分钟）") : ("Long Break Due (" + timerConfig.longBreakMinutes + "m)"))
                : (isZh ? ("护眼小休息（" + timerConfig.shortBreakSeconds + " 秒）") : ("Eye Break Due (" + timerConfig.shortBreakSeconds + "s)"))
            actions = [
                { id: "start-break", label: isLong ? (isZh ? "开始大休" : "Start Break") : (isZh ? "开始远眺" : "Start Rest"), tone: isLong ? "warning" : "positive", keepOpen: true },
                { id: "snooze", label: isZh ? ("延后 " + timerConfig.snoozeMinutes + " 分钟") : ("Snooze " + timerConfig.snoozeMinutes + "m"), tone: "neutral" },
                { id: "skip", label: isZh ? "跳过本轮" : "Skip", tone: "neutral" }
            ]
        }

        host.invokeAction("dock.show-overlay", {
            cardId: host.cardId,
            phase: phase,
            isLong: Boolean(isLong),
            endMs: Number(st.endMs || 0),
            totalMs: totMs,
            remainingSec: remSec,
            badgeText: badge,
            title: title,
            message: cleanTip,
            tone: tone,
            roundCompleted: rInfo.completed,
            roundTotal: rInfo.total,
            autoCloseMs: autoCloseMs || 0,
            showNextTipButton: true,
            actions: actions
        })
    }

    function closeEyeCareCenterOverlay() {
        root._overlayOpen = false
        if (!root.sessionLocked)
            root._reopenOverlayAfterUnlock = false
        if (liveMode && host && host.hasAction("dock.dismiss-overlay"))
            host.invokeAction("dock.dismiss-overlay", { cardId: host.cardId })
    }

    function handleTimerTransitions(transitions, nextState) {
        if (!transitions || transitions.length === 0) return
        const useCenter = timerConfig.breakDisplayMode === "center"
            && host && host.hasAction("dock.show-overlay")
        let handledBreakAlert = false
        let handledBreakDone = false

        for (let i = 0; i < transitions.length; ++i) {
            const tr = transitions[i]
            if (tr === "focusEnded" || tr === "snoozeEnded" || tr === "shortBreakStarted" || tr === "longBreakStarted") {
                if (handledBreakAlert) continue
                handledBreakAlert = true
                const isLong = nextState.nextBreakIsLong || nextState.phase === "longBreak"
                const scene = isLong ? "longBreak" : "shortBreak"
                const picked = pickPhraseEntry(scene, isLong ? "exercise" : "eyecare")
                const fallbackTip = isZh ? "起来看看远处、活动一下肩颈吧！" : "Look away and stretch for a moment!"
                const tip = picked ? picked.decorated : fallbackTip
                const title = isLong
                    ? (isZh ? ("大休息时间到（" + timerConfig.longBreakMinutes + " 分钟）") : ("Long Break (" + timerConfig.longBreakMinutes + "m)"))
                    : (isZh ? ("护眼小休息（" + timerConfig.shortBreakSeconds + " 秒）") : ("Eye Break (" + timerConfig.shortBreakSeconds + "s)"))

                showSlotFlash(tip, 7000)
                deferPatchSettings({
                    lastTipRawText: picked ? picked.rawText : fallbackTip,
                    lastTipCategory: picked ? picked.category : (isLong ? "exercise" : "eyecare"),
                    lastTipText: tip
                })
                playChimeIfAllowed("break-start")

                if (useCenter) {
                    // Screen-center overlay replaces both Dock callout and top-right notifications
                    openEyeCareCenterOverlay(nextState.phase, isLong, nextState, tip, 0)
                } else if (host && host.hasAction("dock.show-callout") && root.dockRevealed) {
                    const isWaiting = nextState.phase === "breakDue"
                    host.invokeAction("dock.show-callout", {
                        cardId: host.cardId,
                        style: "speech",
                        tailRatio: 0.24,
                        badgeText: isLong ? (isZh ? "大休息" : "Long Break") : (isZh ? "护眼" : "Eye Care"),
                        title: title,
                        message: tip,
                        category: isLong ? "longBreak" : "eyecare",
                        tone: isLong ? "warning" : "positive",
                        sticky: isWaiting,
                        durationMs: isWaiting ? 45000 : 8000,
                        actions: isWaiting ? [
                            { id: "start-break", label: isLong ? (isZh ? "开始大休" : "Start Break") : (isZh ? "开始远眺" : "Rest Now"), tone: isLong ? "warning" : "positive" },
                            { id: "snooze", label: isZh ? ("延后 " + timerConfig.snoozeMinutes + "m") : ("Snooze " + timerConfig.snoozeMinutes + "m"), tone: "neutral" },
                            { id: "skip", label: isZh ? "跳过" : "Skip", tone: "neutral" }
                        ] : [
                            { id: "snooze", label: isZh ? ("延后 " + timerConfig.snoozeMinutes + "m") : ("Snooze " + timerConfig.snoozeMinutes + "m"), tone: "neutral" },
                            { id: "skip", label: isZh ? "跳过本轮" : "Skip", tone: "neutral" }
                        ]
                    })
                } else {
                    sendSystemNotifyFallback(title, tip, isLong ? "normal" : "low", "eyecare")
                }
            } else if (tr === "shortBreakFinished" || tr === "longBreakFinished") {
                if (handledBreakDone) continue
                handledBreakDone = true
                const wasLong = tr === "longBreakFinished"
                const msg = wasLong
                    ? (isZh ? "大休息完成！元气满满继续吧。" : "Long break complete! Ready for a fresh cycle.")
                    : (isZh ? "远眺完成，继续保持好状态~" : "Eye break complete—keep up the rhythm!")
                showSlotFlash(msg, 4000)
                closeEyeCareCenterOverlay()
                if (host && host.hasAction("dock.dismiss-callout"))
                    host.invokeAction("dock.dismiss-callout", { cardId: host.cardId })
                playChimeIfAllowed("break-end")
            }
        }
    }

    function dispatchLinkedEvents(events) {
        if (!events || events.length === 0) return
        let calloutSent = false
        for (let i = 0; i < events.length; ++i) {
            const ev = events[i]
            if (ev.layer === 2 && !calloutSent && !root.isQuietNow) {
                calloutSent = true
                const msg = Phrases.decorateWithPersonality(ev.message, root.skin, ev.source, root.langCode, root.personalityEnabled)
                showSlotFlash(ev.slotText || ev.title, 6000)
                if (host && host.hasAction("dock.show-callout") && root.dockRevealed) {
                    host.invokeAction("dock.show-callout", {
                        cardId: host.cardId,
                        style: "speech",
                        tailRatio: 0.24,
                        badgeText: ev.badge || "",
                        title: ev.title,
                        message: msg,
                        category: ev.source,
                        tone: ev.tone || "accent",
                        durationMs: ev.durationMs || 7000,
                        actions: ev.actions || []
                    })
                } else if (ev.priority >= 70) {
                    sendSystemNotifyFallback(ev.title, msg, "normal", ev.source)
                }
                if (ev.priority >= 70) playChimeIfAllowed("alert")
            } else {
                showSlotFlash(ev.slotText || ev.title, 5000)
            }
        }
    }

    // ── Pointer, petting & shake detection ────────────────────────────────
    property var _shakeHistory: []
    property real _lastShakeX: 0

    function recordMotionForShake(xVal, tMs) {
        if (root.isHappy || root.isFed || root.isPettingDrag) return
        const dx = xVal - _lastShakeX
        if (Math.abs(dx) < 44) return
        const dir = dx > 0 ? 1 : -1
        _lastShakeX = xVal
        const kept = []
        for (let i = 0; i < _shakeHistory.length; ++i) {
            if (tMs - _shakeHistory[i].t <= 720)
                kept.push(_shakeHistory[i])
        }
        if (kept.length === 0 || kept[kept.length - 1].dir !== dir)
            kept.push({ dir: dir, t: tMs })
        _shakeHistory = kept
        if (kept.length >= 6) {
            const wasDizzy = root.isDizzy
            dizzyUntilMs = tMs + 2200
            _shakeHistory = []
            if (!wasDizzy && root.liveMode)
                Qt.callLater(() => root.speakPetChatter("dizzy", true, false))
        }
    }

    function isInUpperHead(px, py) {
        const w = buddyCanvas.width
        const h = buddyCanvas.height
        if (w <= 0 || h <= 0) return false
        return px >= -2 && px <= w + 4 && py >= 0 && py <= h * 0.78
    }

    function isInUpperHeadKeep(px, py) {
        const w = buddyCanvas.width
        const h = buddyCanvas.height
        if (w <= 0 || h <= 0) return false
        return px >= -16 && px <= w + 18 && py >= -16 && py <= h * 0.92
    }

    function triggerPettingSuccess(tMs) {
        const wasGrumpy = root.isGrumpy
        clickBurstTimer.stop()
        holdChargeTimer.stop()
        root._tapBurstCount = 0
        root._tapBurstZone = ""
        happyUntilMs = tMs + 3000
        grumpyUntilMs = 0
        pokeCount = 0
        pokedUntilMs = 0
        dizzyUntilMs = 0
        _shakeHistory = []
        isPettingDrag = false
        _petTriggeredThisPress = true
        showSlotFlash(isZh ? "好舒服~" : "Purr~", 2000)
        buddyCanvas.requestPaint()
        if (wasGrumpy && root.liveMode) {
            Qt.callLater(() => root.speakPetChatter("petAfterGrumpy", true, true))
        } else if (root.liveMode && (tMs - root._lastPetBubbleMs >= 3500)) {
            root._lastPetBubbleMs = tMs
            Qt.callLater(() => root.speakPetChatter("pet", true, true))
        }
    }

    function updateGazeFromDelta(dx, dy) {
        const dist = Math.hypot(dx, dy)
        const closeThreshold = root.vertical ? 28 : 42
        root.crossEyed = dist < closeThreshold
        root.pupilScale = dist < 140 ? 1.15 : 1.0
        if (dist < 1) {
            root.targetGazeX = 0
            root.targetGazeY = 0
            return
        }
        const range = 260
        const mag = Math.min(1.0, dist / range)
        root.targetGazeX = (dx / dist) * mag
        root.targetGazeY = (dy / dist) * mag
    }

    onLivePointerChanged: {
        if (!livePointer || !livePointer.available) return
        if (localHover.hovered) return
        const center = (host && typeof host.globalCenter === "function") ? host.globalCenter() : null
        if (!center) return
        const t = Date.now()
        root.nowMs = t
        recordMotionForShake(Number(livePointer.x), t)
        updateGazeFromDelta(Number(livePointer.x) - center.x, Number(livePointer.y) - center.y)
    }

    HoverHandler {
        id: localHover
        // Keep Dock hover tracking active while the companion follows the pointer.
        blocking: false
        onPointChanged: {
            const p = point.position
            const t = Date.now()
            root.nowMs = t
            root.recordMotionForShake(p.x * 2.2, t)
            root.updateGazeFromDelta((p.x - buddyCanvas.width * 0.5) * 4.0, (p.y - root.height * 0.5) * 4.0)
        }
        onHoveredChanged: {
            if (!hovered && (!root.livePointer || !root.livePointer.available)) {
                root.crossEyed = false
                root.pupilScale = 1.0
                root.targetGazeX = root.idleLookX
                root.targetGazeY = root.idleLookY
            }
        }
    }

    function handleRightSingleClick() {
        const t = Date.now()
        root.nowMs = t

        // Right zone: context-aware quick actions
        if (root.breakDue && root.liveMode && root.host && typeof root.host.patchSettings === "function") {
            const next = TimerEngine.startBreak(root.timerConfig, root.timerState, t)
            root.deferPatchSettings({ timerState: next })
            root.showSlotFlash(next.phase === "longBreak"
                ? (root.isZh ? "大休息开始!" : "Long break!")
                : (root.isZh ? "远眺 20s!" : "Look away!"), 5000)
            if (root.timerConfig.breakDisplayMode === "center" && root.host.hasAction("dock.show-overlay")) {
                const isLong = next.phase === "longBreak"
                const tip = root._overlayTip || root.pickDecoratedPhrase(isLong ? "longBreak" : "shortBreak", isLong ? "exercise" : "eyecare")
                root.openEyeCareCenterOverlay(next.phase, isLong, next, tip, 0)
            }
            return
        }
        if (root.breakActive) {
            if (root.timerConfig.breakDisplayMode === "center" && root.liveMode && root.host && root.host.hasAction("dock.show-overlay")) {
                const isLong = root.timerPhase === "longBreak"
                const tip = root._overlayTip || root.pickDecoratedPhrase(isLong ? "longBreak" : "shortBreak", isLong ? "exercise" : "eyecare")
                root.openEyeCareCenterOverlay(root.timerPhase, isLong, root.timerState, tip, 0)
            } else {
                root.showSlotFlash(root.isZh ? ("还剩 " + root.remainingSec + "s") : (root.remainingSec + "s left"), 2000)
            }
            return
        }
        if ((root.timerPhase === "focus" || root.timerPhase === "snoozed") && root.liveMode && root.host && typeof root.host.patchSettings === "function") {
            root.deferPatchSettings({ timerState: TimerEngine.pause(root.timerConfig, root.timerState, t) })
            root.showSlotFlash(root.isZh ? "已暂停" : "Paused", 1800)
            return
        }
        if (root.timerPhase === "paused" && root.liveMode && root.host && typeof root.host.patchSettings === "function") {
            root.deferPatchSettings({ timerState: TimerEngine.resume(root.timerConfig, root.timerState, t) })
            root.showSlotFlash(root.isZh ? "继续专注" : "Resumed", 1800)
            return
        }
        if (root.rightMode === "music" && root.linkConfig.music.showLyricsInSlot
                && root.med && String(root.med.lyric ?? "").length > 0) {
            root.showLyricInMusic = !root.showLyricInMusic
            return
        }
        root.speakPetChatter("idleClick", true, true)
    }

    function triggerGrumpy(tMs) {
        clickBurstTimer.stop()
        holdChargeTimer.stop()
        root._tapBurstCount = 0
        root._tapBurstZone = ""
        root.pokeCount = 0
        root.isHoldCharging = false
        root.isPettingDrag = false
        root._petPressStartedInHead = false
        root.grumpyUntilMs = tMs + 5000
        root.happyUntilMs = 0
        root.pokedUntilMs = 0
        buddyCanvas.requestPaint()
        if (root.liveMode)
            root.speakPetChatter("grumpy", true, true)
    }

    function handleDoubleClick() {
        if (!root.liveMode || !root.host || root.isGrumpy) return
        root.pokedUntilMs = 0
        root.pokeCount = 0
        if (root.doubleClickAction === "toggleTimer") {
            const t = Date.now()
            if (typeof root.host.patchSettings === "function") {
                if (root.timerPhase === "idle")
                    root.deferPatchSettings({ timerState: TimerEngine.startFocus(root.timerConfig, root.timerState, t) })
                else if (root.timerPhase === "paused")
                    root.deferPatchSettings({ timerState: TimerEngine.resume(root.timerConfig, root.timerState, t) })
                else if (root.timerPhase === "breakDue")
                    root.deferPatchSettings({ timerState: TimerEngine.startBreak(root.timerConfig, root.timerState, t) })
                else
                    root.deferPatchSettings({ timerState: TimerEngine.pause(root.timerConfig, root.timerState, t) })
            }
        } else if (root.doubleClickAction === "healthTip") {
            root.speakWellnessTip("idle", null, true, true)
        } else {
            root.speakPetChatter("doubleClick", true, true)
        }
    }

    function flushClickBurst() {
        const count = root._tapBurstCount
        const zone = root._tapBurstZone
        root._tapBurstCount = 0
        root._tapBurstZone = ""
        if (count <= 0) return

        if (zone === "left") {
            if (count === 2) {
                root.handleDoubleClick()
                return
            }
            const t = Date.now()
            root.nowMs = t
            root.pokeCount = (t - root.lastPokeMs <= 2600) ? (root.pokeCount + count) : count
            root.lastPokeMs = t
            if (root.pokeCount >= 5) {
                root.triggerGrumpy(t)
                return
            }
            root.pokedUntilMs = t + (root.pokeCount >= 4 ? 1200 : 750)
            root.showSlotFlash(root.pokeCount >= 4
                ? (root.isZh ? "别戳啦!" : "Hey!")
                : (root.isZh ? "哎呀!" : "Oop!"), 1400)
            buddyCanvas.requestPaint()
            return
        }

        if (zone === "right")
            root.handleRightSingleClick()
    }

    Timer {
        id: clickBurstTimer
        interval: 290
        repeat: false
        onTriggered: root.flushClickBurst()
    }

    Timer {
        id: holdChargeTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!root._consumedPressAndHold && !root.isPettingDrag)
                root.isHoldCharging = true
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        pressAndHoldInterval: 550
        preventStealing: root._petPressStartedInHead
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            root._consumedPressAndHold = false
            root.isPettingDrag = false
            root._petPressStartedInHead = false
            root._petStrokeDir = 0
            root._petStrokeCount = 0
            root._petTriggeredThisPress = false
            if (mouse.button === Qt.MiddleButton) {
                if (root.liveMode)
                    root.speakPetChatter("middleEgg", true, true)
                return
            }
            if (mouse.button !== Qt.LeftButton) return
            root._pressOriginX = mouse.x
            root._pressOriginY = mouse.y
            const pressZone = (root.vertical || mouse.x <= buddyCanvas.width) ? "left" : "right"
            if (clickBurstTimer.running) {
                if (root._tapBurstZone !== pressZone) {
                    clickBurstTimer.stop()
                    root.flushClickBurst()
                } else {
                    clickBurstTimer.stop()
                }
            }
            if (pressZone === "left") {
                const now = Date.now()
                root.nowMs = now
                root._petPressStartedInHead = root.isInUpperHead(mouse.x, mouse.y)
                root._petStartX = mouse.x
                root._petStartY = mouse.y
                root._petStrokeOriginX = mouse.x
                root._petStrokePeakX = mouse.x
                holdChargeTimer.restart()
            }
        }
        onPositionChanged: mouse => {
            if (!(mouse.buttons & Qt.LeftButton) || !root._petPressStartedInHead || root._petTriggeredThisPress)
                return
            if (!root.isPettingDrag) {
                if (root._consumedPressAndHold)
                    return
                if (Math.hypot(mouse.x - root._petStartX, mouse.y - root._petStartY) < 6)
                    return
                if (!root.isInUpperHeadKeep(mouse.x, mouse.y)) {
                    root._petPressStartedInHead = false
                    holdChargeTimer.stop()
                    root.isHoldCharging = false
                    return
                }
                root.isPettingDrag = true
                holdChargeTimer.stop()
                clickBurstTimer.stop()
                root._tapBurstCount = 0
                root._tapBurstZone = ""
                root.isHoldCharging = false
                root._consumedPressAndHold = true
                root._petStrokeDir = mouse.x >= root._petStartX ? 1 : -1
                root._petStrokeOriginX = root._petStartX
                root._petStrokePeakX = mouse.x
                return
            }
            if (!root.isInUpperHeadKeep(mouse.x, mouse.y)) {
                root._petPressStartedInHead = false
                root.isPettingDrag = false
                root._petStrokeCount = 0
                root._petStrokeDir = 0
                return
            }
            const minStrokePx = 8
            if (root._petStrokeDir === 1) {
                if (mouse.x > root._petStrokePeakX)
                    root._petStrokePeakX = mouse.x
                else if (root._petStrokePeakX - mouse.x >= minStrokePx) {
                    if (root._petStrokePeakX - root._petStrokeOriginX >= minStrokePx)
                        root._petStrokeCount += 1
                    root._petStrokeDir = -1
                    root._petStrokeOriginX = root._petStrokePeakX
                    root._petStrokePeakX = mouse.x
                }
            } else if (root._petStrokeDir === -1) {
                if (mouse.x < root._petStrokePeakX)
                    root._petStrokePeakX = mouse.x
                else if (mouse.x - root._petStrokePeakX >= minStrokePx) {
                    if (root._petStrokeOriginX - root._petStrokePeakX >= minStrokePx)
                        root._petStrokeCount += 1
                    root._petStrokeDir = 1
                    root._petStrokeOriginX = root._petStrokePeakX
                    root._petStrokePeakX = mouse.x
                }
            }
            const effectiveStrokes = root._petStrokeCount
                + (Math.abs(root._petStrokePeakX - root._petStrokeOriginX) >= minStrokePx ? 1 : 0)
            if (effectiveStrokes >= 4) {
                const tNow = Date.now()
                root.nowMs = tNow
                root.triggerPettingSuccess(tNow)
            }
        }
        onReleased: mouse => {
            holdChargeTimer.stop()
            const consumed = root._consumedPressAndHold
            root.isHoldCharging = false
            root.isPettingDrag = false
            root._petPressStartedInHead = false
            if (mouse.button !== Qt.LeftButton || consumed)
                return
            if (Math.hypot(mouse.x - root._pressOriginX, mouse.y - root._pressOriginY) >= 10)
                return

            const zone = (root.vertical || mouse.x <= buddyCanvas.width) ? "left" : "right"
            if (root._tapBurstCount > 0 && root._tapBurstZone !== zone)
                root.flushClickBurst()
            root._tapBurstZone = zone
            root._tapBurstX = mouse.x
            root._tapBurstCount += 1

            const tNow = Date.now()
            root.nowMs = tNow
            if (zone === "left") {
                if (root._tapBurstCount >= 5) {
                    root.triggerGrumpy(tNow)
                    return
                }
                if (root._tapBurstCount >= 3) {
                    root.pokedUntilMs = tNow + 650
                    root.showSlotFlash(root._tapBurstCount >= 4
                        ? (root.isZh ? "别戳啦!" : "Hey!")
                        : (root.isZh ? "哎呀!" : "Oop!"), 1200)
                    buddyCanvas.requestPaint()
                }
                clickBurstTimer.restart()
            } else {
                if (root._tapBurstCount >= 2) {
                    clickBurstTimer.stop()
                    root._tapBurstCount = 0
                    root._tapBurstZone = ""
                    root.handleDoubleClick()
                    return
                }
                clickBurstTimer.restart()
            }
        }
        onCanceled: {
            holdChargeTimer.stop()
            root.isHoldCharging = false
            root.isPettingDrag = false
            root._petPressStartedInHead = false
        }
        onPressAndHold: mouse => {
            if (!root._consumedPressAndHold && !root.isPettingDrag
                    && mouse.button === Qt.LeftButton && (root.vertical || mouse.x <= buddyCanvas.width)) {
                root._consumedPressAndHold = true
                holdChargeTimer.stop()
                clickBurstTimer.stop()
                root._tapBurstCount = 0
                root._tapBurstZone = ""
                root.startFeedingSequence()
            }
        }
    }

    // ── Core second ticker: timer engine + cross-widget event evaluator + idle tips
    Timer {
        interval: 400
        repeat: true
        running: (root._activeVisible && (root.isPoked || root.isGrumpy || root.isDizzy || root.isHappy || root.isFed || root.isHoldCharging || root.isPettingDrag || root.hasFlash))
            || (root.liveMode && !root.sessionLocked && root.timerPhase !== "idle")
        onTriggered: {
            const t = Date.now()
            root.nowMs = t
            if (root.liveMode && root.timerPhase !== "idle") {
                const res = TimerEngine.tick(root.timerConfig, root.timerState, t)
                if (res.transitions.length > 0 && root.host && typeof root.host.patchSettings === "function") {
                    root.deferPatchSettings({ timerState: res.state })
                    root.handleTimerTransitions(res.transitions, res.state)
                }
            }
        }
    }

    Timer {
        interval: 2000
        repeat: true
        running: root.liveMode && !root.sessionLocked
        onTriggered: {
            const t = Date.now()
            root.nowMs = t
            const res = Events.evaluateEvents(root._eventTracker, {
                clock: root.clk,
                media: root.med,
                weather: root.wea,
                system: root.sys,
                activity: root.act,
                pim: root.pim
            }, root.linkConfig, root.langCode, t)
            root._eventTracker = res.tracker
            if (res.events.length > 0)
                root.dispatchLinkedEvents(res.events)

            if (root.linkConfig.wellness.idleChatterEnabled && !root.isQuietNow
                    && root.timerPhase !== "breakDue" && !root.breakActive && !root.playingMusic && !root.hotState) {
                const intervalMs = root.linkConfig.wellness.idleChatterMinutes * 60 * 1000
                if (t - root._lastIdleChatterMs >= intervalMs) {
                    root._lastIdleChatterMs = t
                    root.speakWellnessTip("idle", null, true, false)
                }
            }
        }
    }

    Timer {
        interval: 33
        repeat: true
        running: root._activeVisible && (root.isDizzy || root.isHappy || root.isGrumpy
            || root.isHoldCharging || root.isPettingDrag || root.breakDue || root.breakActive
            || root.rightMode === "music" || root.mood === "hot" || root.rainyState
            || root.skin === "robot" || root.skin === "ghost")
        onTriggered: {
            if (root.isDizzy) root.dizzyPhase += 0.38
            root.animPhase += 0.18
        }
    }

    // Gentle sky/weather drift tick (~5Hz)
    Timer {
        interval: 220
        repeat: true
        running: root._activeVisible
        onTriggered: root.scenePhase += 0.16
    }

    Timer {
        interval: 2800
        repeat: true
        running: root._activeVisible && (!root.livePointer || !root.livePointer.available) && !localHover.hovered
        onTriggered: {
            if (root.breakActive || root.breakDue) {
                const side = Math.sin(Date.now() / 1800) * 0.72
                root.idleLookX = side
                root.idleLookY = -0.10
                root.targetGazeX = side
                root.targetGazeY = -0.10
                return
            }
            const angles = [
                [-0.55, -0.15], [0.55, -0.12], [0.0, 0.25], [-0.25, 0.08], [0.38, 0.08]
            ]
            const pick = angles[Math.floor(Math.random() * angles.length)]
            root.idleLookX = pick[0]
            root.idleLookY = pick[1]
            root.targetGazeX = pick[0]
            root.targetGazeY = pick[1]
        }
    }

    Timer {
        interval: root.breakDue ? 1500 : (3000 + Math.random() * 2600)
        repeat: true
        running: root._activeVisible && !root.isPoked && !root.isDizzy && !root.isHappy
        onTriggered: {
            root.blinkAmount = 1.0
            blinkOpenTimer.restart()
            interval = root.breakDue ? 1500 : (3000 + Math.random() * 2600)
        }
    }
    Timer {
        id: blinkOpenTimer
        interval: 115
        repeat: false
        onTriggered: root.blinkAmount = 0.0
    }

    // ── Atmospheric Mini Scene Backdrop Canvas ────────────────────────────
    Canvas {
        id: sceneCanvas
        anchors.fill: parent
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Component.onCompleted: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const w = width
            const h = height
            if (w < 16 || h < 16) return

            ctx.save()
            ctx.fillStyle = root.material
                ? Qt.alpha(root.ink, 0.08).toString()
                : "rgba(255, 255, 255, 0.14)"
            ctx.beginPath()
            ctx.moveTo(0, h)
            ctx.lineTo(0, h * 0.78)
            ctx.quadraticCurveTo(w * 0.25, h * 0.66, w * 0.56, h * 0.80)
            ctx.quadraticCurveTo(w * 0.82, h * 0.90, w, h * 0.74)
            ctx.lineTo(w, h)
            ctx.closePath()
            ctx.fill()
            ctx.restore()

            const t = root.scenePhase
            const decoCol = root.material ? Qt.alpha(root.ink, 0.30).toString() : "rgba(255, 255, 255, 0.40)"
            const softCol = root.material ? Qt.alpha(root.ink, 0.16).toString() : "rgba(255, 255, 255, 0.22)"

            if (root.mood === "breakDue") {
                ctx.save()
                ctx.fillStyle = root.isLongBreakVisual ? "rgba(251, 191, 36, 0.55)" : "rgba(52, 211, 153, 0.50)"
                const pts = [[0.14, 0.24], [0.42, 0.16], [0.84, 0.22], [0.68, 0.72]]
                for (let i = 0; i < pts.length; ++i) {
                    const r = 1.6 + 0.8 * Math.sin(t + i * 1.4)
                    ctx.beginPath()
                    ctx.arc(w * pts[i][0], h * pts[i][1], r, 0, Math.PI * 2)
                    ctx.fill()
                }
                ctx.restore()
            } else if (root.rainyState) {
                ctx.save()
                ctx.strokeStyle = decoCol
                ctx.lineWidth = 1.1
                ctx.lineCap = "round"
                for (let i = 0; i < 6; ++i) {
                    const rx = ((i * 0.18 + t * 0.04) % 1.0) * w
                    const ry = ((i * 0.29 + t * 0.12) % 0.85) * h
                    ctx.beginPath()
                    ctx.moveTo(rx, ry)
                    ctx.lineTo(rx - 3, ry + 6)
                    ctx.stroke()
                }
                ctx.restore()
            } else if (root.playingMusic) {
                ctx.save()
                ctx.fillStyle = decoCol
                ctx.font = "10px sans-serif"
                const yOff = Math.sin(t * 0.9) * 2
                ctx.fillText("♪", w * 0.10, h * 0.30 + yOff)
                ctx.fillText("♫", w * 0.44, h * 0.24 - yOff)
                ctx.restore()
            } else if (root.isNight) {
                ctx.save()
                const mx = w * 0.14
                const my = h * 0.26
                ctx.fillStyle = "rgba(253, 224, 71, 0.78)"
                ctx.beginPath()
                ctx.arc(mx, my, 4.8, 0, Math.PI * 2)
                ctx.fill()
                ctx.globalCompositeOperation = "destination-out"
                ctx.beginPath()
                ctx.arc(mx + 2.4, my - 1.4, 4.2, 0, Math.PI * 2)
                ctx.fill()
                ctx.globalCompositeOperation = "source-over"

                const stars = [[0.36, 0.20], [0.48, 0.34], [0.88, 0.18], [0.62, 0.18]]
                for (let s = 0; s < stars.length; ++s) {
                    const a = 0.25 + 0.45 * Math.abs(Math.sin(t * 0.7 + s * 1.5))
                    ctx.fillStyle = "rgba(255, 255, 255, " + a.toFixed(2) + ")"
                    ctx.beginPath()
                    ctx.arc(w * stars[s][0], h * stars[s][1], 1.2, 0, Math.PI * 2)
                    ctx.fill()
                }
                ctx.restore()
            } else {
                ctx.save()
                ctx.fillStyle = root.isSunset ? "rgba(251, 146, 60, 0.75)" : "rgba(250, 204, 21, 0.78)"
                ctx.beginPath()
                ctx.arc(w * 0.12, h * 0.26, 4.5, 0, Math.PI * 2)
                ctx.fill()

                const drift = Math.sin(t * 0.25) * 4
                ctx.fillStyle = softCol
                const clouds = [[w * 0.38 + drift, h * 0.24], [w * 0.76 - drift, h * 0.22]]
                for (let c = 0; c < clouds.length; ++c) {
                    const cx0 = clouds[c][0]
                    const cy0 = clouds[c][1]
                    ctx.beginPath()
                    ctx.arc(cx0, cy0, 4.2, 0, Math.PI * 2)
                    ctx.arc(cx0 + 5, cy0 - 1.5, 5.0, 0, Math.PI * 2)
                    ctx.arc(cx0 + 10, cy0, 3.8, 0, Math.PI * 2)
                    ctx.fill()
                }
                ctx.restore()
            }
        }
    }

    // ── Left Peeking Character Canvas ─────────────────────────────────────
    Canvas {
        id: buddyCanvas
        anchors {
            left: parent.left
            top: parent.top
            bottom: parent.bottom
        }
        width: root.vertical ? parent.width : Math.round(parent.width * 0.46)
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Component.onCompleted: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const w = width
            const h = height
            if (w < 18 || h < 18) return

            const m = root.mood
            const skin = root.skin
            const fStage = (m === "fed") ? root.feedStage : ""
            const chewU = (fStage === "chew") ? Math.min(1.0, Math.max(0.0, (root.feedMs - 1050.0) / 1350.0)) : 0.0
            const chewWave = (fStage === "chew") ? (0.5 - 0.5 * Math.cos(chewU * Math.PI * 6.0)) : 0.0
            const happyFeedU = (fStage === "happy") ? Math.min(1.0, Math.max(0.0, (root.feedMs - 2400.0) / 1200.0)) : 0.0
            const bobY = (m === "music") ? Math.sin(root.animPhase) * 1.8
                : (fStage === "fly" ? Math.sin(Math.min(1.0, root.feedMs / 1050.0) * Math.PI) * -1.6
                : (fStage === "chew" ? (-chewWave * 1.5)
                : (fStage === "happy" ? (-Math.sin(happyFeedU * Math.PI) * 1.6)
                : (m === "happy" ? -(0.5 - 0.5 * Math.cos(root.animPhase * 0.72)) * 1.8
                : (root.isPettingDrag ? Math.sin(root.animPhase * 1.0) * 0.6
                : (root.isHoldCharging ? Math.sin(root.animPhase * 1.6) * 0.5
                : (skin === "ghost" ? Math.sin(root.animPhase * 0.65) * 1.4 : 0)))))))
            const duckY = root.duckAmount * (h * 0.14)
            const shakeX = (m === "hot") ? Math.sin(root.animPhase * 2.2) * 0.9
                : (m === "grumpy" ? Math.sin(root.animPhase * 3.0) * 1.2 : 0)

            const headW = Math.min(w * 0.78, h * 1.12)
            const headR = headW * 0.44
            const cx = w * 0.5 + shakeX
            const baseY = h - Math.max(2, h * 0.05)
            const headCy = baseY - headR * 0.74 + bobY + duckY

            const frameInk = root.material
                ? root.ink.toString()
                : (root.isDark ? "rgba(255,255,255,0.92)" : "rgba(30,41,59,0.92)")
            const accentStr = root.accentCol.toString()

            if (m === "breakDue") {
                ctx.save()
                ctx.fillStyle = root.isLongBreakVisual ? "rgba(245, 158, 11, 0.25)" : "rgba(16, 185, 129, 0.24)"
                ctx.beginPath()
                ctx.arc(cx, headCy, headR * 1.24, 0, Math.PI * 2)
                ctx.fill()
                ctx.restore()
            } else if (root.isHoldCharging && m !== "fed" && m !== "grumpy") {
                ctx.save()
                const pulse = 0.20 + 0.12 * Math.sin(root.animPhase * 2.2)
                ctx.fillStyle = "rgba(251, 191, 36, " + pulse.toFixed(2) + ")"
                ctx.beginPath()
                ctx.arc(cx, headCy, headR * 1.18, 0, Math.PI * 2)
                ctx.fill()
                ctx.restore()
            }

            let bodyFill = "#1e293b"
            let bodyStroke = "rgba(255,255,255,0.20)"
            if (skin === "cat") {
                bodyFill = m === "hot" ? "#451a1a" : "#1c202a"
                bodyStroke = root.isDark ? "rgba(255,255,255,0.24)" : "rgba(15,23,42,0.30)"

                const twitch = root.smoothGazeX * 1.5
                ctx.save()
                ctx.fillStyle = bodyFill
                ctx.strokeStyle = bodyStroke
                ctx.lineWidth = 1.2
                ctx.lineJoin = "round"
                ctx.beginPath()
                ctx.moveTo(cx - headR * 0.84, headCy - headR * 0.25)
                ctx.lineTo(cx - headR * 0.92 + twitch, headCy - headR * 1.12)
                ctx.lineTo(cx - headR * 0.25, headCy - headR * 0.78)
                ctx.closePath()
                ctx.fill()
                ctx.stroke()
                ctx.beginPath()
                ctx.moveTo(cx + headR * 0.84, headCy - headR * 0.25)
                ctx.lineTo(cx + headR * 0.92 + twitch, headCy - headR * 1.12)
                ctx.lineTo(cx + headR * 0.25, headCy - headR * 0.78)
                ctx.closePath()
                ctx.fill()
                ctx.stroke()
                ctx.fillStyle = "rgba(244, 114, 182, 0.58)"
                ctx.beginPath()
                ctx.moveTo(cx - headR * 0.72, headCy - headR * 0.42)
                ctx.lineTo(cx - headR * 0.78 + twitch, headCy - headR * 0.92)
                ctx.lineTo(cx - headR * 0.36, headCy - headR * 0.68)
                ctx.closePath()
                ctx.fill()
                ctx.beginPath()
                ctx.moveTo(cx + headR * 0.72, headCy - headR * 0.42)
                ctx.lineTo(cx + headR * 0.78 + twitch, headCy - headR * 0.92)
                ctx.lineTo(cx + headR * 0.36, headCy - headR * 0.68)
                ctx.closePath()
                ctx.fill()
                ctx.restore()
            } else if (skin === "robot") {
                bodyFill = root.material ? "#334155" : "#273449"
                bodyStroke = "rgba(148, 163, 184, 0.50)"
                ctx.save()
                ctx.strokeStyle = frameInk
                ctx.lineWidth = 1.6
                ctx.beginPath()
                ctx.moveTo(cx, headCy - headR * 0.82)
                ctx.lineTo(cx + root.smoothGazeX * 2, headCy - headR * 1.24)
                ctx.stroke()
                const pulse = 0.55 + 0.45 * Math.sin(root.animPhase * 0.9)
                ctx.fillStyle = m === "hot" ? "#ef4444"
                    : (m === "breakDue" ? (root.isLongBreakVisual ? "#f59e0b" : "#10b981")
                    : (m === "happy" ? "#f472b6" : ("rgba(56, 189, 248, " + pulse.toFixed(2) + ")")))
                ctx.beginPath()
                ctx.arc(cx + root.smoothGazeX * 2, headCy - headR * 1.28, Math.max(2.2, headR * 0.16), 0, Math.PI * 2)
                ctx.fill()
                ctx.restore()
            } else if (skin === "ghost") {
                bodyFill = "#f1f5f9"
                bodyStroke = "rgba(15, 23, 42, 0.20)"
            } else {
                bodyFill = m === "hot" ? "#f97316" : accentStr
                bodyStroke = root.isDark ? "rgba(255,255,255,0.26)" : "rgba(15,23,42,0.20)"
            }

            // Head & torso dome
            ctx.save()
            ctx.beginPath()
            ctx.arc(cx, headCy, headR, Math.PI * 0.92, Math.PI * 2.08)
            ctx.lineTo(cx + headR * 0.96, h)
            ctx.lineTo(cx - headR * 0.96, h)
            ctx.closePath()
            ctx.fillStyle = bodyFill
            ctx.fill()
            ctx.strokeStyle = bodyStroke
            ctx.lineWidth = 1.2
            ctx.stroke()
            ctx.restore()

            // Mini headphones prop when listening to music (cat/glasses/ghost)
            if (root.playingMusic && skin !== "robot") {
                ctx.save()
                ctx.strokeStyle = root.musicColor.toString()
                ctx.lineWidth = Math.max(2.0, headR * 0.14)
                ctx.beginPath()
                ctx.arc(cx, headCy, headR * 1.06, Math.PI * 1.10, Math.PI * 1.90)
                ctx.stroke()
                ctx.fillStyle = root.musicColor.toString()
                const cupW = Math.max(3.2, headR * 0.24)
                const cupH = Math.max(6.0, headR * 0.44)
                ctx.beginPath()
                ctx.roundedRect(cx - headR * 1.10, headCy - cupH * 0.5, cupW, cupH, cupW * 0.45, cupW * 0.45)
                ctx.roundedRect(cx + headR * 1.10 - cupW, headCy - cupH * 0.5, cupW, cupH, cupW * 0.45, cupW * 0.45)
                ctx.fill()
                ctx.restore()
            }

            // Rainy mini umbrella prop on upper right of head
            if (root.rainyState && !root.playingMusic) {
                ctx.save()
                const ux = cx + headR * 0.84
                const uy = headCy - headR * 0.85
                const ur = Math.max(5.5, headR * 0.48)
                ctx.translate(ux, uy)
                ctx.rotate(0.24 + Math.sin(root.animPhase * 0.35) * 0.06)
                ctx.fillStyle = "#38bdf8"
                ctx.beginPath()
                ctx.arc(0, 0, ur, Math.PI, 0)
                ctx.closePath()
                ctx.fill()
                ctx.strokeStyle = frameInk
                ctx.lineWidth = 1.3
                ctx.beginPath()
                ctx.moveTo(0, 0)
                ctx.lineTo(0, ur * 1.05)
                ctx.arc(-ur * 0.18, ur * 1.05, ur * 0.18, 0, Math.PI)
                ctx.stroke()
                ctx.restore()
            }

            const eyeR = headR * (skin === "glasses" ? 0.34 : 0.30)
            const eyeGap = headR * 0.24
            const eyeY = headCy - headR * 0.06
            const leftEx = cx - eyeR - eyeGap * 0.5
            const rightEx = cx + eyeR + eyeGap * 0.5
            const centers = [leftEx, rightEx]

            for (let i = 0; i < 2; ++i) {
                const ex = centers[i]
                const sign = i === 0 ? 1 : -1

                ctx.save()
                ctx.beginPath()
                ctx.arc(ex, eyeY, eyeR, 0, Math.PI * 2)
                ctx.fillStyle = (skin === "cat") ? "#fde047"
                    : (skin === "robot" ? "#0f172a" : "#ffffff")
                ctx.fill()
                ctx.clip()

                if (m === "happy" || (m === "fed" && (fStage === "chew" || fStage === "happy"))) {
                    ctx.strokeStyle = (skin === "robot") ? "#f472b6" : "#111827"
                    ctx.lineWidth = Math.max(1.8, eyeR * 0.24)
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    ctx.arc(ex, eyeY + eyeR * 0.22, eyeR * 0.55, Math.PI * 1.15, Math.PI * 1.85)
                    ctx.stroke()
                } else if ((m === "fed" && fStage === "fly") || (root.isHoldCharging && m !== "grumpy")) {
                    ctx.fillStyle = "#f59e0b"
                    const sr = eyeR * (root.isHoldCharging ? 0.50 : 0.62)
                    const sp = (m === "fed") ? Math.min(1.0, Math.max(0.0, (root.feedMs - 260.0) / 600.0)) : 0.0
                    const sOffX = (m === "fed") ? (0.42 - sp * 0.42) * eyeR * 0.34 : 0
                    const sOffY = (m === "fed") ? (-0.28 + sp * 0.50) * eyeR * 0.28 : 0
                    const sx0 = ex + sOffX
                    const sy0 = eyeY + sOffY
                    ctx.beginPath()
                    ctx.moveTo(sx0, sy0 - sr)
                    ctx.lineTo(sx0 + sr * 0.30, sy0 - sr * 0.30)
                    ctx.lineTo(sx0 + sr, sy0)
                    ctx.lineTo(sx0 + sr * 0.30, sy0 + sr * 0.30)
                    ctx.lineTo(sx0, sy0 + sr)
                    ctx.lineTo(sx0 - sr * 0.30, sy0 + sr * 0.30)
                    ctx.lineTo(sx0 - sr, sy0)
                    ctx.lineTo(sx0 - sr * 0.30, sy0 - sr * 0.30)
                    ctx.closePath()
                    ctx.fill()
                } else if (m === "poked" || m === "grumpy") {
                    ctx.strokeStyle = (skin === "robot") ? "#38bdf8" : "#111827"
                    ctx.lineWidth = Math.max(1.8, eyeR * 0.22)
                    ctx.lineCap = "round"
                    ctx.lineJoin = "round"
                    const s = eyeR * 0.45
                    ctx.beginPath()
                    if (i === 0) {
                        ctx.moveTo(ex - s * 0.7, eyeY - s * 0.6)
                        ctx.lineTo(ex + s * 0.45, eyeY)
                        ctx.lineTo(ex - s * 0.7, eyeY + s * 0.6)
                    } else {
                        ctx.moveTo(ex + s * 0.7, eyeY - s * 0.6)
                        ctx.lineTo(ex - s * 0.45, eyeY)
                        ctx.lineTo(ex + s * 0.7, eyeY + s * 0.6)
                    }
                    ctx.stroke()
                } else if (m === "dizzy") {
                    ctx.strokeStyle = (skin === "robot") ? "#38bdf8" : "#1e293b"
                    ctx.lineWidth = Math.max(1.3, eyeR * 0.16)
                    ctx.beginPath()
                    for (let k = 0; k <= 30; ++k) {
                        const t = k / 30
                        const a = root.dizzyPhase + t * Math.PI * 4.6
                        const r = t * eyeR * 0.72
                        const px = ex + Math.cos(a) * r
                        const py = eyeY + Math.sin(a) * r
                        if (k === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.stroke()
                } else {
                    let gx = root.smoothGazeX
                    let gy = root.smoothGazeY
                    if (root.crossEyed) {
                        gx = sign * 0.68
                        gy = 0.08
                    }
                    const pBaseR = eyeR * 0.48 * root.pupilScale
                    const maxTravel = Math.max(0, eyeR - pBaseR - 1)
                    const px = ex + gx * maxTravel
                    const py = eyeY + gy * maxTravel

                    if (skin === "cat") {
                        const slitW = eyeR * (root.isDark ? 0.36 : 0.20) * root.pupilScale
                        const slitH = eyeR * 0.74
                        ctx.beginPath()
                        ctx.ellipse(px - slitW, py - slitH, slitW * 2, slitH * 2)
                        ctx.fillStyle = "#111827"
                        ctx.fill()
                        ctx.beginPath()
                        ctx.arc(px - slitW * 0.35, py - slitH * 0.45, Math.max(1.1, eyeR * 0.16), 0, Math.PI * 2)
                        ctx.fillStyle = "rgba(255,255,255,0.88)"
                        ctx.fill()
                    } else if (skin === "robot") {
                        ctx.beginPath()
                        ctx.arc(px, py, pBaseR, 0, Math.PI * 2)
                        ctx.fillStyle = m === "hot" ? "#f87171"
                            : (m === "breakDue" ? (root.isLongBreakVisual ? "#fbbf24" : "#34d399") : "#38bdf8")
                        ctx.fill()
                    } else {
                        ctx.beginPath()
                        ctx.arc(px, py, pBaseR, 0, Math.PI * 2)
                        ctx.fillStyle = m === "breakDue"
                            ? (root.isLongBreakVisual ? "#d97706" : "#059669") : "#111827"
                        ctx.fill()
                        ctx.beginPath()
                        ctx.arc(px - pBaseR * 0.32, py - pBaseR * 0.34, Math.max(1.2, pBaseR * 0.28), 0, Math.PI * 2)
                        ctx.fillStyle = "rgba(255,255,255,0.92)"
                        ctx.fill()
                    }

                    const droop = Math.max((m === "sleepy") ? 0.46 : 0.0, root.isPettingDrag ? 0.34 : 0.0)
                    const closeFrac = Math.max(root.blinkAmount, droop)
                    if (closeFrac > 0.02) {
                        ctx.fillStyle = bodyFill
                        ctx.fillRect(ex - eyeR - 2, eyeY - eyeR - 2, eyeR * 2 + 4, eyeR * 2 * Math.min(1, closeFrac) + 2)
                    }
                }
                ctx.restore()

                if (skin === "glasses") {
                    ctx.save()
                    ctx.beginPath()
                    ctx.arc(ex, eyeY, eyeR + 1.2, 0, Math.PI * 2)
                    ctx.strokeStyle = frameInk
                    ctx.lineWidth = Math.max(1.4, eyeR * 0.20)
                    ctx.stroke()
                    ctx.restore()
                }
            }

            if (skin === "glasses") {
                ctx.save()
                ctx.strokeStyle = frameInk
                ctx.lineWidth = Math.max(1.4, eyeR * 0.18)
                ctx.beginPath()
                ctx.moveTo(leftEx + eyeR, eyeY - eyeR * 0.15)
                ctx.quadraticCurveTo(cx, eyeY - eyeR * 0.45, rightEx - eyeR, eyeY - eyeR * 0.15)
                ctx.stroke()
                ctx.restore()
            } else if (skin === "cat") {
                ctx.save()
                ctx.fillStyle = "#f472b6"
                ctx.beginPath()
                ctx.arc(cx, eyeY + eyeR * 0.72, Math.max(1.3, headR * 0.08), 0, Math.PI * 2)
                ctx.fill()
                ctx.strokeStyle = "rgba(255,255,255,0.34)"
                ctx.lineWidth = 1.0
                ctx.beginPath()
                ctx.moveTo(cx - headR * 0.46, eyeY + eyeR * 0.55)
                ctx.lineTo(cx - headR * 0.94, eyeY + eyeR * 0.42)
                ctx.moveTo(cx - headR * 0.46, eyeY + eyeR * 0.85)
                ctx.lineTo(cx - headR * 0.92, eyeY + eyeR * 0.96)
                ctx.moveTo(cx + headR * 0.46, eyeY + eyeR * 0.55)
                ctx.lineTo(cx + headR * 0.94, eyeY + eyeR * 0.42)
                ctx.moveTo(cx + headR * 0.46, eyeY + eyeR * 0.85)
                ctx.lineTo(cx + headR * 0.92, eyeY + eyeR * 0.96)
                ctx.stroke()
                ctx.restore()
            } else if (skin === "ghost") {
                ctx.save()
                ctx.fillStyle = (m === "happy" || m === "fed") ? "rgba(244, 114, 182, 0.62)" : "rgba(244, 114, 182, 0.42)"
                ctx.beginPath()
                ctx.arc(leftEx - eyeR * 0.2, eyeY + eyeR * 0.95, eyeR * 0.34, 0, Math.PI * 2)
                ctx.arc(rightEx + eyeR * 0.2, eyeY + eyeR * 0.95, eyeR * 0.34, 0, Math.PI * 2)
                ctx.fill()
                ctx.restore()
            }

            if (skin !== "ghost" && (m === "happy" || m === "fed" || root.isHoldCharging || root.isPettingDrag)) {
                ctx.save()
                ctx.fillStyle = (m === "fed" && fStage === "happy") ? "rgba(244, 114, 182, 0.55)" : "rgba(244, 114, 182, 0.42)"
                ctx.beginPath()
                ctx.arc(leftEx - eyeR * 0.25, eyeY + eyeR * 0.94, eyeR * 0.32, 0, Math.PI * 2)
                ctx.arc(rightEx + eyeR * 0.25, eyeY + eyeR * 0.94, eyeR * 0.32, 0, Math.PI * 2)
                ctx.fill()
                ctx.restore()
            }

            // Expressive mouth during hold-charge, petting drag, feeding stages, and head-petting
            if (m === "fed" || m === "happy" || (root.isHoldCharging && m !== "grumpy") || (root.isPettingDrag && m !== "grumpy")) {
                const mouthY = eyeY + eyeR * 1.12
                ctx.save()
                if (fStage === "fly" || (root.isHoldCharging && m !== "fed")) {
                    const openP = (fStage === "fly") ? Math.min(1.0, Math.max(0.0, (root.feedMs - 150.0) / 720.0)) : 0.5
                    const mr = Math.max(1.4, headR * (0.08 + 0.07 * openP))
                    ctx.fillStyle = "#9f1239"
                    ctx.strokeStyle = "#fb7185"
                    ctx.lineWidth = 1.0
                    ctx.beginPath()
                    ctx.arc(cx, mouthY, mr, 0, Math.PI * 2)
                    ctx.fill()
                    ctx.stroke()
                } else if (fStage === "chew") {
                    const chewOpen = 0.16 + 0.84 * chewWave
                    const mw = Math.max(2.6, headR * 0.20)
                    const mh = Math.max(1.2, headR * 0.16 * chewOpen)
                    ctx.fillStyle = "#9f1239"
                    ctx.beginPath()
                    ctx.ellipse(cx - mw, mouthY - mh, mw * 2, mh * 2)
                    ctx.fill()
                    if (chewOpen > 0.52) {
                        ctx.fillStyle = "#fb7185"
                        ctx.beginPath()
                        ctx.arc(cx, mouthY + mh * 0.25, mw * 0.45, 0, Math.PI)
                        ctx.fill()
                    }
                } else {
                    const wr = Math.max(1.9, headR * 0.13)
                    ctx.strokeStyle = (skin === "robot") ? "#f472b6" : "#fda4af"
                    ctx.lineWidth = Math.max(1.3, headR * 0.08)
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    ctx.arc(cx - wr, mouthY - wr * 0.2, wr, 0.15, Math.PI - 0.1)
                    ctx.arc(cx + wr, mouthY - wr * 0.2, wr, 0.1, Math.PI - 0.15)
                    ctx.stroke()
                }
                ctx.restore()
            }

            // Paws (lift up when poked, feeding, or stretching on break)
            const pawR = Math.max(3.2, headR * 0.28)
            const pawY = h - pawR * 0.42
            const stretchWave = (m === "breakDue") ? Math.abs(Math.sin(root.animPhase * 0.35)) * pawR * 0.65 : 0
            const feedPaw = (m === "fed" && root.feedMs < 2400)
                ? Math.sin(Math.min(1.0, root.feedMs / 2400.0) * Math.PI) * pawR * 0.52 : 0
            const pawLift = root.isPoked ? -pawR * 0.55 : -Math.max(stretchWave, feedPaw)
            ctx.save()
            ctx.fillStyle = bodyFill
            ctx.strokeStyle = bodyStroke
            ctx.lineWidth = 1.2
            const pawXs = [cx - headR * 0.72, cx + headR * 0.72]
            for (let p = 0; p < 2; ++p) {
                ctx.beginPath()
                ctx.arc(pawXs[p], pawY + pawLift, pawR, 0, Math.PI * 2)
                ctx.fill()
                ctx.stroke()
            }
            ctx.restore()

            // Long-break warm teacup prop
            if (root.isLongBreakVisual && (root.breakDue || root.breakActive) && !root.vertical) {
                ctx.save()
                const tx = cx + headR * 0.94
                const ty = h - pawR * 1.15
                const cw = Math.max(5.5, headR * 0.34)
                const ch = Math.max(5.0, headR * 0.30)
                ctx.fillStyle = "#fef3c7"
                ctx.strokeStyle = "#d97706"
                ctx.lineWidth = 1.0
                ctx.beginPath()
                ctx.roundedRect(tx - cw * 0.5, ty, cw, ch, 2, 2)
                ctx.fill()
                ctx.stroke()
                ctx.strokeStyle = "rgba(255,255,255,0.65)"
                ctx.lineWidth = 1.0
                const steamOff = Math.sin(root.animPhase * 0.6) * 1.2
                ctx.beginPath()
                ctx.moveTo(tx - 1.5, ty - 1.5)
                ctx.quadraticCurveTo(tx - 1.5 + steamOff, ty - 4.5, tx - 0.5, ty - 7)
                ctx.moveTo(tx + 1.5, ty - 1.5)
                ctx.quadraticCurveTo(tx + 1.5 - steamOff, ty - 4.5, tx + 2.0, ty - 7)
                ctx.stroke()
                ctx.restore()
            }

            // Soft fading floating hearts when petted or happily full
            if (m === "happy" || (m === "fed" && fStage === "happy")) {
                const drawSoftHeart = (hx, hy, hr, col, alpha) => {
                    if (alpha <= 0.02) return
                    ctx.save()
                    ctx.globalAlpha = Math.min(1.0, Math.max(0.0, alpha))
                    ctx.fillStyle = col
                    ctx.beginPath()
                    ctx.moveTo(hx, hy + hr * 0.48)
                    ctx.bezierCurveTo(hx - hr * 1.15, hy - hr * 0.25, hx - hr * 0.60, hy - hr * 1.05, hx, hy - hr * 0.36)
                    ctx.bezierCurveTo(hx + hr * 0.60, hy - hr * 1.05, hx + hr * 1.15, hy - hr * 0.25, hx, hy + hr * 0.48)
                    ctx.closePath()
                    ctx.fill()
                    ctx.restore()
                }
                const hr = Math.max(3.6, headR * 0.23)
                if (m === "fed") {
                    const u1 = Math.min(1.0, happyFeedU / 0.85)
                    const u2 = Math.min(1.0, Math.max(0.0, (happyFeedU - 0.14) / 0.82))
                    const u3 = Math.min(1.0, Math.max(0.0, (happyFeedU - 0.28) / 0.72))
                    drawSoftHeart(Math.max(8, cx - headR * 0.96), Math.max(6, h * 0.48 - u1 * 11), hr, "#f472b6", Math.sin(u1 * Math.PI))
                    drawSoftHeart(Math.min(w - 8, cx + headR * 0.94), Math.max(5, h * 0.38 - u2 * 11), hr * 1.12, "#ec4899", Math.sin(u2 * Math.PI))
                    drawSoftHeart(Math.min(w - 10, cx + headR * 0.56), Math.max(5, h * 0.24 - u3 * 8), hr * 0.82, "#fb7185", Math.sin(u3 * Math.PI))
                } else {
                    const p1 = root.animPhase * 0.12
                    const u1 = p1 - Math.floor(p1)
                    const p2 = p1 + 0.38
                    const u2 = p2 - Math.floor(p2)
                    const p3 = p1 + 0.72
                    const u3 = p3 - Math.floor(p3)
                    drawSoftHeart(Math.max(8, cx - headR * 0.96), Math.max(6, h * 0.48 - u1 * 11), hr, "#f472b6", Math.sin(u1 * Math.PI))
                    drawSoftHeart(Math.min(w - 8, cx + headR * 0.94), Math.max(5, h * 0.38 - u2 * 11), hr * 1.12, "#ec4899", Math.sin(u2 * Math.PI))
                    drawSoftHeart(Math.min(w - 10, cx + headR * 0.56), Math.max(5, h * 0.24 - u3 * 8), hr * 0.82, "#fb7185", Math.sin(u3 * Math.PI))
                }
            }

            // Crumb & flavor sparkles drifting softly while chewing
            if (m === "fed" && fStage === "chew") {
                ctx.save()
                const cp = chewU
                const easeOut = 1.0 - Math.pow(1.0 - cp, 2)
                const spread = headR * (0.42 + easeOut * 0.58)
                const crumbColor = skin === "robot" ? "#22d3ee"
                    : (skin === "glasses" ? "#93c5fd"
                    : (skin === "ghost" ? "#f472b6" : "#fbbf24"))
                const crumbs = [
                    { a: -2.4, r: 2.0, col: crumbColor },
                    { a: -1.7, r: 1.6, col: "#fde047" },
                    { a: -0.9, r: 2.1, col: crumbColor },
                    { a: -0.4, r: 1.5, col: "#fef08a" }
                ]
                ctx.globalAlpha = Math.sin(cp * Math.PI)
                for (let c = 0; c < crumbs.length; ++c) {
                    const cr = crumbs[c]
                    const dist = spread * (0.55 + c * 0.14)
                    const px0 = cx + Math.cos(cr.a) * dist
                    const py0 = (eyeY + eyeR * 0.85) + Math.sin(cr.a) * dist - easeOut * 4.5
                    ctx.fillStyle = cr.col
                    ctx.beginPath()
                    ctx.arc(px0, py0, cr.r, 0, Math.PI * 2)
                    ctx.fill()
                }
                ctx.restore()
            }

            if (m === "hot") {
                const sx = cx + headR * 0.85
                const sy = headCy - headR * 0.45 + (Math.sin(root.animPhase * 0.7) * 1.6)
                const sr = Math.max(2.0, headR * 0.14)
                ctx.save()
                ctx.fillStyle = "#38bdf8"
                ctx.beginPath()
                ctx.moveTo(sx, sy - sr * 1.4)
                ctx.quadraticCurveTo(sx + sr * 1.1, sy + sr * 0.3, sx, sy + sr * 1.0)
                ctx.quadraticCurveTo(sx - sr * 1.1, sy + sr * 0.3, sx, sy - sr * 1.4)
                ctx.fill()
                ctx.restore()
            } else if (m === "grumpy") {
                ctx.save()
                ctx.strokeStyle = "#ef4444"
                ctx.lineWidth = 1.8
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(leftEx - eyeR * 0.52, eyeY - eyeR * 1.18)
                ctx.lineTo(leftEx + eyeR * 0.48, eyeY - eyeR * 0.82)
                ctx.moveTo(rightEx + eyeR * 0.52, eyeY - eyeR * 1.18)
                ctx.lineTo(rightEx - eyeR * 0.48, eyeY - eyeR * 0.82)
                ctx.stroke()

                // Anime anger cross-mark on upper-right forehead
                const ax = Math.min(w - 9, cx + headR * 0.78)
                const ay = Math.max(9, headCy - headR * 0.66)
                const ar = Math.max(2.6, headR * 0.15)
                ctx.lineWidth = 1.5
                ctx.beginPath()
                ctx.arc(ax - ar * 0.9, ay - ar * 0.9, ar * 0.7, 0.1, Math.PI * 0.45)
                ctx.stroke()
                ctx.beginPath()
                ctx.arc(ax + ar * 0.9, ay - ar * 0.9, ar * 0.7, Math.PI * 0.55, Math.PI * 0.9)
                ctx.stroke()
                ctx.beginPath()
                ctx.arc(ax - ar * 0.9, ay + ar * 0.9, ar * 0.7, -Math.PI * 0.45, -0.1)
                ctx.stroke()
                ctx.beginPath()
                ctx.arc(ax + ar * 0.9, ay + ar * 0.9, ar * 0.7, -Math.PI * 0.9, -Math.PI * 0.55)
                ctx.stroke()
                ctx.restore()
            }
        }

        Image {
            id: snackSprite
            z: 5
            source: root.snackAssetPath
            sourceSize: Qt.size(64, 64)
            width: Math.max(20, Math.round(Math.min(buddyCanvas.width, buddyCanvas.height) * 0.46))
            height: width
            smooth: true
            asynchronous: false
            visible: root.isFed && root.feedMs < 1055
            readonly property real _tMs: root.feedMs
            readonly property real _p0x: buddyCanvas.width * 0.82
            readonly property real _p0y: buddyCanvas.height * 0.24
            readonly property real _p1x: buddyCanvas.width * 0.68
            readonly property real _p1y: Math.max(6, buddyCanvas.height * 0.06)
            readonly property real _p2x: buddyCanvas.width * 0.50
            readonly property real _p2y: buddyCanvas.height * 0.62

            // Stage 1a (0..260ms): Soft pop-in reveal
            readonly property real _a: Math.min(1.0, Math.max(0.0, _tMs / 260.0))
            readonly property real _aInv: _a - 1.0
            readonly property real _popScale: 0.25 + 0.75 * (1.0 + 2.1 * Math.pow(_aInv, 3) + 1.1 * Math.pow(_aInv, 2))

            // Stage 1b (260..860ms): Smooth quadratic Bezier arc to mouth
            readonly property real _u: Math.min(1.0, Math.max(0.0, (_tMs - 260.0) / 600.0))
            readonly property real _s: _u * _u * (3.0 - 2.0 * _u)
            readonly property real _invS: 1.0 - _s
            readonly property real _arcX: _invS * _invS * _p0x + 2.0 * _invS * _s * _p1x + _s * _s * _p2x
            readonly property real _arcY: _invS * _invS * _p0y + 2.0 * _invS * _s * _p1y + _s * _s * _p2y

            // Stage 1c (860..1050ms): Gentle absorption into mouth (no shake)
            readonly property real _v: Math.min(1.0, Math.max(0.0, (_tMs - 860.0) / 190.0))
            readonly property real _e: _v * _v

            x: (_tMs < 260.0 ? _p0x : (_tMs < 860.0 ? _arcX : _p2x)) - width * 0.5
            y: (_tMs < 260.0 ? _p0y : (_tMs < 860.0 ? _arcY : (_p2y + 2.5 * _e))) - height * 0.5
            scale: _tMs < 260.0
                ? _popScale
                : (_tMs < 860.0 ? (1.0 - 0.14 * _s) : Math.max(0.04, 0.86 * (1.0 - 0.84 * _e)))
            rotation: _tMs < 260.0
                ? -14.0
                : (_tMs < 860.0 ? (-14.0 + 22.0 * _s) : (8.0 + 4.0 * _e))
            opacity: _tMs < 260.0
                ? Math.min(1.0, _a * 2.2)
                : (_tMs < 860.0 ? 1.0 : Math.max(0.0, 1.0 - _e))
        }
    }

    // ── Vertical Side-Dock Compact Countdown Badge ─────────────────────────
    Rectangle {
        visible: root.vertical && root.timerPhase !== "idle"
        anchors {
            horizontalCenter: parent.horizontalCenter
            bottom: parent.bottom
            bottomMargin: 2
        }
        width: Math.min(parent.width - 4, miniRow.implicitWidth + 10)
        height: 18
        radius: 9
        color: root.chipBg

        Row {
            id: miniRow
            anchors.centerIn: parent
            spacing: 3

            Canvas {
                id: miniRingCanvas
                width: 12
                height: 12
                anchors.verticalCenter: parent.verticalCenter
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const cx = width / 2
                    const cy = height / 2
                    const r = 4.2
                    ctx.lineWidth = 1.8
                    ctx.lineCap = "round"
                    ctx.strokeStyle = Qt.alpha(root.ink, 0.22).toString()
                    ctx.beginPath()
                    ctx.arc(cx, cy, r, 0, Math.PI * 2)
                    ctx.stroke()

                    if (root.breakDue) {
                        const pulse = 0.65 + 0.35 * Math.sin(root.animPhase * 0.7)
                        ctx.strokeStyle = Qt.alpha(root.phaseColor, pulse).toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, 0, Math.PI * 2)
                        ctx.stroke()
                    } else if (root.remainingRatio > 0.002) {
                        ctx.strokeStyle = root.phaseColor.toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * root.remainingRatio)
                        ctx.stroke()
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                readonly property int m: Math.floor(root.remainingSec / 60)
                readonly property int s: root.remainingSec % 60
                text: root.breakDue
                    ? (root.isZh ? "休!" : "Rest!")
                    : ((m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s)
                color: root.breakDue ? root.phaseColor : root.ink
                font { pixelSize: 9; weight: Font.Bold }
            }
        }
    }

    // ── Right Dynamic Panel (horizontal Dock only) ────────────────────────
    Item {
        visible: !root.vertical
        anchors {
            left: buddyCanvas.right
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            leftMargin: 2
            rightMargin: 2
        }

        // Mode 1: Active Eye-Care Counter-Clockwise Countdown Ring + Round Dots
        Row {
            visible: root.rightMode === "eyecare"
            anchors.centerIn: parent
            spacing: 5

            Canvas {
                id: ringCanvas
                width: Math.min(28, Math.round(root.height * 0.66))
                height: width
                anchors.verticalCenter: parent.verticalCenter
                onWidthChanged: requestPaint()
                Component.onCompleted: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const cx = width / 2
                    const cy = height / 2
                    const r = Math.max(4, Math.min(cx, cy) - 3)
                    ctx.lineWidth = 2.6
                    ctx.lineCap = "round"
                    ctx.strokeStyle = Qt.alpha(root.ink, 0.18).toString()
                    ctx.beginPath()
                    ctx.arc(cx, cy, r, 0, Math.PI * 2)
                    ctx.stroke()

                    if (root.breakDue) {
                        const pulse = 0.65 + 0.35 * Math.sin(root.animPhase * 0.7)
                        ctx.strokeStyle = Qt.alpha(root.phaseColor, pulse).toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, 0, Math.PI * 2)
                        ctx.stroke()
                    } else if (root.remainingRatio > 0.002) {
                        // Start full at 1.0 and shrink counter-clockwise back to 12 o'clock
                        ctx.strokeStyle = root.phaseColor.toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * root.remainingRatio)
                        ctx.stroke()
                    }
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    readonly property int m: Math.floor(root.remainingSec / 60)
                    readonly property int s: root.remainingSec % 60
                    text: (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
                    color: (root.breakDue || root.breakActive) ? root.phaseColor : root.ink
                    font { pixelSize: Math.max(10, Math.round(root.height * 0.25)); weight: Font.Bold }
                }

                Row {
                    spacing: 3
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            if (root.timerPhase === "longBreak" || (root.breakDue && root.timerState.nextBreakIsLong))
                                return root.isZh ? "大休" : "Long"
                            if (root.timerPhase === "shortBreak" || root.breakDue)
                                return root.isZh ? "远眺" : "Rest"
                            if (root.timerPhase === "snoozed")
                                return root.isZh ? "延后" : "Snooze"
                            if (root.timerPhase === "paused")
                                return root.isZh ? "暂停" : "Paused"
                            return root.isZh ? "专注" : "Focus"
                        }
                        color: (root.breakDue || root.breakActive) ? root.phaseColor : root.subInk
                        font { pixelSize: Math.max(8, Math.round(root.height * 0.17)); weight: Font.Medium }
                    }

                    // Round indicator dots up to 6 cycles; compact k/N for > 6
                    Row {
                        visible: root.roundInfo.total > 0 && root.roundInfo.total <= 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Repeater {
                            model: root.roundInfo.total
                            delegate: Rectangle {
                                required property int index
                                readonly property bool filled: index < root.roundInfo.completed
                                readonly property bool current: index === root.roundInfo.completed
                                width: 3.5
                                height: 3.5
                                radius: 1.75
                                color: filled ? root.phaseColor
                                    : (current ? Qt.alpha(root.phaseColor, 0.55) : Qt.alpha(root.ink, 0.22))
                            }
                        }
                    }

                    Text {
                        visible: root.roundInfo.total > 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.roundInfo.currentRound + "/" + root.roundInfo.total
                        color: root.subInk
                        font { pixelSize: Math.max(7, Math.round(root.height * 0.15)); weight: Font.Medium }
                    }
                }
            }
        }

        // Mode 2: Music Visualizer Bars (or lyric line on click)
        Item {
            visible: root.rightMode === "music"
            anchors.fill: parent

            Row {
                visible: !root.linkConfig.music.showLyricsInSlot || !root.showLyricInMusic || !root.med || String(root.med.lyric ?? "").length === 0
                anchors.centerIn: parent
                spacing: 5

                Canvas {
                    id: eqCanvas
                    width: Math.max(36, Math.round(root.height * 0.92))
                    height: Math.round(root.height * 0.60)
                    anchors.verticalCenter: parent.verticalCenter
                    onWidthChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const n = 5
                        const gap = 3
                        const bw = Math.max(3, (width - (n - 1) * gap) / n)
                        ctx.fillStyle = root.material ? root.accentCol.toString() : root.musicColor.toString()
                        for (let i = 0; i < n; ++i) {
                            const wave = 0.28 + 0.72 * Math.abs(Math.sin(root.animPhase * (0.9 + i * 0.18) + i * 1.15))
                            const bh = Math.max(4, height * wave)
                            const bx = i * (bw + gap)
                            const by = height - bh
                            const r = bw / 2
                            ctx.beginPath()
                            ctx.moveTo(bx + r, by)
                            ctx.lineTo(bx + bw - r, by)
                            ctx.quadraticCurveTo(bx + bw, by, bx + bw, by + r)
                            ctx.lineTo(bx + bw, height - r)
                            ctx.quadraticCurveTo(bx + bw, height, bx + bw - r, height)
                            ctx.lineTo(bx + r, height)
                            ctx.quadraticCurveTo(bx, height, bx, height - r)
                            ctx.lineTo(bx, by + r)
                            ctx.quadraticCurveTo(bx, by, bx + r, by)
                            ctx.fill()
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "♫"
                    color: root.ink
                    opacity: 0.85
                    font { pixelSize: Math.max(11, Math.round(root.height * 0.28)); weight: Font.Bold }
                }
            }

            Rectangle {
                visible: root.linkConfig.music.showLyricsInSlot && root.showLyricInMusic && Boolean(root.med && String(root.med.lyric ?? "").length > 0)
                anchors.centerIn: parent
                width: Math.min(parent.width - 2, lyricText.implicitWidth + 12)
                height: Math.min(parent.height - 8, lyricText.implicitHeight + 8)
                radius: height / 2
                color: root.chipBg
                clip: true

                Text {
                    id: lyricText
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - 10)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: "♪ " + (root.med ? String(root.med.lyric ?? "") : "")
                    color: root.ink
                    font { pixelSize: Math.max(8, Math.round(root.height * 0.20)); weight: Font.Medium }
                    textFormat: Text.PlainText
                }
            }
        }

        // Mode 3: Hot CPU Sparkline + Temp
        Column {
            visible: root.rightMode === "hot"
            anchors.centerIn: parent
            width: Math.max(44, parent.width - 6)
            spacing: 1

            Canvas {
                id: pulseCanvas
                width: parent.width
                height: Math.round(root.height * 0.42)
                onWidthChanged: requestPaint()
                Component.onCompleted: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const hist = root.cpuHist
                    if (!hist || hist.length < 2) return
                    const count = Math.min(12, hist.length)
                    const slice = hist.slice(hist.length - count)
                    ctx.strokeStyle = "#f87171"
                    ctx.lineWidth = 1.8
                    ctx.lineCap = "round"
                    ctx.lineJoin = "round"
                    ctx.beginPath()
                    for (let i = 0; i < slice.length; ++i) {
                        const v = Math.max(0, Math.min(1, Number(slice[i])))
                        const px = (i / (slice.length - 1)) * (width - 4) + 2
                        const py = height - 2 - v * (height - 4)
                        if (i === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.stroke()
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.tempC >= 0 ? (root.tempC + "°C") : ("CPU " + root.cpuPct + "%")
                color: "#fca5a5"
                font { pixelSize: Math.max(9, Math.round(root.height * 0.24)); weight: Font.Bold }
            }
        }

        // Mode 4: Witty Speech Bubble (with smooth marquee for longer tips)
        Item {
            visible: root.rightMode === "bubble"
            anchors.centerIn: parent
            width: Math.min(parent.width - 2, bubbleLabel.implicitWidth + 18)
            height: Math.min(parent.height - 6, bubbleLabel.implicitHeight + 10)

            Canvas {
                anchors { right: bubbleBox.left; rightMargin: -1; verticalCenter: bubbleBox.verticalCenter }
                width: 6; height: 8
                readonly property color fillCol: root.chipBg
                onFillColChanged: requestPaint()
                Component.onCompleted: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.fillStyle = fillCol.toString()
                    ctx.beginPath()
                    ctx.moveTo(width, 0)
                    ctx.lineTo(0, height / 2)
                    ctx.lineTo(width, height)
                    ctx.closePath()
                    ctx.fill()
                }
            }

            Rectangle {
                id: bubbleBox
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: Math.max(32, parent.width - 5)
                height: parent.height
                radius: Math.min(11, height / 2)
                color: root.chipBg
                clip: true

                readonly property real viewportW: Math.max(10, width - 10)
                readonly property real overflowW: Math.max(0, bubbleLabel.implicitWidth - viewportW)
                readonly property bool needsMarquee: root._activeVisible && root.rightMode === "bubble" && overflowW > 4

                Item {
                    anchors { left: parent.left; right: parent.right; top: parent.top; bottom: parent.bottom; leftMargin: 5; rightMargin: 5 }
                    clip: true

                    Text {
                        id: bubbleLabel
                        anchors.verticalCenter: parent.verticalCenter
                        x: bubbleBox.needsMarquee ? marqueeOffset : Math.max(0, (parent.width - implicitWidth) / 2)
                        property real marqueeOffset: 0
                        text: root.bubbleText
                        color: root.ink
                        font { pixelSize: Math.max(9, Math.round(root.height * 0.22)); weight: Font.DemiBold }

                        SequentialAnimation on marqueeOffset {
                            running: bubbleBox.needsMarquee
                            loops: Animation.Infinite
                            PauseAnimation { duration: 1100 }
                            NumberAnimation {
                                to: -bubbleBox.overflowW
                                duration: Math.max(1400, bubbleBox.overflowW * 26)
                                easing.type: Easing.InOutSine
                            }
                            PauseAnimation { duration: 1000 }
                            NumberAnimation {
                                to: 0
                                duration: Math.max(1000, bubbleBox.overflowW * 20)
                                easing.type: Easing.InOutSine
                            }
                        }
                        textFormat: Text.PlainText
                    }
                }
            }
        }
    }
}
